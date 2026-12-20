import 'dart:async';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/nostalgia/collection/availability_support_service.dart';
import 'package:PiliPlus/nostalgia/engine/metadata_index.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart' show notInterestedFlag;
import 'package:PiliPlus/nostalgia/engine/session.dart';
import 'package:PiliPlus/nostalgia/engine/store.dart';
import 'package:PiliPlus/nostalgia/feed/visit.dart';
import 'package:PiliPlus/nostalgia/filters/filters.dart';
import 'package:PiliPlus/nostalgia/filters/uploader_filter.dart';
import 'package:PiliPlus/nostalgia/preferences.dart';
import 'package:PiliPlus/nostalgia/storage/av_list.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, debugPrint;

class NostalgiaController
    extends CommonListController<List<RcmdVideoItemModel>, RcmdVideoItemModel> {
  final _requests = CancelToken();
  Timer? _maintenance;
  bool _indexActive = false;
  bool _training = false;

  void _release() {
    if (!_indexActive) return;
    _indexActive = false;
    unawaited(NostalgiaListService.releaseMetadata());
  }

  Future<void> _maintain() async {
    if (_training) return;
    _training = true;
    try {
      if (!_active ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        _release();
        return;
      }
      if (!_indexActive || isLoading) return;
      final device = await AvailabilitySupportService.recommendationDevice();
      if (device == null || !device.recall || !_active) {
        _release();
        return;
      }
      if (!device.train || isLoading) return;
      final state = await NostalgiaListService.status();
      if (!_active ||
          !_indexActive ||
          state.count == 0 ||
          isLoading ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      final directory = appSupportDirPath;
      await NostalgiaListService.run(state.revision, (
        title: NostalgiaFilters.titles.text,
        owners: NostalgiaUploaderFilter.keys,
      ), (store) => store.trainSlice(directory));
    } on IndexFailure catch (error) {
      debugPrint(error.toString());
      _release();
    } finally {
      _training = false;
    }
  }

  bool get _active => !isClosed && NostalgiaPreferences.enabled;

  @override
  void onClose() {
    _maintenance?.cancel();
    _release();
    _requests.cancel();
    super.onClose();
  }

  @override
  void onInit() {
    super.onInit();
    _maintenance = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_maintain()),
    );
    page = 0;
    queryData();
  }

  @override
  bool get isEnd => false;

  static const int pageSize = 16;
  final _seen = Expando<bool>();
  DateTime? _retryAt;
  bool _refreshing = true;

  final _pending = <int, RcmdVideoItemModel>{};
  final _inFlight = <int>{};
  final _attempted = Expando<DateTime>();

  // Legacy collection packets lack display fields. Never let this change selection.
  void loadPresentation(RcmdVideoItemModel item) {
    if ((item.cover?.isNotEmpty ?? false) &&
        item.duration > 0 &&
        item.cid != null)
      return;
    final id = item.aid!;
    if (!_active ||
        _inFlight.contains(id) ||
        (_attempted[item]?.isAfter(DateTime.now()) ?? false))
      return;
    _pending[id] = item;
    if (_inFlight.length < 4) unawaited(_hydrate());
  }

  Future<void> _hydrate() async {
    while (_pending.isNotEmpty && _active) {
      if (_retryAt?.isAfter(DateTime.now()) ?? false) {
        _pending.clear();
        return;
      }
      final aid = _pending.keys.first;
      final item = _pending.remove(aid)!;
      if (loadingState.value.dataOrNull?.contains(item) != true) continue;
      _inFlight.add(aid);
      _attempted[item] = DateTime.now().add(const Duration(minutes: 1));
      try {
        final result = await _fetch((aid: aid, direct: false));
        if (result == null || !_active) continue;
        final data = result.data;
        if (data == null) {
          loadingState.value.dataOrNull?.remove(item);
          loadingState.refresh();
          await NostalgiaListService.updatePresentation(aid, null);
          continue;
        }
        final fields = {
          for (final k in ['pic', 'bvid', 'cid', 'tid'])
            if (data[k] != null) k: data[k],
          if (data['duration'] > 0) 'duration': data['duration'],
        };
        item.cover = fields['pic'] ?? item.cover;
        item.duration = fields['duration'] ?? item.duration;
        item.cid = fields['cid'] ?? item.cid;
        item.bvid = fields['bvid'] ?? item.bvid;
        loadingState.refresh();
        await NostalgiaListService.updatePresentation(aid, fields);
      } finally {
        _inFlight.remove(aid);
      }
    }
  }

  Future<void> expose(RcmdVideoItemModel item) async {
    if (_seen[item] == true) return;
    _seen[item] = true;
    await NostalgiaListService.feedback(item.aid!, expose: true);
  }

  NostalgiaVisit open(RcmdVideoItemModel item, String bvid) {
    unawaited(expose(item));
    unawaited(NostalgiaListService.feedback(item.aid!, set: 1));
    return NostalgiaVisit(item.aid!, bvid, item.duration, _hideAv);
  }

  Future<void> reject(RcmdVideoItemModel item, {bool uploader = false}) async {
    final aid = item.aid!;
    await NostalgiaListService.feedback(
      aid,
      set: uploader ? 32 : notInterestedFlag,
    );
    if (uploader) {
      hideBlockedVideos();
    } else {
      _hideAv(aid);
    }
  }

  // A page selected before the feedback commit may still be in flight.
  final _hidden = <int>{};

  void _hideAv(int aid) {
    if (isClosed) return;
    if (isLoading) _hidden.add(aid);
    _pending.remove(aid);
    final videos = loadingState.value.dataOrNull;
    if (videos == null || videos.isEmpty) return;
    videos.removeWhere((item) => item.aid == aid);
    loadingState.refresh();
  }

  @override
  Future<LoadingState<List<RcmdVideoItemModel>>> customGetData() async {
    _hidden.clear();
    if (!_active) return const Success([]);
    final state = await NostalgiaListService.status();
    if (state.count == 0) return const Success([]);
    final session = FeedSession(state.revision, (
      title: NostalgiaFilters.titles.text,
      owners: NostalgiaUploaderFilter.keys,
    ));
    final plan = await session.prepare();
    final reserved = <int>{
      if (!_refreshing)
        for (final item
            in loadingState.value.dataOrNull ?? const <RcmdVideoItemModel>[])
          item.aid!,
    };
    final fetched = <Candidate>[];
    var pos = 0, accepted = 0;
    while (_active &&
        accepted < 24 &&
        pos < plan.length &&
        (_retryAt == null || DateTime.now().isAfter(_retryAt!))) {
      final group = plan.skip(pos).take(4).toList();
      pos += group.length;
      final batch = await Future.wait(group.map(_fetch));
      for (final c in batch.nonNulls) {
        fetched.add(c);
        if (c.data != null &&
            !NostalgiaFilters.blocks(RcmdVideoItemModel.fromJson(c.data!)))
          accepted++;
      }
      if (batch.every((entry) => entry == null) &&
          (_retryAt == null || _retryAt!.isBefore(DateTime.now())))
        _retryAt = DateTime.now().add(const Duration(minutes: 1));
      if ((await NostalgiaListService.status()).revision != state.revision)
        return const Success([]);
    }
    if (!_active) return const Success([]);
    final device = await AvailabilitySupportService.recommendationDevice();
    if (!_active) return const Success([]);
    if (device?.recall == true) {
      _indexActive = true;
    } else {
      _release();
    }
    final cards = await session.finish(
      fetched,
      plan.sublist(pos),
      reserved,
      pageSize,
      metadataDirectory: _indexActive ? appSupportDirPath : null,
    );
    if (cards == null || !_active) return const Success([]);
    if (fetched.isNotEmpty) unawaited(session.sync(const []));
    _refreshing = false;
    return Success(
      cards
          .map(RcmdVideoItemModel.fromJson)
          .where((v) => !_hidden.contains(v.aid) && !NostalgiaFilters.blocks(v))
          .toList(),
    );
  }

  void hideBlockedVideos() {
    final videos = loadingState.value.dataOrNull;
    if (videos == null || videos.isEmpty) return;
    final count = videos.length;
    videos.removeWhere(NostalgiaFilters.blocks);
    if (videos.length != count) loadingState.refresh();
  }

  @override
  Future<void> onRefresh() {
    _refreshing = true;
    page = 0;
    isEnd = false;
    return queryData();
  }

  Future<Candidate?> _fetch(Pick pick) async {
    final res = await Request().get(
      Api.videoIntro,
      cancelToken: _requests,
      queryParameters: {'aid': pick.aid},
    );
    if (const {403, 412, 429}.contains(res.statusCode))
      _retryAt = DateTime.now().add(const Duration(minutes: 5));
    final packet = res.data;
    if (packet is! Map) return null;
    final code = packet['code'];
    if (const {-404, 62002, 62004, 62012}.contains(code))
      return (aid: pick.aid, data: null, direct: false);
    if (code != 0) {
      if (const {-352, -412, -503, -509}.contains(code))
        _retryAt = DateTime.now().add(const Duration(minutes: 5));
      return null;
    }
    final value = packet['data'];
    if (value is! Map<String, dynamic> || value['aid'] != pick.aid) return null;
    final card = normalize(value);
    return card == null
        ? null
        : (aid: pick.aid, data: card, direct: pick.direct);
  }
}
