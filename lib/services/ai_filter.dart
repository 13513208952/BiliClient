import 'dart:async';
import 'dart:collection';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/services/title_filter.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

abstract final class AiFilter {
  static final titles = TitleFilter(
    'aiTitleFilter',
    '大肥鱼|AI|deepseek|claude|gpt|grok|ollama|agent|工作流|qwen|千问|harness|dsh',
  );

  static bool _on(String key) => GStorage.setting.get(key) == true;
  static bool get fatigue => _on(SettingBoxKey.aiFatigue);
  static bool get accounts => fatigue || _on(SettingBoxKey.blockAiAccounts);
  static bool get content => fatigue || _on(SettingBoxKey.blockAiContent);
  static final comments = ValueNotifier(_on(SettingBoxKey.antiAiComments));
  static bool get titleWords => fatigue || _on(SettingBoxKey.aiTitleWords);
  static bool videoMarked(String? message) =>
      const {'含AI生成内容', '可能含AI生成内容', '疑似含AI生成内容'}.contains(message?.trim());
  static bool accountMarked(String? notice) =>
      notice != null && _accountNotice.hasMatch(notice);
  static final _accountNotice = RegExp(r'^此账号(?:疑为|为|疑似为)AI账号(?:，|$)');
  static final _profiles = _Lookups(true);
  static final _videos = _Lookups(false);
  static bool? cachedAccount(int mid) => _profiles.cached(mid);
  static bool? cachedVideo(int aid) => _videos.cached(aid);
  static Future<bool> checkAccount(int mid) => _profiles.lookup(mid);
  static Future<bool> checkVideo(int aid) => _videos.lookup(aid);
}

// Cache only public labels. A failure is unknown, never a negative cache hit.
class _Lookups {
  _Lookups(this.profile);
  final bool profile;
  final _cache = <int, ({bool marked, int expires})>{};
  final _pending = LinkedHashMap<int, Completer<bool>>();
  final _running = <int, Future<bool>>{};
  final _clock = Stopwatch()..start();
  int _pausedUntil = 0;
  Timer? _timer;
  bool? cached(int id) {
    final entry = _cache[id];
    if (entry == null) return null;
    if (entry.expires > _clock.elapsedMilliseconds) return entry.marked;
    _cache.remove(id);
    return null;
  }

  Future<bool> lookup(int id) {
    final hit = cached(id);
    if (hit != null) return Future.value(hit);
    if (id <= 0 || _pausedUntil > _clock.elapsedMilliseconds)
      return Future.value(false);
    if (_running[id] case final task?) return task;
    if (_pending.length >= 128 && !_pending.containsKey(id)) {
      _pending.remove(_pending.keys.first)!.complete(false);
    }
    final result = _pending.putIfAbsent(id, Completer<bool>.new);
    _pump();
    return result.future;
  }

  void _pump() {
    if (_pending.isEmpty || _timer != null || _running.length >= 2) return;
    if (profile
        ? !AiFilter.accounts && !AiFilter.comments.value
        : !AiFilter.content) {
      _releasePending();
      return;
    }
    final id = _pending.keys.first;
    final result = _pending.remove(id)!;
    _timer = Timer(const Duration(milliseconds: 400), () {
      _timer = null;
      _pump();
    });
    _running[id] = result.future;
    _fetch(id)
        .then(
          result.complete,
          onError: (Object error, StackTrace stack) {
            result.complete(false);
            FlutterError.reportError(
              FlutterErrorDetails(exception: error, stack: stack),
            );
          },
        )
        .whenComplete(() {
          _running.remove(id);
          _pump();
        });
  }

  void _pause() {
    _pausedUntil = _clock.elapsedMilliseconds + 60000;
    _releasePending();
  }

  void _releasePending() {
    for (final result in _pending.values) {
      result.complete(false);
    }
    _pending.clear();
  }

  Future<bool> _fetch(int id) async {
    final token = CancelToken();
    final deadline = Timer(const Duration(seconds: 5), token.cancel);
    try {
      final response =
          await (profile
                  ? MemberHttp.profileResponse(mid: id, cancelToken: token)
                  : Request().get(
                      Api.videoIntro,
                      queryParameters: {'aid': id},
                      cancelToken: token,
                      options: Options(
                        extra: {AccountManager.skipErrorToastKey: true},
                      ),
                    ))
              .timeout(const Duration(seconds: 6));
      final json = response.data;
      if (json is! Map || json['code'] != 0 || json['data'] is! Map) {
        if (response.statusCode == 429 ||
            response.statusCode == 412 ||
            response.statusCode == 403 ||
            (json is Map &&
                const {-352, -412, -509, -503}.contains(json['code'])))
          _pause();
        return false;
      }
      final data = json['data'] as Map;
      if (data[profile ? 'mid' : 'aid'] != id) return false;
      final info = data[profile ? 'sys_notice' : 'argue_info'];
      if (info != null && info is! Map) return false;
      final message = info?[profile ? 'content' : 'argue_msg'];
      if (message != null && message is! String) return false;
      final marked = profile
          ? AiFilter.accountMarked(message)
          : AiFilter.videoMarked(message);
      if (_cache.length >= 4096) _cache.remove(_cache.keys.first);
      _cache[id] = (
        marked: marked,
        expires:
            _clock.elapsedMilliseconds +
            const Duration(hours: 6).inMilliseconds,
      );
      return marked;
    } on TimeoutException {
      token.cancel();
      _pause();
      return false;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) ||
          const {403, 412, 429}.contains(e.response?.statusCode))
        _pause();
      return false;
    } on FormatException {
      return false;
    } finally {
      deadline.cancel();
    }
  }
}
