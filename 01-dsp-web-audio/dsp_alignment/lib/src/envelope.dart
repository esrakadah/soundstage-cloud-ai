import 'dart:math' as math;
import 'dart:typed_data';

/// A loudness envelope at a reduced sample rate.
///
/// [rate] is the real rate after decimation. It equals the requested target
/// rate when the source rate is a multiple of it (48 kHz to 1 kHz) and is
/// slightly off otherwise (44.1 kHz to 1 kHz gives 44 samples per block and
/// about 1002.3 Hz), which is why lag-to-milliseconds maths must use [rate].
class EnvelopeSignal {
  /// Creates an envelope from precomputed [values] at [rate] Hz.
  const EnvelopeSignal({required this.values, required this.rate});

  /// Zero-mean, unit-RMS loudness values.
  final Float64List values;

  /// Samples per second of [values].
  final double rate;

  /// Number of envelope samples.
  int get length => values.length;

  /// Milliseconds represented by [lag] envelope samples.
  double msForLag(int lag) => Duration.millisecondsPerSecond * lag / rate;

  /// Envelope samples closest to [milliseconds].
  int lagForMs(double milliseconds) => (milliseconds * rate / Duration.millisecondsPerSecond).round();
}

/// Rectify, box-average, decimate, subtract a moving average, remove the
/// mean, scale to unit RMS.
///
/// The moving average matters: without it a quiet intro followed by a loud
/// song gives even unrelated audio a correlation of about 0.3 at some lag,
/// because slow loudness trends dominate. With a half-second window the same
/// unrelated audio scores about 0.04 while real takes keep their beats.
class Envelope {
  Envelope._();

  /// Default width of the moving average that is subtracted.
  static const int defaultDetrendWindowMs = 500;

  /// Computes the envelope of mono [samples] recorded at [sampleRate],
  /// decimated to roughly [targetRate] Hz. Pass `detrendWindowMs: 0` to skip
  /// the moving-average subtraction.
  static EnvelopeSignal compute(
    Float64List samples, {
    required int sampleRate,
    required int targetRate,
    int detrendWindowMs = defaultDetrendWindowMs,
  }) {
    if (sampleRate <= 0 || targetRate <= 0) {
      throw ArgumentError('rates must be positive');
    }
    if (detrendWindowMs < 0) {
      throw ArgumentError('detrendWindowMs cannot be negative');
    }
    final blockLength = math.max(1, (sampleRate / targetRate).round());
    final rate = sampleRate / blockLength;
    final count = samples.length ~/ blockLength;
    final values = Float64List(count);
    var sum = 0.0;
    for (var index = 0; index < count; index++) {
      final blockStart = index * blockLength;
      var accumulator = 0.0;
      for (var offset = 0; offset < blockLength; offset++) {
        accumulator += samples[blockStart + offset].abs();
      }
      final value = accumulator / blockLength;
      values[index] = value;
      sum += value;
    }
    if (count > 0) {
      _subtractMovingAverage(values, rate: rate, windowMs: detrendWindowMs);
      sum = 0.0;
      for (var index = 0; index < count; index++) {
        sum += values[index];
      }
      final mean = sum / count;
      var sumOfSquares = 0.0;
      for (var index = 0; index < count; index++) {
        values[index] -= mean;
        sumOfSquares += values[index] * values[index];
      }
      final rms = math.sqrt(sumOfSquares / count);
      if (rms > 0) {
        for (var index = 0; index < count; index++) {
          values[index] /= rms;
        }
      }
    }
    return EnvelopeSignal(values: values, rate: rate);
  }

  /// Subtracts, from every sample, the mean of the samples inside a window of
  /// about [windowMs] centred on it. The window is clipped at both ends, so
  /// edge samples average over fewer neighbours instead of over zeros. Mirrors
  /// `envelope()` in tool/align_reference.py.
  static void _subtractMovingAverage(Float64List values, {required double rate, required int windowMs}) {
    final count = values.length;
    final halfWindow = (windowMs * rate / Duration.millisecondsPerSecond).round() ~/ 2;
    if (halfWindow <= 0 || count == 0) return;
    final prefix = Float64List(count + 1);
    for (var index = 0; index < count; index++) {
      prefix[index + 1] = prefix[index] + values[index];
    }
    for (var index = 0; index < count; index++) {
      final low = math.max(0, index - halfWindow);
      final high = math.min(count, index + halfWindow + 1);
      final trend = (prefix[high] - prefix[low]) / (high - low);
      values[index] -= trend;
    }
  }
}
