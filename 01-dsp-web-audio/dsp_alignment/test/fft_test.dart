import 'dart:math' as math;
import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

/// Textbook O(n^2) DFT to check the FFT against.
(Float64List, Float64List) naiveDft(Float64List real, Float64List imaginary) {
  final size = real.length;
  final outReal = Float64List(size);
  final outImaginary = Float64List(size);
  for (var bin = 0; bin < size; bin++) {
    var sumReal = 0.0;
    var sumImaginary = 0.0;
    for (var sampleIndex = 0; sampleIndex < size; sampleIndex++) {
      final angle = -2 * math.pi * bin * sampleIndex / size;
      final cosine = math.cos(angle);
      final sine = math.sin(angle);
      sumReal += real[sampleIndex] * cosine - imaginary[sampleIndex] * sine;
      sumImaginary += real[sampleIndex] * sine + imaginary[sampleIndex] * cosine;
    }
    outReal[bin] = sumReal;
    outImaginary[bin] = sumImaginary;
  }
  return (outReal, outImaginary);
}

void main() {
  test('nextPowerOfTwo', () {
    expect(Fft.nextPowerOfTwo(1), 1);
    expect(Fft.nextPowerOfTwo(2), 2);
    expect(Fft.nextPowerOfTwo(3), 4);
    expect(Fft.nextPowerOfTwo(1000), 1024);
    expect(Fft.nextPowerOfTwo(1025), 2048);
  });

  test('rejects sizes that are not powers of two', () {
    expect(() => Fft(12), throwsArgumentError);
    expect(() => Fft(0), throwsArgumentError);
  });

  for (final size in [1, 2, 4, 8, 16, 64]) {
    test('matches a naive DFT for size $size', () {
      final random = math.Random(size);
      final real = Float64List.fromList(List.generate(size, (_) => random.nextDouble() * 2 - 1));
      final imaginary = Float64List.fromList(List.generate(size, (_) => random.nextDouble() * 2 - 1));
      final (expectedReal, expectedImaginary) = naiveDft(real, imaginary);
      Fft(size).forward(real, imaginary);
      for (var index = 0; index < size; index++) {
        expect(real[index], closeTo(expectedReal[index], 1e-9), reason: 'real[$index]');
        expect(imaginary[index], closeTo(expectedImaginary[index], 1e-9), reason: 'imaginary[$index]');
      }
    });
  }

  test('inverse undoes forward', () {
    const size = 1024;
    final random = math.Random(42);
    final originalReal = Float64List.fromList(List.generate(size, (_) => random.nextDouble() * 2 - 1));
    final real = Float64List.fromList(originalReal);
    final imaginary = Float64List(size);
    final fft = Fft(size);
    fft.forward(real, imaginary);
    fft.inverse(real, imaginary);
    for (var index = 0; index < size; index++) {
      expect(real[index], closeTo(originalReal[index], 1e-9));
      expect(imaginary[index], closeTo(0, 1e-9));
    }
  });

  test('a pure tone lands in a single bin', () {
    const size = 256;
    const bin = 7;
    final real = Float64List(size);
    final imaginary = Float64List(size);
    for (var sampleIndex = 0; sampleIndex < size; sampleIndex++) {
      real[sampleIndex] = math.cos(2 * math.pi * bin * sampleIndex / size);
    }
    Fft(size).forward(real, imaginary);
    expect(real[bin], closeTo(size / 2, 1e-6));
    expect(real[size - bin], closeTo(size / 2, 1e-6));
    for (var binIndex = 0; binIndex < size; binIndex++) {
      if (binIndex == bin || binIndex == size - bin) continue;
      expect(real[binIndex].abs() + imaginary[binIndex].abs(), lessThan(1e-6), reason: 'bin $binIndex');
    }
  });

  test('satisfies Parseval theorem (energy conservation between time and frequency domains)', () {
    const size = 512;
    final random = math.Random(99);
    final timeReal = Float64List.fromList(List.generate(size, (_) => random.nextDouble() * 2 - 1));
    final timeImaginary = Float64List.fromList(List.generate(size, (_) => random.nextDouble() * 2 - 1));

    var timeEnergy = 0.0;
    for (var index = 0; index < size; index++) {
      timeEnergy += timeReal[index] * timeReal[index] + timeImaginary[index] * timeImaginary[index];
    }

    final freqReal = Float64List.fromList(timeReal);
    final freqImaginary = Float64List.fromList(timeImaginary);
    Fft(size).forward(freqReal, freqImaginary);

    var freqEnergy = 0.0;
    for (var index = 0; index < size; index++) {
      freqEnergy += freqReal[index] * freqReal[index] + freqImaginary[index] * freqImaginary[index];
    }

    // Parseval's theorem: sum(|x[n]|^2) = (1/N) * sum(|X[k]|^2)
    expect(freqEnergy / size, closeTo(timeEnergy, 1e-9));
  });

  test('preserves Hermitian conjugate symmetry for real-valued audio signals', () {
    const size = 256;
    final random = math.Random(101);
    final realInput = Float64List.fromList(List.generate(size, (_) => random.nextDouble() * 2 - 1));
    final imaginaryInput = Float64List(size);

    Fft(size).forward(realInput, imaginaryInput);

    // For purely real time inputs, X[N - k] = conj(X[k]):
    // Re(X[N-k]) == Re(X[k]), Im(X[N-k]) == -Im(X[k])
    for (var bin = 1; bin < size ~/ 2; bin++) {
      final symmetricBin = size - bin;
      expect(realInput[symmetricBin], closeTo(realInput[bin], 1e-9), reason: 'Re symmetry at bin $bin');
      expect(imaginaryInput[symmetricBin], closeTo(-imaginaryInput[bin], 1e-9), reason: 'Im anti-symmetry at bin $bin');
    }
  });

  test('a 2^20 transform runs in a reasonable time', () {
    const size = 1 << 20;
    final real = Float64List(size);
    final imaginary = Float64List(size);
    real[3] = 1;
    final stopwatch = Stopwatch()..start();
    Fft(size).forward(real, imaginary);
    stopwatch.stop();
    expect(real[0], closeTo(1, 1e-9));
    // Generous bound; the point is that a full-song alignment stays interactive.
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 20)));
  });
}
