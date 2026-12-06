import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

int bestLagOf(CrossCorrelation correlation) {
  var bestLag = correlation.minLag;
  for (var lag = correlation.minLag; lag <= correlation.maxLag; lag++) {
    if (correlation.valueAt(lag) > correlation.valueAt(bestLag)) bestLag = lag;
  }
  return bestLag;
}

void main() {
  group('Envelope', () {
    test('decimates by an integer block and reports the exact rate', () {
      final samples = Float64List(48000);
      final envelope = Envelope.compute(samples, sampleRate: 48000, targetRate: 1000);
      expect(envelope.length, 1000);
      expect(envelope.rate, 1000.0);
      expect(envelope.msForLag(250), 250.0);
      expect(envelope.lagForMs(37), 37);
    });

    test('reports the effective rate when the block does not divide evenly', () {
      final samples = Float64List(44100);
      final envelope = Envelope.compute(samples, sampleRate: 44100, targetRate: 1000);
      // 44100 / 1000 = 44.1, so blocks of 44 samples and about 1002.3 Hz.
      expect(envelope.length, 44100 ~/ 44);
      expect(envelope.rate, closeTo(44100 / 44, 1e-9));
      expect(envelope.msForLag(envelope.lagForMs(1840)), closeTo(1840, 0.5));
    });

    test('is zero-mean and unit-RMS, and a burst shows up where it happened', () {
      final samples = Float64List(8000 * 4);
      for (var index = 8000 * 2; index < 8000 * 2 + 400; index++) {
        samples[index] = (index.isEven ? 1.0 : -1.0) * 0.8;
      }
      final envelope = Envelope.compute(samples, sampleRate: 8000, targetRate: 1000);
      var sum = 0.0;
      var sumOfSquares = 0.0;
      for (final value in envelope.values) {
        sum += value;
        sumOfSquares += value * value;
      }
      expect(sum / envelope.length, closeTo(0, 1e-9));
      expect(sumOfSquares / envelope.length, closeTo(1, 1e-9));
      var peakIndex = 0;
      for (var index = 1; index < envelope.length; index++) {
        if (envelope.values[index] > envelope.values[peakIndex]) peakIndex = index;
      }
      expect(peakIndex, inInclusiveRange(2000, 2049));
    });

    test('silence gives an all-zero envelope instead of NaNs', () {
      final envelope = Envelope.compute(Float64List(4000), sampleRate: 8000, targetRate: 1000);
      for (final value in envelope.values) {
        expect(value, 0.0);
      }
    });
  });

  group('CrossCorrelation', () {
    test('finds a positive shift: the master appears later in the clip', () {
      final master = Float64List(16);
      master[2] = 1;
      final clip = Float64List(24);
      clip[5] = 1;
      final correlation = CrossCorrelation.compute(clip, master);
      expect(correlation.valueAt(3), closeTo(1, 1e-9));
      expect(correlation.valueAt(0), closeTo(0, 1e-9));
      expect(correlation.valueAt(-3), closeTo(0, 1e-9));
      expect(bestLagOf(correlation), 3);
    });

    test('finds a negative shift: the clip started after the master began', () {
      final master = Float64List(16);
      master[5] = 1;
      final clip = Float64List(16);
      clip[2] = 1;
      final correlation = CrossCorrelation.compute(clip, master);
      expect(correlation.valueAt(-3), closeTo(1, 1e-9));
      expect(bestLagOf(correlation), -3);
    });

    test('overlap counts follow the lag', () {
      final correlation = CrossCorrelation.compute(Float64List(10), Float64List(6));
      expect(correlation.minLag, -5);
      expect(correlation.maxLag, 9);
      expect(correlation.overlapAt(0), 6);
      expect(correlation.overlapAt(4), 6);
      expect(correlation.overlapAt(7), 3);
      expect(correlation.overlapAt(-2), 4);
      expect(correlation.overlapAt(-5), 1);
    });
  });
}
