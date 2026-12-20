import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:PiliPlus/nostalgia/engine/match_network.dart';
import 'package:PiliPlus/nostalgia/engine/metadata_index.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart';
import 'package:sqlite3/sqlite3.dart';

typedef _Memory = ({CardData card, double strength, int age});
typedef Proposal = ({Row row, double score});

class MetadataRecallLiteVersion {
  MetadataRecallLiteVersion(this.db, this.clock, this.random)
    : index = MetadataIndex(db);
  final Database db;
  final int clock;
  final Random random;
  final MetadataIndex index;
  final _memories = <int, _Memory?>{};
  final _inputs = <int, Float32List>{};
  late final MatchNetwork _model = _load(db);

  static void install(Database db) {
    MetadataIndex.install(db);
    // Capture features before the click, never recompute them with the target
    // already in the user's memory. Prefetch alone is not a negative example.
    db.execute('''
      CREATE TABLE IF NOT EXISTS ann_pending(aid INTEGER PRIMARY KEY,stamp INTEGER,x BLOB);
      CREATE TABLE IF NOT EXISTS ann_example(seq INTEGER PRIMARY KEY,aid INTEGER,x BLOB);
      CREATE TRIGGER IF NOT EXISTS ann_exposure AFTER UPDATE OF views ON feed WHEN NEW.views>OLD.views BEGIN
        INSERT INTO ann_example SELECT (SELECT val FROM engine WHERE key='clock'),aid,x FROM ann_pending WHERE aid=NEW.aid;
        DELETE FROM ann_pending WHERE aid=NEW.aid;
      END;
    ''');
  }

  static MatchNetwork _load(Database db) {
    final data = db
        .select("SELECT val FROM engine WHERE key='ranker-v1'")
        .firstOrNull?['val'];
    return data == null ? MatchNetwork() : MatchNetwork.restore(data);
  }

  _Memory? _memory(int aid) => _memories.putIfAbsent(aid, () {
    final row = db
        .select(
          '''SELECT f.card,f.seq,f.views,f.flags FROM feed f JOIN pool USING(aid)
      WHERE f.aid=? AND f.blocked=0 AND f.card IS NOT NULL''',
          [aid],
        )
        .firstOrNull;
    if (row == null) return null;
    final weight = reward(row['flags'], row['views']);
    if (weight <= 0) return null;
    return (
      card: jsonDecode(row['card']) as CardData,
      strength: min(1.0, weight / 4),
      age: max(0, clock - (row['seq'] as int)),
    );
  });

  // Each candidate activates its own nearest memories, not a global centroid.
  Float32List _input(int aid, CardData card) => _inputs.putIfAbsent(aid, () {
    final vector = encodeVideo(card);
    final x = Float32List(MatchNetwork.inputs)..setAll(0, vector);
    const d = MatchNetwork.dimensions;
    var count = 0;
    for (final hit in index.nearest(vector, interests: true).entries) {
      if (hit.key == aid || hit.value <= 0) continue;
      final memory = _memory(hit.key);
      if (memory == null) continue;
      final other = memory.card;
      final similarity = hit.value.clamp(0.0, 1.0);
      final recent = 1 / (1 + memory.age / 128);
      final strength = similarity * (.5 + .5 * memory.strength);
      final owner = card['owner']['mid'] == other['owner']['mid'];
      final category = card['tid'] != null && card['tid'] == other['tid'];
      final era =
          card['pubdate'] != null &&
          other['pubdate'] != null &&
          ((card['pubdate'] as int) - (other['pubdate'] as int)).abs() <
              31557600;
      final duration =
          (card['duration'] as int).bitLength ==
          (other['duration'] as int).bitLength;
      x[d] = max(x[d], similarity);
      x[d + 1] = max(x[d + 1], strength);
      x[d + 2] = max(x[d + 2], strength * recent);
      x[d + 3] += strength;
      if (owner) x[d + 4] = max(x[d + 4], strength);
      if (category) x[d + 5] = max(x[d + 5], strength);
      if (era) x[d + 6] = max(x[d + 6], strength);
      if (duration) x[d + 7] = max(x[d + 7], strength);
      if (category && era) x[d + 8] = max(x[d + 8], strength);
      if (category && duration) x[d + 9] = max(x[d + 9], strength);
      count++;
    }
    if (count > 0) x[d + 3] /= count;
    x[d + 10] = count / 12;
    x[d + 11] = min(1.0, (card['duration'] as int).bitLength / 16);
    final stat = card['stat'] as Map;
    final views = max(0, int.tryParse('${stat['view']}') ?? 0);
    x[d + 12] = min(1.0, log(views + 1) / 20);
    const fields = ['like', 'coin', 'favorite'];
    for (var i = 0; i < fields.length; i++) {
      final n = int.tryParse('${stat[fields[i]]}') ?? 0;
      x[d + 13 + i] = (n * 10 / (views + 100)).clamp(0.0, 1.0);
    }
    return x;
  });

  List<Proposal> propose(String directory, String eligible, Set<int> reserved) {
    install(db);
    index.refresh(directory);
    final candidates = <int, double>{};
    final visited = <int>{};
    for (final end in [clock, random.nextInt(clock + 1)]) {
      var used = 0;
      for (final seed in db.select(
        'SELECT aid FROM ann_interest WHERE seq<=? ORDER BY seq DESC LIMIT 24',
        [end],
      )) {
        final int aid = seed['aid'];
        if (!visited.add(aid)) continue;
        final memory = _memory(aid);
        if (memory == null) continue;
        for (final hit in index.nearest(encodeVideo(memory.card)).entries) {
          if (hit.value <= 0 || reserved.contains(hit.key)) continue;
          final score = hit.value * (.5 + memory.strength);
          candidates[hit.key] = max(candidates[hit.key] ?? 0, score);
        }
        if (++used == 4) break;
      }
    }
    if (candidates.isEmpty) return [];
    final ids = candidates.keys.toList()
      ..sort((a, b) => candidates[b]!.compareTo(candidates[a]!));
    final result = <Proposal>[];
    final statement = db.prepare(
      '''SELECT f.* FROM feed f JOIN pool USING(aid)
      WHERE f.aid=? AND $eligible AND direct=0 AND due<=? AND card IS NOT NULL''',
    );
    try {
      for (final id in ids) {
        final row = statement.select([id, clock]).firstOrNull;
        if (row == null) continue;
        final x = _input(id, jsonDecode(row['card']));
        const d = MatchNetwork.dimensions;
        final score =
            x[d + 1] +
            .25 * x[d + 2] +
            .25 * x[d + 4] +
            .2 * x[d + 8] +
            _model.score(x).clamp(-2.0, 2.0);
        result.add((row: row, score: score));
        if (result.length == 128) break;
      }
    } finally {
      statement.close();
    }
    result.sort((a, b) => b.score.compareTo(a.score));
    return result.take(48).toList();
  }

  void record(List<CardData> chosen) {
    db.execute('DELETE FROM ann_pending WHERE stamp<?', [clock - 256]);
    for (final card in chosen) {
      final int aid = card['aid'];
      final x = _input(aid, card);
      db.execute('INSERT OR REPLACE INTO ann_pending VALUES(?,?,?)', [
        aid,
        clock,
        x.buffer.asUint8List(),
      ]);
    }
    db.execute('DELETE FROM ann_example WHERE seq<?', [clock - 8192]);
  }

  // Called in one SQLite transaction. Examples are consumed atomically with
  // the weights, so process death rolls back only the in-flight microbatch.
  static int train(Database db, int clock) {
    final batch = db.select(
      '''SELECT e.seq,e.x,f.flags,f.views FROM ann_example e
        JOIN feed f USING(aid) JOIN pool USING(aid) WHERE e.seq<=? AND f.blocked=0
        ORDER BY e.seq LIMIT 32''',
      [clock - 24],
    );
    if (batch.length < 16) return 0;
    final positives = batch.where((r) => reward(r['flags'], r['views']) > 0);
    final skipped = batch.where((r) => r['flags'] == 0).toList();
    final limit = batch[15]['seq'] as int;
    var pairs = 0;
    if (skipped.isNotEmpty && positives.isNotEmpty) {
      final model = _load(db);
      for (final r in positives) {
        if (r['seq'] > limit) break;
        final weak = skipped[pairs % skipped.length];
        final confidence = min(1.0, reward(r['flags'], r['views']) / 3);
        model.trainPair(
          Float32List.sublistView(r['x'] as Uint8List),
          Float32List.sublistView(weak['x'] as Uint8List),
          confidence,
        );
        pairs++;
      }
      if (pairs > 0)
        db.execute("INSERT OR REPLACE INTO engine VALUES('ranker-v1',?)", [
          model.bytes,
        ]);
    }
    db.execute('DELETE FROM ann_example WHERE seq<=?', [limit]);
    return pairs;
  }
}
