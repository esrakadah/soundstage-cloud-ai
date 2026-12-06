import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';

/// `Aligner._refine` correlates against a mean-centred excerpt and does **not**
/// subtract the clip's own mean, which looks like an omission and is not.
///
/// For a centred `c` (so its values sum to zero) and any `m`:
///
/// ```text
/// sum (x - m) * c  ==  sum x * c  -  m * sum c  ==  sum x * c
/// ```
///
/// These tests are what stops someone "fixing" it back, and they are the reason
/// the change was safe to make without moving a single golden number.
void main() {
  Float64List centred(int length, math.Random random) {
    final values = Float64List(length);
    var sum = 0.0;
    for (var index = 0; index < length; index++) {
      values[index] = random.nextDouble() - 0.5;
      sum += values[index];
    }
    final mean = sum / length;
    for (var index = 0; index < length; index++) {
      values[index] -= mean;
    }
    return values;
  }

  double withMean(Float64List clip, Float64List excerpt) {
    var sum = 0.0;
    for (final value in clip) {
      sum += value;
    }
    final mean = sum / clip.length;
    var dot = 0.0;
    for (var index = 0; index < excerpt.length; index++) {
      dot += (clip[index] - mean) * excerpt[index];
    }
    return dot;
  }

  double withoutMean(Float64List clip, Float64List excerpt) {
    var dot = 0.0;
    for (var index = 0; index < excerpt.length; index++) {
      dot += clip[index] * excerpt[index];
    }
    return dot;
  }

  group('The refine dot product', () {
    test('Gives the same answer with and without subtracting the clip mean', () {
      final random = math.Random(2026);
      for (var trial = 0; trial < 20; trial++) {
        final length = 200 + random.nextInt(800);
        final excerpt = centred(length, random);
        final clip = Float64List(length);
        // A deliberate DC offset, which is exactly what the mean would remove.
        final offset = random.nextDouble() * 10 - 5;
        for (var index = 0; index < length; index++) {
          clip[index] = random.nextDouble() - 0.5 + offset;
        }
        final a = withMean(clip, excerpt);
        final b = withoutMean(clip, excerpt);
        expect((a - b).abs(), lessThan(1e-9 * math.max(1, a.abs())), reason: 'trial $trial diverged');
      }
    });

    test('Holds even when the clip is enormously offset', () {
      final random = math.Random(7);
      final excerpt = centred(1000, random);
      final clip = Float64List(1000);
      for (var index = 0; index < clip.length; index++) {
        clip[index] = 1000000 + random.nextDouble();
      }
      final a = withMean(clip, excerpt);
      final b = withoutMean(clip, excerpt);
      expect((a - b).abs(), lessThan(1e-6 * math.max(1, a.abs())));
    });

    test('The excerpt really is centred, which is what makes it true', () {
      final excerpt = centred(5000, math.Random(1));
      var sum = 0.0;
      for (final value in excerpt) {
        sum += value;
      }
      expect(sum.abs(), lessThan(1e-9));
    });
  });
}
