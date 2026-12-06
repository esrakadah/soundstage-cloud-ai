import 'dart:math' as math;

import 'package:soundstage_dsp_alignment/src/waveform_peaks.dart';

/// Finds where the vocal stem gets loud after being quiet, so a tapped sync
/// point can snap to the moment the singing really starts. Runs on the same
/// 20 ms peaks the timeline draws; no second decode.
///
/// An onset is a bucket that is louder than the loudest of the few buckets
/// just before it by at least [riseThreshold], at least [minimumGapMs] after
/// the previous onset. Comparing with the immediate past (not a long average)
/// means a sustained note never produces a second onset.
abstract final class OnsetDetector {
  /// How much louder than the preceding [lookbackMs] a bucket must be.
  static const double riseThreshold = 0.25;

  /// The stretch just before a bucket that it must jump out of.
  static const int lookbackMs = 60;

  /// Two onsets closer than this are one phrase start.
  static const int minimumGapMs = 250;

  /// Buckets quieter than this never start a phrase.
  static const double silenceFloor = 0.08;

  /// A tap lands within about this much of the real start; a person tapping
  /// along is late by 100 to 200 ms on average.
  static const int defaultSnapWindowMs = 180;

  /// Onset times in milliseconds, ascending.
  static List<int> detect(WaveformPeaks peaks) {
    final values = peaks.values;
    final onsets = <int>[];
    final lookbackBuckets = math.max(1, lookbackMs ~/ peaks.bucketMs);
    var lastOnsetMs = -minimumGapMs;
    for (var index = 0; index < values.length; index++) {
      var recent = 0.0;
      for (var back = math.max(0, index - lookbackBuckets); back < index; back++) {
        recent = math.max(recent, values[back]);
      }
      final value = values[index];
      final ms = index * peaks.bucketMs;
      if (value >= silenceFloor && value - recent >= riseThreshold && ms - lastOnsetMs >= minimumGapMs) {
        onsets.add(ms);
        lastOnsetMs = ms;
      }
    }
    return onsets;
  }

  /// The onset nearest to [ms] within [windowMs], or [ms] itself.
  static int snap(int ms, List<int> onsets, {int windowMs = defaultSnapWindowMs}) {
    var best = ms;
    var bestDistance = windowMs + 1;
    for (final onset in onsets) {
      final distance = (onset - ms).abs();
      if (distance < bestDistance) {
        best = onset;
        bestDistance = distance;
      }
      if (onset > ms + windowMs) break;
    }
    return best;
  }
}
