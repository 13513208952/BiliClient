import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:PiliPlus/nostalgia/engine/device_budget.dart';
import 'package:PiliPlus/nostalgia/engine/match_network.dart';
import 'package:PiliPlus/nostalgia/engine/metadata_index.dart';
import 'package:PiliPlus/nostalgia/engine/metadata_recall_lite_version.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart';
import 'package:PiliPlus/nostalgia/engine/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

DeviceBudget budget(
  int level, {
  bool charging = false,
  bool idle = true,
  bool saving = false,
  int total = 11 * DeviceBudget.gib,
  int available = 5 * DeviceBudget.gib ~/ 2,
}) => DeviceBudget(
  total: total,
  available: available,
  battery: level,
  charging: charging,
  saving: saving,
  idle: idle,
);

void main() {
  test(
    'power and memory gates recover exactly at inclusive recall thresholds',
    () {
      for (final charging in [false, true]) {
        for (final battery in [0, 29, 30, 31, 49, 50, 51, 70, 71, 100]) {
          final b = budget(battery, charging: charging);
          expect(b.recall, battery >= (charging ? 30 : 50));
          expect(b.train, battery > (charging ? 30 : 70));
        }
      }
      for (final b in [
        budget(99, saving: true),
        budget(99, total: 11 * DeviceBudget.gib - 1),
        budget(99, available: 5 * DeviceBudget.gib ~/ 2 - 1),
      ]) {
        expect(b.recall, isFalse);
        expect(b.train, isFalse);
      }
      expect(budget(80, idle: false).recall, isTrue);
      expect(budget(80, idle: false).train, isFalse);
    },
  );

  test('pairwise updates resume identically after checkpoint', () {
    final a = Float32List(MatchNetwork.inputs)..[0] = 1;
    final b = Float32List(MatchNetwork.inputs)..[1] = 1;
    final ranker = MatchNetwork();
    for (var i = 0; i < 20; i++) {
      ranker.trainPair(a, b, 1);
    }
    expect(ranker.score(a), greaterThan(ranker.score(b)));
    final resumed = MatchNetwork.restore(Uint8List.fromList(ranker.bytes));
    ranker.trainPair(b, a, .5);
    resumed.trainPair(b, a, .5);
    expect(resumed.score(a), ranker.score(a));
    expect(resumed.score(b), ranker.score(b));
  });

  test(
    'USearch retrieves beyond the FIFO window and respects real exposure, feedback and restore',
    () {
      final dir = Directory.systemTemp.createTempSync('metadata-recall-');
      final db = sqlite3.openInMemory();
      addTearDown(() {
        MetadataIndex.release();
        db.close();
        dir.deleteSync(recursive: true);
      });
      db.execute('CREATE TABLE 名单(序号 INTEGER PRIMARY KEY,av号 INTEGER UNIQUE)');
      for (var i = 1; i <= 400; i++) {
        db.execute('INSERT INTO 名单 VALUES(?,?)', [i, i]);
      }
      final store = FeedStore(db, (
        title: '',
        owners: <String>{},
      ), random: Random(23));
      CardData card(int i) => {
        'aid': i,
        'title': i == 1 || i == 201 ? '我的世界红石计算机' : '歌曲翻唱第$i期',
        'owner': {'mid': i == 201 ? 1 : i},
        'duration': 120,
        'stat': <String, int>{},
      };
      for (var i = 1; i <= 400; i++) {
        store.save((aid: i, data: card(i), direct: false));
      }
      void feedback(
        int id, {
        bool expose = false,
        int flags = 0,
        int clear = 0,
      }) => FeedStore.feedback(db, id, flags, clear, expose, null);
      feedback(1, expose: true, flags: 3);
      expect(store.choose(1, {}).single['aid'], isNot(201));
      expect(
        db.select("SELECT 1 FROM sqlite_master WHERE name='ann_state'"),
        isEmpty,
      );
      for (var i = 0; i < 7; i++) {
        store.trainSlice(dir.path);
      }
      MetadataIndex.release();
      final first = store.choose(16, {}, metadataDirectory: dir.path);
      expect(first.first['aid'], 201);
      expect(db.select('SELECT * FROM ann_example'), isEmpty);
      expect(
        store
            .choose(16, {201}, metadataDirectory: dir.path)
            .any((item) => item['aid'] == 201),
        isFalse,
      );
      feedback(201, expose: true, flags: 3);
      for (final c in first.skip(1)) {
        feedback(c['aid'], expose: true);
      }
      for (final c in store.choose(24, {}, metadataDirectory: dir.path)) {
        feedback(c['aid'], expose: true);
      }
      expect(db.select('SELECT * FROM ann_example').length, 40);
      db.execute('BEGIN');
      expect(MetadataRecallLiteVersion.train(db, store.clock), 1);
      db.execute('ROLLBACK');
      expect(store.get('ranker-v1'), isNull);
      expect(MetadataRecallLiteVersion.train(db, store.clock), 1);
      expect(store.get('ranker-v1'), isA<Uint8List>());
      expect(MetadataRecallLiteVersion.train(db, store.clock), 0);
      feedback(201, flags: dislikeFlag);
      final index = MetadataIndex(db);
      try {
        index.refresh(dir.path);
        expect(index.nearest(encodeVideo(card(1)), interests: true).keys, [1]);
        feedback(201, clear: dislikeFlag);
        index.refresh(dir.path);
        expect(
          index.nearest(encodeVideo(card(1)), interests: true).keys,
          contains(201),
        );
        db.execute('UPDATE feed SET card=NULL,blocked=1 WHERE aid=201');
        index.refresh(dir.path);
        expect(index.nearest(encodeVideo(card(1))).keys, isNot(contains(201)));
      } finally {
        index.close();
      }
    },
    skip: Platform.environment['NOSTALGIA_NATIVE_TEST'] != '1',
  );
}
