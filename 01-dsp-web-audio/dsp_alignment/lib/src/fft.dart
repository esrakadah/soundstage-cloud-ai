import 'dart:math' as math;
import 'dart:typed_data';

/// Iterative radix-2 complex FFT with precomputed twiddles.
///
/// 114 lines, which is the point: when the one FFT package on pub.dev
/// has not been touched for two years, this is what replacing it costs.
class Fft {
  /// Creates a transform for [size] points; [size] must be a power of two.
  factory Fft(int size) {
    if (size <= 0 || (size & (size - 1)) != 0) {
      throw ArgumentError.value(size, 'size', 'must be a power of two');
    }
    final bitCount = _log2(size);
    final reversedIndices = Uint32List(size);
    for (var index = 0; index < size; index++) {
      reversedIndices[index] = _reverseBits(index, bitCount);
    }
    final half = size ~/ 2;
    final cosines = Float64List(half);
    final sines = Float64List(half);
    for (var index = 0; index < half; index++) {
      final angle = -2 * math.pi * index / size;
      cosines[index] = math.cos(angle);
      sines[index] = math.sin(angle);
    }
    return Fft._(size, reversedIndices, cosines, sines);
  }

  const Fft._(this.size, this._reversedIndices, this._cosines, this._sines);

  /// Number of complex points per transform.
  final int size;
  final Uint32List _reversedIndices;
  final Float64List _cosines;
  final Float64List _sines;

  /// Smallest power of two that is at least [count].
  static int nextPowerOfTwo(int count) {
    var power = 1;
    while (power < count) {
      power <<= 1;
    }
    return power;
  }

  /// In-place forward transform of the complex signal ([real], [imaginary]).
  void forward(Float64List real, Float64List imaginary) => _transform(real, imaginary, inverse: false);

  /// In-place inverse transform, scaled by 1/size so that
  /// `inverse(forward(x)) == x`.
  void inverse(Float64List real, Float64List imaginary) {
    _transform(real, imaginary, inverse: true);
    final scale = 1 / size;
    for (var index = 0; index < size; index++) {
      real[index] *= scale;
      imaginary[index] *= scale;
    }
  }

  void _transform(Float64List real, Float64List imaginary, {required bool inverse}) {
    if (real.length != size || imaginary.length != size) {
      throw ArgumentError('buffers must have length $size');
    }
    for (var index = 0; index < size; index++) {
      final swapIndex = _reversedIndices[index];
      if (swapIndex > index) {
        final realTemp = real[index];
        real[index] = real[swapIndex];
        real[swapIndex] = realTemp;
        final imaginaryTemp = imaginary[index];
        imaginary[index] = imaginary[swapIndex];
        imaginary[swapIndex] = imaginaryTemp;
      }
    }
    for (var length = 2; length <= size; length <<= 1) {
      final half = length >> 1;
      final twiddleStep = size ~/ length;
      for (var start = 0; start < size; start += length) {
        for (var offset = 0; offset < half; offset++) {
          final twiddleIndex = offset * twiddleStep;
          final twiddleReal = _cosines[twiddleIndex];
          final twiddleImaginary = inverse ? -_sines[twiddleIndex] : _sines[twiddleIndex];
          final upper = start + offset;
          final lower = upper + half;
          final productReal = real[lower] * twiddleReal - imaginary[lower] * twiddleImaginary;
          final productImaginary = real[lower] * twiddleImaginary + imaginary[lower] * twiddleReal;
          real[lower] = real[upper] - productReal;
          imaginary[lower] = imaginary[upper] - productImaginary;
          real[upper] += productReal;
          imaginary[upper] += productImaginary;
        }
      }
    }
  }

  static int _log2(int count) {
    var bits = 0;
    while ((1 << bits) < count) {
      bits++;
    }
    return bits;
  }

  static int _reverseBits(int value, int bitCount) {
    var remaining = value;
    var reversed = 0;
    for (var bit = 0; bit < bitCount; bit++) {
      reversed = (reversed << 1) | (remaining & 1);
      remaining >>= 1;
    }
    return reversed;
  }
}
