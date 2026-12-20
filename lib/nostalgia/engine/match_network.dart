import 'dart:math';
import 'dart:typed_data';

// Residual ranker: the untrained network leaves content retrieval unchanged.
// A checkpoint contains all trainable state (plain SGD, no optimizer slots).
class MatchNetwork {
  static const dimensions = 128, inputs = dimensions + 16, _hidden = 64;
  static const _stride = inputs + 2;
  final Float32List _weights;
  final _left = Float32List(_hidden), _right = Float32List(_hidden);

  MatchNetwork() : _weights = Float32List(_stride * _hidden) {
    final random = Random(7361);
    final scale = sqrt(6 / (inputs + _hidden));
    for (var h = 0; h < _hidden; h++) {
      for (var i = 0; i < inputs; i++) {
        _weights[h * _stride + i] = (2 * random.nextDouble() - 1) * scale;
      }
    }
  }

  MatchNetwork.restore(Uint8List data)
    : _weights = Float32List.sublistView(data);
  Uint8List get bytes => _weights.buffer.asUint8List(
    _weights.offsetInBytes,
    _weights.lengthInBytes,
  );

  double _forward(Float32List x, Float32List activation) {
    var total = 0.0;
    for (var h = 0; h < _hidden; h++) {
      final base = h * _stride;
      var z = _weights[base + inputs];
      for (var i = 0; i < inputs; i++) {
        z += _weights[base + i] * x[i];
      }
      // Softsign keeps gradients bounded for sparse, unstandardized inputs.
      activation[h] = z / (1 + z.abs());
      total += activation[h] * _weights[base + inputs + 1];
    }
    return total;
  }

  double score(Float32List input) => _forward(input, _left);

  // Gradient ascent on log sigmoid(preferred - skipped). Both forwards must
  // see the same weights; output weights are updated last for each unit.
  void trainPair(
    Float32List preferred,
    Float32List skipped,
    double confidence,
  ) {
    final margin = _forward(preferred, _left) - _forward(skipped, _right);
    final step = .025 * confidence / (1 + exp(margin));
    for (var h = 0; h < _hidden; h++) {
      final base = h * _stride;
      final output = base + inputs + 1;
      final a = 1 - _left[h].abs(), b = 1 - _right[h].abs();
      final delta = step * _weights[output];
      for (var i = 0; i < inputs; i++) {
        final w = _weights[base + i];
        _weights[base + i] =
            w * .99999 + delta * (a * a * preferred[i] - b * b * skipped[i]);
      }
      _weights[base + inputs] += delta * (a * a - b * b);
      _weights[output] =
          .9999 * _weights[output] + step * (_left[h] - _right[h]);
    }
  }
}
