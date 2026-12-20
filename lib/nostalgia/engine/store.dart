import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';
import 'package:PiliPlus/nostalgia/engine/metadata_index.dart';
import 'package:PiliPlus/nostalgia/engine/metadata_recall_lite_version.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart';
import 'package:sqlite3/sqlite3.dart';

typedef Pick = ({int aid, bool direct});
typedef Candidate = ({int aid, CardData? data, bool direct});
typedef Rules = ({String title, Set<String> owners});

class FeedStore {
  FeedStore(this.db, this.rules, {Random? random}) : rng = random ?? Random() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS pool(rank INTEGER PRIMARY KEY,aid INTEGER UNIQUE);
      CREATE TABLE IF NOT EXISTS feed(aid INTEGER PRIMARY KEY,card TEXT,blocked INTEGER DEFAULT 0,
        direct INTEGER DEFAULT 0,views INTEGER DEFAULT 0,due INTEGER DEFAULT 0,
        flags INTEGER DEFAULT 0,stamp INTEGER DEFAULT 0,seq INTEGER DEFAULT 0,
        arrival INTEGER, dirty INTEGER DEFAULT 0);
      CREATE INDEX IF NOT EXISTS next_feed ON feed(blocked,direct,due,arrival);
      CREATE INDEX IF NOT EXISTS feed_arrival ON feed(arrival DESC);
      CREATE INDEX IF NOT EXISTS recent_feed ON feed(stamp DESC);
      CREATE INDEX IF NOT EXISTS dirty_feed ON feed(dirty) WHERE dirty<>0;
      CREATE TABLE IF NOT EXISTS engine(key TEXT PRIMARY KEY,val);
    ''');
    size =
        db.select('SELECT coalesce(max(序号),0) FROM 名单').single.values.first
            as int;
    if (get('size') != size) {
      db.execute('DELETE FROM pool');
      db.execute('INSERT INTO pool(aid) SELECT av号 FROM 名单 ORDER BY av号');
      put('size', size);
    }
    final signature = jsonEncode([rules.title, rules.owners.toList()..sort()]);
    if (signature != get('rules')) {
      for (final r in db.select(
        'SELECT aid,card,blocked FROM feed WHERE card IS NOT NULL',
      )) {
        final b = blocks(jsonDecode(r['card'])) ? 1 : 0;
        if (r['blocked'] != b)
          db.execute('UPDATE feed SET blocked=? WHERE aid=?', [b, r['aid']]);
      }
      put('rules', signature);
    }
  }
  final Database db;
  final Rules rules;
  final Random rng;
  late final int size;
  late final RegExp? pattern = rules.title.isEmpty
      ? null
      : RegExp(rules.title, caseSensitive: false);
  bool blocks(CardData data) =>
      pattern?.hasMatch(data['title']) == true ||
      rules.owners.contains('uid:${data['owner']['mid']}') ||
      rules.owners.contains('name:${data['owner']['name']?.trim()}');
  dynamic get(String key) => db.select('SELECT val FROM engine WHERE key=?', [
    key,
  ]).firstOrNull?['val'];
  void put(String key, Object value) =>
      db.execute('INSERT OR REPLACE INTO engine VALUES(?,?)', [key, value]);
  int get clock => get('clock') ?? 0;
  int get offset => get('slots') ?? 0;
  int get debt => get('debt') ?? 0;
  int get now => DateTime.now().millisecondsSinceEpoch;
  static const _eligible = 'blocked=0 AND (flags & ${1 | blockedAvFlags})=0';
  late final Profile profile = _profile();
  Profile _profile() {
    final p = Profile(rng);
    final t = now, s = clock;
    for (final row in db.select(
      '''SELECT f.*,p.rank FROM feed f JOIN pool p USING(aid)
        ORDER BY f.stamp DESC LIMIT 2048''',
    )) {
      final int flags = row['flags'];
      final int views = row['views'];
      p.learn(
        row['rank'],
        size,
        row['blocked'] == 0,
        views,
        flags,
        max(0.0, (t - row['stamp']) / 86400000),
        s - (row['seq'] as int),
        row['card'] == null || (views == 0 && flags & blockedAvFlags == 0)
            ? null
            : jsonDecode(row['card']),
      );
    }
    return p;
  }

  // Draw only from the original AV set. Rejection sampling is uniform;
  // Near exhaustion sample the remaining rows without replacement.
  List<Pick> plan(int limit) {
    if (size == 0) return [];
    final selected = <int>{};
    final result = <Pick>[];
    final lookup = db.prepare(
      'SELECT aid FROM pool WHERE rank=? AND NOT EXISTS(SELECT 1 FROM feed WHERE feed.aid=pool.aid)',
    );
    final first = db
        .select(
          'SELECT p.rank FROM pool p JOIN 名单 m ON m.av号=p.aid WHERE m.序号=(SELECT 当前播放进度 FROM 进度)',
        )
        .firstOrNull?['rank'];
    final stock =
        db
                .select(
                  'SELECT count(*) FROM feed WHERE direct=1 AND $_eligible AND EXISTS(SELECT 1 FROM pool WHERE pool.aid=feed.aid)',
                )
                .single
                .values
                .first
            as int;
    var randomNeeded = max(0, 2 + min(5, debt) - stock);
    List<Row>? tail;
    try {
      for (var i = 0; i < limit; i++) {
        final direct = randomNeeded > 0 && i.isOdd;
        int? aid;
        if (tail == null) {
          for (var attempt = 0; attempt < 24; attempt++) {
            int rank;
            if (i == 0 && attempt == 0 && first != null) {
              rank = first;
            } else if (direct || attempt > 0 || rng.nextInt(12) == 0) {
              rank = rng.nextInt(size) + 1;
            } else {
              rank = 1;
              var best = -1.0;
              for (var j = 0; j < 12; j++) {
                final pos = rng.nextInt(size) + 1;
                final value = profile.jump(pos, size);
                if (value > best) {
                  rank = pos;
                  best = value;
                }
              }
            }
            final value = lookup.select([rank]).firstOrNull?['aid'];
            if (value != null && selected.add(value)) {
              aid = value;
              break;
            }
          }
        }
        if (aid == null) {
          tail ??= db.select(
            'SELECT aid FROM pool WHERE NOT EXISTS(SELECT 1 FROM feed WHERE feed.aid=pool.aid) ORDER BY random() LIMIT ?',
            [limit * 2],
          ).toList();
          while (tail.isNotEmpty) {
            final v = tail.removeLast()['aid'] as int;
            if (selected.add(v)) {
              aid = v;
              break;
            }
          }
          if (aid == null) break;
        }
        if (direct) randomNeeded--;
        result.add((aid: aid, direct: direct));
      }
    } finally {
      lookup.close();
    }
    return result;
  }

  void advance(List<Pick> plan) {
    for (final pick in plan) {
      if (pick.direct) continue;
      final row = db.select(
        'SELECT 序号 FROM 名单 WHERE av号=? AND NOT EXISTS(SELECT 1 FROM feed WHERE aid=?)',
        [pick.aid, pick.aid],
      );
      if (row.isNotEmpty) {
        db.execute('UPDATE 进度 SET 当前播放进度=?', [row.first['序号']]);
        break;
      }
    }
  }

  void save(Candidate c, {bool imported = false}) {
    final data = c.data;
    db.execute(
      '''INSERT OR IGNORE INTO feed(aid,card,blocked,direct,stamp,arrival,dirty)
      SELECT ?,?,?,?,?,?,? WHERE EXISTS(SELECT 1 FROM pool WHERE aid=?)''',
      [
        c.aid,
        data == null ? null : jsonEncode(data),
        data == null || blocks(data) ? 1 : 0,
        c.direct ? 1 : 0,
        now,
        DateTime.now().microsecondsSinceEpoch,
        imported || data == null ? 0 : 1,
        c.aid,
      ],
    );
  }

  void trainSlice(String directory) {
    MetadataRecallLiteVersion.install(db);
    final index = MetadataIndex(db);
    try {
      index.refresh(directory, maintenance: true);
      MetadataRecallLiteVersion.train(db, clock);
    } finally {
      index.close();
    }
  }

  List<CardData> choose(
    int count,
    Set<int> reserved, {
    String? metadataDirectory,
  }) {
    if (metadataDirectory == null)
      return _choose(count, reserved, null, const []);
    final recall = MetadataRecallLiteVersion(db, clock, rng);
    try {
      final proposals = recall.propose(metadataDirectory, _eligible, reserved);
      return _choose(count, reserved, recall, proposals);
    } on IndexFailure catch (failure) {
      developer.log(failure.toString(), name: 'nostalgia');
      MetadataIndex.release();
      return _choose(count, reserved, null, const []);
    } finally {
      recall.index.close();
    }
  }

  List<CardData> _choose(
    int count,
    Set<int> reserved,
    MetadataRecallLiteVersion? recall,
    List<Proposal> proposals,
  ) {
    final s = clock;
    final rows = <int, Row>{};
    void add(String condition, String order, int limit) {
      for (final row in db.select(
        '''SELECT f.* FROM feed f WHERE $_eligible AND $condition
        AND EXISTS(SELECT 1 FROM pool p WHERE p.aid=f.aid) ORDER BY $order LIMIT ?''',
        [limit + reserved.length],
      )) {
        if (!reserved.contains(row['aid'])) rows[row['aid']] = row;
      }
    }

    final affinity = <int, double>{};
    for (final proposal in proposals) {
      final int id = proposal.row['aid'];
      rows[id] = proposal.row;
      affinity[id] = proposal.score;
    }
    add('direct=1 AND views=0', 'arrival', count);
    add('direct=0 AND due<=$s', 'due,arrival', 160);
    add('direct=0 AND due<=$s', 'arrival DESC', 64);
    if (rows.isEmpty &&
        db.select('''SELECT 1 FROM pool p LEFT JOIN feed f USING(aid)
      WHERE f.aid IS NULL OR ($_eligible AND views=0) LIMIT 1''').isEmpty) {
      add('views>=6 AND due>$s', 'seq', count);
    }
    final cards = <int, CardData>{
      for (final r in rows.values) r['aid'] as int: jsonDecode(r['card']),
    };
    final regular = <int>[], direct = <int>[];
    final scores = <int, double>{};
    final uncertainty = <int, double>{};
    for (final id in cards.keys) {
      if (rows[id]!['direct'] == 1) {
        direct.add(id);
        continue;
      }
      regular.add(id);
      scores[id] =
          profile.score(cards[id]!) +
          (affinity[id] ?? 0) +
          rng.nextDouble() * .2;
      uncertainty[id] = rng.nextDouble() / (1 + scores[id]!.abs());
    }
    final chosen = <CardData>[];
    final owners = <int, int>{};
    var slot = offset, owed = debt;
    while (chosen.length < count && (regular.isNotEmpty || direct.isNotEmpty)) {
      if (slot % 8 == 3) owed++;
      int id;
      if (direct.isNotEmpty &&
          ((owed > 0 && (slot % 8 == 3 || slot.isOdd)) || regular.isEmpty)) {
        id = direct.removeAt(0);
        owed = max(0, owed - 1);
      } else if (slot % 16 == 7) {
        id = regular.reduce(
          (a, b) => rows[a]!['arrival'] <= rows[b]!['arrival'] ? a : b,
        );
      } else {
        double score(int v) =>
            (slot % 16 == 15 ? uncertainty[v]! : scores[v]!) -
            3 * (owners[cards[v]!['owner']['mid']] ?? 0);
        id = regular.reduce((a, b) => score(a) >= score(b) ? a : b);
      }
      regular.remove(id);
      final data = cards[id]!;
      chosen.add(data);
      final mid = data['owner']['mid'] as int;
      owners[mid] = (owners[mid] ?? 0) + 1;
      slot++;
    }
    recall?.record(chosen);
    put('slots', slot);
    put('debt', owed);
    return chosen;
  }

  static const gaps = [300, 3000, 30000, 300000, 3000000, 0x3fffffffffffffff];
  static void feedback(
    Database db,
    int aid,
    int set,
    int clear,
    bool expose,
    List<String>? tags,
  ) {
    final row = db.select('SELECT views,card FROM feed WHERE aid=?', [
      aid,
    ]).firstOrNull;
    if (row == null) return;
    final s =
        (db
                    .select("SELECT val FROM engine WHERE key='clock'")
                    .firstOrNull?['val']
                as int? ??
            0) +
        (expose ? 1 : 0);
    if (expose) {
      db.execute("INSERT OR REPLACE INTO engine VALUES('clock',?)", [s]);
      db.execute('UPDATE feed SET views=views+1,direct=0,due=? WHERE aid=?', [
        s + gaps[min(5, row['views'] as int)],
        aid,
      ]);
    }
    if (tags != null && tags.isNotEmpty) {
      final card = jsonDecode(row['card']);
      card['tags'] = tags;
      db.execute('UPDATE feed SET card=?,dirty=1 WHERE aid=?', [
        jsonEncode(card),
        aid,
      ]);
    }
    db.execute('UPDATE feed SET flags=(flags|?)&?,stamp=?,seq=? WHERE aid=?', [
      set,
      ~clear,
      DateTime.now().millisecondsSinceEpoch,
      s,
      aid,
    ]);
  }
}
