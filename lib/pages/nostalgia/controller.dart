import 'dart:async';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/services/nostalgia_list_service.dart';
import 'package:PiliPlus/services/nostalgia_title_filter.dart';
import 'package:PiliPlus/services/nostalgia_uploader_filter.dart';

/// 怀旧推荐：按序号分批读取 SQLite 名单，并保存下一次读取的位置。
///
/// 每次取一页时按游标顺序在线请求视频信息，游标随消耗前进；
/// 清单耗尽后回到开头继续循环。失效条目按有界次数跳过，
/// 不会因为坏数据无限扫表。
class NostalgiaController extends RcmdController {
  @override
  bool get supportsRecommendHistory => false;

  static const int pageSize = 20;
  static const int _concurrency = 4;
  static const int _maxAttemptsPerPage = 200;

  @override
  Future<LoadingState<List<dynamic>?>> customGetData() async {
    final state = await NostalgiaListService.status();
    if (state.count == 0) return const Success([]);
    var cursor = state.cursor;

    final result = <RcmdVideoItemModel>[];
    int attempts = 0;
    final maxAttempts = _maxAttemptsPerPage < state.count * 2
        ? _maxAttemptsPerPage
        : state.count * 2;
    final titleFilter = NostalgiaTitleFilter.pattern;

    while (result.length < pageSize && attempts < maxAttempts) {
      final remaining = maxAttempts - attempts;
      final limit = remaining < _concurrency ? remaining : _concurrency;
      final first = await NostalgiaListService.batch(
        cursor,
        limit,
        state.revision,
      );
      if (first.isEmpty) return const Success([]);
      final batch = first.length == limit
          ? first
          : [
              ...first,
              ...await NostalgiaListService.batch(
                1,
                limit - first.length,
                state.revision,
              ),
            ];
      cursor = (cursor - 1 + batch.length) % state.count + 1;
      attempts += batch.length;

      final videos = await Future.wait(batch.map(_fetch));
      for (final video in videos) {
        if (video != null &&
            result.length < pageSize &&
            titleFilter?.hasMatch(video.title) != true &&
            !NostalgiaUploaderFilter.blocks(video.owner)) {
          result.add(video);
        }
      }
    }

    if (!await NostalgiaListService.saveCursor(cursor, state.revision)) {
      return const Success([]);
    }
    result.removeWhere(_isBlocked);
    return Success(result);
  }

  @override
  void handleListResponse(List dataList) {}

  static bool _isBlocked(RcmdVideoItemModel video) =>
      NostalgiaUploaderFilter.blocks(video.owner) ||
      NostalgiaTitleFilter.pattern?.hasMatch(video.title) == true;

  void hideBlockedVideos() {
    final videos = loadingState.value.data;
    if (videos == null || videos.isEmpty) return;
    final count = videos.length;
    videos.removeWhere((video) => _isBlocked(video as RcmdVideoItemModel));
    if (videos.length != count) loadingState.refresh();
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  Future<void> reloadFromStorage() => onRefresh();

  Future<RcmdVideoItemModel?> _fetch(int aid) async {
    try {
      final res = await Request().get(
        Api.videoIntro,
        queryParameters: {'aid': aid},
      );
      final data = res.data;
      if (data is! Map || data['code'] != 0) {
        return null;
      }
      final info = data['data'];
      if (info is! Map) {
        return null;
      }
      return RcmdVideoItemModel.fromJson(<String, dynamic>{
        'id': info['aid'],
        'bvid': info['bvid'],
        'cid': info['cid'],
        'goto': 'av',
        'pic': info['pic'],
        'title': info['title'],
        'duration': info['duration'],
        'pubdate': info['pubdate'],
        'owner': info['owner'],
        'stat': info['stat'],
      });
    } catch (_) {
      return null;
    }
  }
}
