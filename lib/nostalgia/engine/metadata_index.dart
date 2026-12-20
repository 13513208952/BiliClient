import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:PiliPlus/nostalgia/engine/match_network.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart';
import 'package:sqlite3/sqlite3.dart';

// Signed feature hashing keeps a stable vocabulary across restarts. Reserve
// separate channels for identity, category and time so they cannot swamp text.
Float32List encodeVideo(CardData card) {
  final v = Float32List(MatchNetwork.dimensions);
  void project(String text, int start, int width, double weight) {
    var h = 2166136261;
    for (final unit in text.codeUnits) {
      h = ((h ^ unit) * 16777619) & 0xffffffff;
    }
    v[start + h % width] += h & 0x80000000 == 0 ? weight : -weight;
  }

  for (final term in features(card)) {
    if (term.startsWith('u:')) {
      project(term, 96, 16, 1.6);
    } else if (term.startsWith('c:')) {
      project(term, 112, 8, 1.1);
    } else if (term.startsWith('y:') || term.startsWith('d:')) {
      project(term, 120, 8, .45);
    } else if (term.startsWith('t:')) {
      project(term.substring(2).toLowerCase(), 0, 96, 1.5);
    } else {
      project(term, 0, 96, 1);
    }
  }
  final String desc = card['desc'] ?? '';
  for (final m
      in _descriptionTerms
          .allMatches(desc.substring(0, min(192, desc.length)).toLowerCase())
          .take(20)) {
    project(m[0]!, 0, 96, .25);
  }
  final norm = sqrt(v.fold<double>(0, (sum, value) => sum + value * value));
  for (var i = 0; i < v.length; i++) {
    v[i] /= norm;
  }
  return v;
}

final _descriptionTerms = RegExp(r'[a-z0-9]+|[\u3400-\u9fff]{2}');

class IndexFailure implements Exception {
  const IndexFailure(this.operation);
  final String operation;
  @override
  String toString() => 'USearch: $operation';
}

class MetadataIndex {
  static final _lib = DynamicLibrary.open('libnostalgia.so');
  static final _open = _lib
      .lookupFunction<
        Int64 Function(Pointer<Utf8>, Int64, Int64, Int32),
        int Function(Pointer<Utf8>, int, int, int)
      >('ann_open');
  static final _put = _lib
      .lookupFunction<
        Int32 Function(Int64, Int64, Pointer<Float>, Int32),
        int Function(int, int, Pointer<Float>, int)
      >('ann_put');
  static final _search = _lib
      .lookupFunction<
        Int32 Function(
          Int32,
          Pointer<Float>,
          Int32,
          Pointer<Int64>,
          Pointer<Float>,
        ),
        int Function(int, Pointer<Float>, int, Pointer<Int64>, Pointer<Float>)
      >('ann_search');
  static final _save = _lib
      .lookupFunction<Int32 Function(Int32), int Function(int)>('ann_save');
  static final release = _lib.lookupFunction<Void Function(), void Function()>(
    'ann_release',
  );

  final Database db;
  final _input = calloc<Float>(MatchNetwork.dimensions);
  static const maxHits = 64;
  final _keys = calloc<Int64>(maxHits);
  final _distances = calloc<Float>(maxHits);
  MetadataIndex(this.db);

  void close() {
    calloc.free(_input);
    calloc.free(_keys);
    calloc.free(_distances);
  }

  // SQLite journals the latest changed AV ids, not vectors or posting lists.
  // A lost checkpoint is recoverable even after changes to existing cards.
  static void install(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS ann_change(rev INTEGER PRIMARY KEY AUTOINCREMENT, aid INTEGER UNIQUE NOT NULL);
      CREATE TABLE IF NOT EXISTS ann_state(id INTEGER PRIMARY KEY, applied INTEGER, saved INTEGER, slot INTEGER, cursor INTEGER);
      CREATE TRIGGER IF NOT EXISTS ann_insert AFTER INSERT ON feed WHEN NEW.card IS NOT NULL BEGIN
        INSERT OR REPLACE INTO ann_change(aid) VALUES(NEW.aid);
      END;
      CREATE TRIGGER IF NOT EXISTS ann_edit AFTER UPDATE OF card,flags ON feed
        WHEN NEW.card IS NOT OLD.card OR (NEW.flags & ${1 | 32 | 128 | blockedAvFlags})<>(OLD.flags & ${1 | 32 | 128 | blockedAvFlags}) BEGIN
        INSERT OR REPLACE INTO ann_change(aid) VALUES(NEW.aid);
      END;
      CREATE TABLE IF NOT EXISTS ann_interest(aid INTEGER PRIMARY KEY,seq INTEGER NOT NULL);
      CREATE INDEX IF NOT EXISTS ann_recent ON ann_interest(seq DESC);
    ''');
    if (db.select('SELECT 1 FROM ann_state').isEmpty) {
      db.execute('INSERT INTO ann_state VALUES(1,0,0,0,0)');
      db.execute(
        '''INSERT INTO ann_change(aid) SELECT aid FROM
        (SELECT aid,flags FROM feed ORDER BY stamp DESC LIMIT 512) WHERE flags&1=1''',
      );
    }
  }

  void refresh(String directory, {bool maintenance = false}) {
    final state = db.select('SELECT * FROM ann_state WHERE id=1').single;
    final int slot = state['slot'];
    var saved = state['saved'] as int;
    final path = directory.toNativeUtf8();
    int applied;
    try {
      applied = _open(path, state['applied'], saved, slot);
    } finally {
      malloc.free(path);
    }
    if (applied < 0) throw const IndexFailure('open');
    if (applied < saved) saved = 0;
    final int cursor = state['cursor'];
    if (cursor >= 0) {
      final rows = db.select(
        'SELECT aid,card IS NOT NULL AS valid FROM feed WHERE aid>? ORDER BY aid LIMIT 64',
        [cursor],
      );
      for (final r in rows) {
        if (r['valid'] == 1)
          db.execute('INSERT OR IGNORE INTO ann_change(aid) VALUES(?)', [
            r['aid'],
          ]);
      }
      db.execute('UPDATE ann_state SET cursor=?', [
        rows.length < 64 ? -1 : rows.last['aid'],
      ]);
    }
    final changes = db.select(
      '''SELECT c.rev,f.aid,f.card,f.flags,f.views,f.seq FROM ann_change c
      CROSS JOIN feed f ON f.aid=c.aid WHERE c.rev>? ORDER BY c.rev LIMIT ?''',
      [applied, maintenance ? 64 : 192],
    );
    for (final row in changes) {
      final int aid = row['aid'];
      final bool valid = row['card'] != null;
      final bool liked = valid && reward(row['flags'], row['views']) > 0;
      if (valid)
        _input
            .asTypedList(MatchNetwork.dimensions)
            .setAll(0, encodeVideo(jsonDecode(row['card'])));
      applied = row['rev'];
      if (_put(applied, aid, valid ? _input : nullptr, liked ? 1 : 0) != 0)
        throw const IndexFailure('update');
      if (liked) {
        db.execute('INSERT OR REPLACE INTO ann_interest VALUES(?,?)', [
          aid,
          row['seq'],
        ]);
      } else {
        db.execute('DELETE FROM ann_interest WHERE aid=?', [aid]);
      }
    }
    var nextSlot = slot;
    if (maintenance && applied - saved >= max(64, saved ~/ 8)) {
      nextSlot = 1 - slot;
      if (_save(nextSlot) != 0) throw const IndexFailure('checkpoint');
      saved = applied;
    }
    db.execute('UPDATE ann_state SET applied=?,saved=?,slot=?', [
      applied,
      saved,
      nextSlot,
    ]);
  }

  Map<int, double> nearest(Float32List vector, {bool interests = false}) {
    _input.asTypedList(MatchNetwork.dimensions).setAll(0, vector);
    final count = _search(
      interests ? 1 : 0,
      _input,
      interests ? 12 : maxHits,
      _keys,
      _distances,
    );
    if (count < 0) throw const IndexFailure('search');
    return {for (var i = 0; i < count; i++) _keys[i]: 1 - _distances[i]};
  }
}
