import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:PiliPlus/nostalgia/engine/metadata_index.dart';
import 'package:PiliPlus/nostalgia/engine/store.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart';
import 'package:synchronized/synchronized.dart';

abstract final class NostalgiaListService {
  static final _writes = Lock();
  static Future<Database>? _opening;
  static int _revision = 0;

  static Future<Database> _database() async {
    final opening = _opening ??= _open();
    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  static Future<Database> _open() async {
    final location = path.join(appSupportDirPath, 'nostalgia.sqlite');
    if (_initialized(location)) return sqlite3.open(location);
    final legacy = File(path.join(appSupportDirPath, 'av_list.txt'));
    final source = await legacy.exists()
        ? await legacy.readAsString()
        : await rootBundle.loadString('av_list.txt');
    final cursor =
        GStorage.setting.get('nostalgiaCursor', defaultValue: 0) as int;
    await Isolate.run(() => _migrate(location, source, cursor));
    return sqlite3.open(location);
  }

  static bool _initialized(String location) {
    final db = sqlite3.open(location);
    try {
      return db.userVersion == 1;
    } finally {
      db.close();
    }
  }

  static void _migrate(String location, String source, int cursor) {
    final db = sqlite3.open(location);
    try {
      _transaction(db, () {
        db.execute(
          'CREATE TABLE 名单 (序号 INTEGER PRIMARY KEY, av号 INTEGER NOT NULL UNIQUE)',
        );
        db.execute('CREATE TABLE 进度 (当前播放进度 INTEGER NOT NULL)');
        final ids = _parse(source);
        final legacyAid = cursor >= 0 && cursor < ids.length
            ? ids[cursor]
            : null;
        final unique = ids.toSet().toList();
        _append(db, unique, 0);
        db.execute('INSERT INTO 进度 VALUES (?)', [
          unique.isEmpty
              ? 0
              : legacyAid == null
              ? 1
              : unique.indexOf(legacyAid) + 1,
        ]);
        db.userVersion = 1;
      });
    } finally {
      db.close();
    }
  }

  static Future<({int count, int cursor, int revision})> status() =>
      _writes.synchronized(() async {
        final db = await _database();
        return (
          count: _count(db),
          cursor:
              db.select('SELECT 当前播放进度 FROM 进度').single.values.single as int,
          revision: _revision,
        );
      });

  static int _count(Database db) =>
      db.select('SELECT coalesce(max(序号),0) FROM 名单').single.values.single
          as int;

  static Future<T?> run<T>(
    int revision,
    Rules rules,
    T Function(FeedStore) task,
  ) => _writes.synchronized(() async {
    if (revision != _revision) return null;
    final location = path.join(appSupportDirPath, 'nostalgia.sqlite');
    return Isolate.run(() => _run(location, rules, task));
  });

  static T _run<T>(String location, Rules rules, T Function(FeedStore) task) {
    final db = sqlite3.open(location);
    try {
      return _transaction(db, () => task(FeedStore(db, rules)));
    } finally {
      db.close();
    }
  }

  static Future<void> releaseMetadata() =>
      _writes.synchronized(() => Isolate.run(() => MetadataIndex.release()));

  static Future<void> feedback(
    int aid, {
    int set = 0,
    int clear = 0,
    bool expose = false,
    List<String>? tags,
  }) => _writes.synchronized(() async {
    final db = await _database();
    _transaction(
      db,
      () => FeedStore.feedback(db, aid, set, clear, expose, tags),
    );
  });

  static Future<void> updatePresentation(
    int aid,
    Map<String, dynamic>? fields,
  ) => _writes.synchronized(() async {
    final db = await _database();
    if (fields == null) {
      db.execute('UPDATE feed SET blocked=1, card=NULL, dirty=0 WHERE aid=?', [
        aid,
      ]);
    } else {
      db.execute(
        'UPDATE feed SET card=json_patch(card,?),dirty=1 WHERE aid=? AND card IS NOT NULL',
        [jsonEncode(fields), aid],
      );
    }
  });

  static void _invalidate(Database db) {
    db.execute('DROP TABLE IF EXISTS pool');
    if (db
        .select("SELECT 1 FROM sqlite_master WHERE name='engine'")
        .isNotEmpty) {
      db.execute("DELETE FROM engine WHERE key IN ('size','after','batch')");
    }
  }

  static Future<int> importText(String source) =>
      _change(source, replace: false);
  static Future<int> overwriteText(String source) =>
      _change(source, replace: true);

  static Future<int> _change(String source, {required bool replace}) =>
      _writes.synchronized(() async {
        await _database();
        final location = path.join(appSupportDirPath, 'nostalgia.sqlite');
        final count = await Isolate.run(
          () => _import(location, source, replace),
        );
        _revision++;
        return count;
      });

  static int _import(String location, String source, bool replace) {
    final ids = _parse(source);
    if (ids.isEmpty) throw const FormatException('文件中没有有效的 AV/BV 号');
    final db = sqlite3.open(location);
    try {
      return _transaction(db, () {
        if (replace) {
          _invalidate(db);
          db.execute('DELETE FROM 名单');
        }
        final oldCount = _count(db);
        final count = _append(db, ids, oldCount);
        if (oldCount == 0) db.execute('UPDATE 进度 SET 当前播放进度=1');
        return count;
      });
    } finally {
      db.close();
    }
  }

  static Future<void> clear() => _writes.synchronized(() async {
    final db = await _database();
    _transaction(db, () {
      _invalidate(db);
      db.execute('DELETE FROM 名单');
      db.execute('UPDATE 进度 SET 当前播放进度=0');
    });
    _revision++;
  });

  static Future<int> resetRandomCursor() => _writes.synchronized(() async {
    final db = await _database();
    final count = _count(db);
    final cursor = count == 0 ? 0 : Random().nextInt(count) + 1;
    db.execute('UPDATE 进度 SET 当前播放进度=?', [cursor]);
    _revision++;
    return cursor;
  });

  static T _transaction<T>(Database db, T Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  static int _append(Database db, Iterable<int> ids, int count) {
    final insert = db.prepare(
      'INSERT INTO 名单 VALUES (?, ?) ON CONFLICT(av号) DO NOTHING',
    );
    try {
      for (final aid in ids) {
        insert.execute([count + 1, aid]);
        count += db.updatedRows;
      }
      return count;
    } finally {
      insert.close();
    }
  }

  static List<int> _parse(String source) {
    final ids = <int>[];
    final seen = <String>{};
    for (final raw in source.split(RegExp(r'[\s,;]+'))) {
      final value = raw.trim();
      final lower = value.toLowerCase();
      if (value.length < 3) continue;
      if (lower.startsWith('av')) {
        final aid = int.tryParse(value.substring(2));
        if (aid != null && aid > 0 && seen.add('av$aid')) ids.add(aid);
      } else if (lower.startsWith('bv') && value.length == 12) {
        final bv = 'BV${value.substring(2)}';
        if (!seen.add(bv)) continue;
        try {
          final aid = IdUtils.bv2av(bv);
          if (aid > 0 && IdUtils.av2bv(aid) == bv) ids.add(aid);
        } on Error {
          // Ignore invalid BV tokens, just like invalid AV tokens.
        }
      }
    }
    return ids;
  }
}
