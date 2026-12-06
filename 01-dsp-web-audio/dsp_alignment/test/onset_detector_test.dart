import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

void main() {
  group('WaveformPeaks.fromSamples', () {
    test('normalizes the loudest bucket to 1.0 across 20 ms buckets', () {
      const sampleRate = 1000;
      final samples = Float64List(100);
      for (var index = 20; index < 40; index++) {
        samples[index] = 0.25;
      }
      for (var index = 60; index < 80; index++) {
        samples[index] = -0.5;
      }

      final peaks = WaveformPeaks.fromSamples(samples, sampleRate: sampleRate);

      expect(peaks.bucketMs, WaveformPeaks.defaultBucketMs);
      expect(peaks.values.length, 5);
      expect(peaks.durationMs, 100);
      expect(peaks.values[0], closeTo(0.0, 1e-6));
      expect(peaks.values[1], closeTo(0.5, 1e-6));
      expect(peaks.values[3], closeTo(1.0, 1e-6));
    });

    test('handles silent audio without dividing by zero', () {
      final peaks = WaveformPeaks.fromSamples(Float64List(40), sampleRate: 1000);
      expect(peaks.values, everyElement(0.0));
    });
  });

  group('OnsetDetector.detect', () {
    test('detects sharp vocal phrase starts and ignores sustained notes', () {
      final values = Float32List(60);
      // Quiet floor before 400 ms (bucket 20)
      for (var bucket = 0; bucket < 20; bucket++) {
        values[bucket] = 0.03;
      }
      // Sustained phrase from 400 ms to 900 ms (buckets 20..44)
      for (var bucket = 20; bucket < 45; bucket++) {
        values[bucket] = 0.72;
      }
      // Brief pause, then second phrase at 1000 ms (bucket 50)
      for (var bucket = 45; bucket < 50; bucket++) {
        values[bucket] = 0.04;
      }
      for (var bucket = 50; bucket < 60; bucket++) {
        values[bucket] = 0.85;
      }

      final peaks = WaveformPeaks(values: values, bucketMs: 20);
      expect(OnsetDetector.detect(peaks), [400, 1000]);
    });

    test('enforces minimumGapMs between closely spaced bursts', () {
      final values = Float32List(30);
      values[5] = 0.6; // 100 ms
      values[10] = 0.8; // 200 ms -> only 100 ms later, suppressed
      values[20] = 0.75; // 400 ms -> 300 ms later, accepted

      final peaks = WaveformPeaks(values: values, bucketMs: 20);
      expect(OnsetDetector.detect(peaks), [100, 400]);
    });

    test('ignores rises below silenceFloor', () {
      final values = Float32List(10);
      values[4] = 0.07;
      final peaks = WaveformPeaks(values: values, bucketMs: 20);
      expect(OnsetDetector.detect(peaks), isEmpty);
    });
  });

  group('OnsetDetector.snap', () {
    test('snaps delayed human taps to nearest onset within window and leaves far taps unchanged', () {
      const onsets = [1000, 2400, 4000];
      expect(OnsetDetector.snap(1140, onsets), 1000);
      expect(OnsetDetector.snap(2260, onsets), 2400);
      expect(OnsetDetector.snap(1500, onsets), 1500);
      expect(OnsetDetector.snap(4180, onsets), 4000);
      expect(OnsetDetector.snap(4181, onsets), 4181);
    });
  });
}
