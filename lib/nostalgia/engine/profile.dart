import 'dart:math';

typedef CardData = Map<String, dynamic>;

// Bit 32 also represents historical uploader rejections, not an AV ban.
const notInterestedFlag = 1 << 8;
const dislikeFlag = 1 << 9;
const blockedAvFlags = notInterestedFlag | dislikeFlag;

// Feedback is rebuilt from current flags, so undoing an action removes its weight.
double reward(int flags, int views) {
  if (flags & (32 | blockedAvFlags) != 0) return -8;
  if (flags & 1 == 0) return views > 1 ? -.2 : 0;
  final total =
      1 +
      (flags & 2 != 0 ? 4 : 0) +
      (flags & 4 != 0 ? 6 : 0) +
      (flags & 8 != 0 ? 7 : 0) +
      (flags & 16 != 0
          ? 3
          : flags & 64 != 0
          ? 2
          : 0);
  return sqrt(total.toDouble()) - (flags & 128 != 0 ? 1 : 0);
}

Set<String> features(CardData card) {
  final title = (card['title'] as String).toLowerCase();
  final duration = card['duration'] as int;
  return {
    'u:${card['owner']['mid']}',
    if (card['tid'] != null) 'c:${card['tid']}',
    if (card['pubdate'] != null) 'y:${card['pubdate'] ~/ 31557600}',
    if (duration > 0) 'd:${duration.bitLength}',
    for (final tag in card['tags'] ?? const []) 't:$tag',
    for (final word in RegExp(r'[a-z0-9]+|[\u3400-\u9fff]+').allMatches(title))
      ..._grams(word[0]!),
  };
}

Iterable<String> _grams(String word) sync* {
  if (word.length <= 2 || word.codeUnitAt(0) < 128) {
    yield word;
    return;
  }
  for (var i = 1; i < word.length; i++) {
    yield word.substring(i - 1, i + 1);
  }
}

class _Arm {
  double good = 0, bad = 0, hit = 0, miss = 0;
}

class Profile {
  Profile(this.random);
  final Random random;
  final _arms = <int, _Arm>{};
  final _weights = <String, double>{};
  final _df = <String, int>{};
  int _docs = 0;
  static const scales = [1, 16, 128, 1024, 8192];
  int _key(int rank, int size, int scale) => scale + (rank - 1) * scale ~/ size;

  void learn(
    int rank,
    int size,
    bool valid,
    int views,
    int flags,
    double days,
    int age,
    CardData? data,
  ) {
    final weight =
        .45 * pow(.5, days / 90) +
        .35 * pow(.5, days / 7) +
        .20 * pow(.5, age / 30);
    final value = reward(flags, views);
    for (final scale in scales) {
      if (scale > size) break;
      final arm = _arms.putIfAbsent(_key(rank, size, scale), _Arm.new);
      if (valid) {
        arm.good++;
      } else {
        arm.bad++;
      }
      if (views > 0 || flags != 0) {
        if (value > 0) {
          arm.hit += weight * value;
        } else {
          arm.miss += weight * (value < 0 ? 1 : .1);
        }
      }
    }
    if (data == null) return;
    _docs++;
    for (final term in features(data)) {
      _df[term] = (_df[term] ?? 0) + 1;
      if (value != 0) _weights[term] = (_weights[term] ?? 0) + weight * value;
    }
  }

  double score(CardData data) {
    var dot = 0.0, norm = 0.0;
    for (final term in features(data)) {
      final idf = 1 + log((_docs + 1) / ((_df[term] ?? 0) + 1));
      dot += (_weights[term] ?? 0) * idf * idf;
      norm += idf * idf;
    }
    return dot / sqrt(max(1, norm));
  }

  // Marsaglia–Tsang; a ratio of independent gamma variates is beta distributed.
  double _gamma(double a) {
    if (a < 1) return _gamma(a + 1) * pow(random.nextDouble(), 1 / a);
    final d = a - 1 / 3, c = 1 / sqrt(9 * d);
    while (true) {
      final x =
          sqrt(-2 * log(1 - random.nextDouble())) *
          cos(2 * pi * random.nextDouble());
      final u = 1 + c * x;
      if (u <= 0) continue;
      final v = u * u * u;
      if (log(random.nextDouble()) < .5 * x * x + d * (1 - v + log(v)))
        return d * v;
    }
  }

  double _beta(double a, double b) {
    final x = _gamma(a);
    return x / (x + _gamma(b));
  }

  double jump(int rank, int size) {
    double a = 1, b = 1, c = 1, d = 1;
    for (final scale in scales) {
      if (scale > size) break;
      final arm = _arms[_key(rank, size, scale)];
      final yieldPrior = 12 * a / (a + b), interestPrior = 12 * c / (c + d);
      a = 1 + yieldPrior + (arm?.good ?? 0);
      b = 13 - yieldPrior + (arm?.bad ?? 0);
      c = 1 + interestPrior + (arm?.hit ?? 0);
      d = 13 - interestPrior + (arm?.miss ?? 0);
      if (arm == null) break;
    }
    return _beta(a, b) * _beta(c, d);
  }
}
