import 'dart:math' as math;
import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/src/fft.dart';

/// Linear cross-correlation of a clip against the master, via the FFT.
///
/// `valueAt(lag)` is `sum over t of clip[t + lag] * master[t]`. A peak at a
/// given lag means the master appears that many samples into the clip, so
/// the lag is the offset in the composition package's sense. Negative lags
/// are stored at the end of the circular buffer, which `valueAt` hides.
class CrossCorrelation {
  CrossCorrelation._(this._values, this.size, this.clipLength, this.masterLength);

  /// Computes the correlation of [clip] against [master].
  factory CrossCorrelation.compute(Float64List clip, Float64List master) {
    if (clip.isEmpty || master.isEmpty) {
      throw ArgumentError('signals must not be empty');
    }
    final size = Fft.nextPowerOfTwo(clip.length + master.length - 1);
    final fft = Fft(size);
    final clipReal = Float64List(size)..setRange(0, clip.length, clip);
    final clipImaginary = Float64List(size);
    final masterReal = Float64List(size)..setRange(0, master.length, master);
    final masterImaginary = Float64List(size);
    fft.forward(clipReal, clipImaginary);
    fft.forward(masterReal, masterImaginary);
    // Multiply the clip spectrum by the conjugate of the master spectrum.
    for (var index = 0; index < size; index++) {
      final aReal = clipReal[index];
      final aImaginary = clipImaginary[index];
      final bReal = masterReal[index];
      final bImaginaryConjugate = -masterImaginary[index];
      clipReal[index] = aReal * bReal - aImaginary * bImaginaryConjugate;
      clipImaginary[index] = aReal * bImaginaryConjugate + aImaginary * bReal;
    }
    fft.inverse(clipReal, clipImaginary);
    return CrossCorrelation._(clipReal, size, clip.length, master.length);
  }

  final Float64List _values;

  /// Length of the circular buffer, a power of two.
  final int size;

  /// Number of clip samples.
  final int clipLength;

  /// Number of master samples.
  final int masterLength;

  /// Most negative lag with any overlap: the clip starts as the master ends.
  int get minLag => -(masterLength - 1);

  /// Most positive lag with any overlap: the master starts as the clip ends.
  int get maxLag => clipLength - 1;

  /// Correlation at [lag]; lags outside [minLag, maxLag] have no overlap.
  double valueAt(int lag) => _values[lag % size];

  /// Number of samples overlapping at [lag].
  int overlapAt(int lag) {
    if (lag >= 0) {
      final remaining = clipLength - lag;
      return remaining < masterLength ? math.max(0, remaining) : masterLength;
    }
    final remaining = masterLength + lag;
    return remaining < clipLength ? math.max(0, remaining) : clipLength;
  }
}
