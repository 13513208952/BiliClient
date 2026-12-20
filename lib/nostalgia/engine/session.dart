import 'dart:convert';
import 'package:PiliPlus/nostalgia/collection/availability_support_service.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart';
import 'package:PiliPlus/nostalgia/engine/store.dart';
import 'package:PiliPlus/nostalgia/storage/av_list.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

CardData? normalize(CardData data) {
  final aid = data['aid'];
  final owner = data['owner'];
  if (aid is! int ||
      aid <= 0 ||
      data['title'] is! String ||
      owner is! Map ||
      owner['mid'] is! int ||
      data['stat'] is! Map)
    return null;
  return {
    for (final key in [
      'aid',
      'bvid',
      'cid',
      'pic',
      'title',
      'duration',
      'pubdate',
      'tid',
      'desc',
      'owner',
      'stat',
      'tags',
    ])
      if (data[key] != null) key: data[key],
    'id': aid,
    'goto': 'av',
    if (data['duration'] == null) 'duration': 0,
  };
}

class FeedSession {
  FeedSession(this.revision, this.rules);
  final int revision;
  final Rules rules;

  Future<List<Pick>> prepare() async {
    final plan = await NostalgiaListService.run(
      revision,
      rules,
      (store) => store.plan(96),
    );
    if (plan == null) return [];
    final known = await sync(plan);
    return [
      for (final pick in plan)
        if (!known.contains(pick.aid)) pick,
    ];
  }

  Future<Set<int>> sync(List<Pick> plan) async {
    final request = await NostalgiaListService.run(revision, rules, (store) {
      final pending = store.db.select(
        'SELECT card FROM feed WHERE dirty=1 LIMIT 96',
      );
      return jsonEncode({
        'after': store.get('after') ?? 0,
        'batch': store.get('batch') ?? '',
        'lookup': [for (final pick in plan) pick.aid],
        'push': [for (final r in pending) jsonDecode(r['card'])],
      });
    });
    if (request == null) return {};
    final String response;
    try {
      response = await AvailabilitySupportService.exchange(request);
    } on MissingPluginException {
      return {};
    } on PlatformException catch (error) {
      debugPrint(error.toString());
      return {};
    }
    return await NostalgiaListService.run(revision, rules, (store) {
          final result = jsonDecode(response);
          final known = <int>{};
          for (final data in result['cards']) {
            final card = normalize(data);
            if (card == null && data['invalid'] != true) continue;
            final int aid = data['aid'];
            known.add(aid);
            store.save((aid: aid, data: card, direct: false), imported: true);
          }
          for (final data in jsonDecode(request)['push']) {
            store.db.execute('UPDATE feed SET dirty=0 WHERE aid=? AND card=?', [
              data['aid'],
              jsonEncode(data),
            ]);
          }
          store.put('after', result['after']);
          store.put('batch', result['batch']);
          return known;
        }) ??
        {};
  }

  Future<List<CardData>?> finish(
    List<Candidate> fetched,
    List<Pick> remaining,
    Set<int> reserved,
    int count, {
    String? metadataDirectory,
  }) => NostalgiaListService.run(revision, rules, (store) {
    for (final entry in fetched) {
      store.save(entry);
    }
    store.advance(remaining);
    return store.choose(count, reserved, metadataDirectory: metadataDirectory);
  });
}
