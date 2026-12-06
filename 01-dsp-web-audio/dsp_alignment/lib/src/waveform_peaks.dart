import 'dart:math' as math;
import 'dart:typed_data';

/// A waveform reduced to one absolute peak per bucket, ready to paint or inspect.
class WaveformPeaks {
  const WaveformPeaks({required this.values, required this.bucketMs});

  /// Reduces mono [samples] at [sampleRate] to one peak per [bucketMs],
  /// normalised so the loudest bucket is 1.
  factory WaveformPeaks.fromSamples(Float64List samples, {required int sampleRate, int bucketMs = defaultBucketMs}) {
    final samplesPerBucket = math.max(1, sampleRate * bucketMs ~/ 1000);
    final bucketCount = (samples.length + samplesPerBucket - 1) ~/ samplesPerBucket;
    final values = Float32List(bucketCount);
    var loudest = 0.0;
    for (var bucket = 0; bucket < bucketCount; bucket++) {
      final start = bucket * samplesPerBucket;
      final end = math.min(samples.length, start + samplesPerBucket);
      var peak = 0.0;
      for (var index = start; index < end; index++) {
        final magnitude = samples[index].abs();
        if (magnitude > peak) peak = magnitude;
      }
      values[bucket] = peak;
      if (peak > loudest) loudest = peak;
    }
    if (loudest > 0) {
      for (var bucket = 0; bucket < bucketCount; bucket++) {
        values[bucket] = values[bucket] / loudest;
      }
    }
    return WaveformPeaks(values: values, bucketMs: bucketMs);
  }

  /// Peaks in [0, 1], one per [bucketMs] of audio.
  final Float32List values;

  /// How much audio one value stands for.
  final int bucketMs;

  int get durationMs => values.length * bucketMs;

  /// Twenty milliseconds: fifty peaks per second, plenty at any timeline zoom.
  static const int defaultBucketMs = 20;

  /// No audio: what a lane shows while its peaks are still loading.
  static final WaveformPeaks empty = WaveformPeaks(values: Float32List(0), bucketMs: defaultBucketMs);
}
