import 'dart:math' as math;
import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/src/alignment_result.dart';
import 'package:soundstage_dsp_alignment/src/cross_correlation.dart';
import 'package:soundstage_dsp_alignment/src/envelope.dart';

/// Tunables. The defaults match `tool/align_reference.py`.
class AlignerConfig {
  /// Creates a configuration; every parameter has the reference default.
  const AlignerConfig({
    this.envelopeRate = defaultEnvelopeRate,
    this.detrendWindowMs = Envelope.defaultDetrendWindowMs,
    this.refine = true,
    this.refineRate = defaultRefineRate,
    this.refineWindowMs = defaultRefineWindowMs,
    this.refineExcerptSeconds = defaultRefineExcerptSeconds,
    this.minOverlapFraction = defaultMinOverlapFraction,
    this.sidelobeExclusionMs = defaultSidelobeExclusionMs,
    this.curvePoints = defaultCurvePoints,
    this.curveSpanMs = defaultCurveSpanMs,
  });

  /// 1 kHz: 1 ms per envelope sample, thirty times finer than a video frame.
  static const int defaultEnvelopeRate = 1000;

  /// 8 kHz: 0.125 ms per envelope sample during refinement.
  static const int defaultRefineRate = 8000;

  /// Refinement searches this far either side of the coarse lag.
  static const int defaultRefineWindowMs = 40;

  /// Refinement uses the loudest excerpt of this length, not the whole song.
  static const int defaultRefineExcerptSeconds = 10;

  /// Lags are only considered when the signals overlap by at least this
  /// fraction of the shorter one, which keeps edge spikes out of the search.
  static const double defaultMinOverlapFraction = 0.25;

  /// Peaks closer than this to the main peak do not count as sidelobes.
  static const int defaultSidelobeExclusionMs = 50;

  /// Maximum number of points in the visualizer curve.
  static const int defaultCurvePoints = 512;

  /// The visualizer curve spans this far either side of the peak.
  static const int defaultCurveSpanMs = 2000;

  /// Sidelobe ratios are capped so results stay JSON-encodable.
  static const double maxPeakToSidelobe = 1000;

  /// Coarse search resolution in Hz.
  final int envelopeRate;

  /// Width of the moving average subtracted from every envelope; 0 disables it.
  final int detrendWindowMs;

  /// Whether to refine around the coarse lag at [refineRate].
  final bool refine;

  /// Refinement resolution in Hz.
  final int refineRate;

  /// Half-width of the refinement search, in milliseconds.
  final int refineWindowMs;

  /// Length of the master excerpt used for refinement.
  final int refineExcerptSeconds;

  /// Minimum overlap as a fraction of the shorter signal.
  final double minOverlapFraction;

  /// Half-width of the window around the peak excluded from sidelobes.
  final int sidelobeExclusionMs;

  /// Maximum number of curve points returned.
  final int curvePoints;

  /// Half-span of the returned curve, in milliseconds.
  final int curveSpanMs;
}

/// Aligns a take's camera audio to the master.
class Aligner {
  /// Creates an aligner; pass a custom [config] to tune it.
  const Aligner({this.config = const AlignerConfig()});

  /// Tunables in effect.
  final AlignerConfig config;

  /// Aligns [clip] to [master]. Both are mono PCM in [-1, 1] at [sampleRate].
  ///
  /// Heavy enough to belong in `Isolate.run` for a full song: a 4:15 master
  /// against a take of about the same length needs a 2^19-point FFT at 1 kHz,
  /// and four `Float64List`s of that size are 16 MiB.
  AlignmentResult align({
    required Float64List master,
    required Float64List clip,
    required int sampleRate,
  }) {
    final clipEnvelope = Envelope.compute(
      clip,
      sampleRate: sampleRate,
      targetRate: config.envelopeRate,
      detrendWindowMs: config.detrendWindowMs,
    );
    final masterEnvelope = Envelope.compute(
      master,
      sampleRate: sampleRate,
      targetRate: config.envelopeRate,
      detrendWindowMs: config.detrendWindowMs,
    );
    if (clipEnvelope.length < 2 || masterEnvelope.length < 2) {
      throw ArgumentError('signals are too short to align');
    }
    final correlation = CrossCorrelation.compute(clipEnvelope.values, masterEnvelope.values);
    final shorterLength = math.min(clipEnvelope.length, masterEnvelope.length);
    final minOverlap = math.max(1, (shorterLength * config.minOverlapFraction).floor());
    final lowestLag = -(masterEnvelope.length - minOverlap);
    final highestLag = clipEnvelope.length - minOverlap;

    var bestLag = lowestLag;
    var bestValue = double.negativeInfinity;
    for (var lag = lowestLag; lag <= highestLag; lag++) {
      final value = correlation.valueAt(lag);
      if (value > bestValue) {
        bestValue = value;
        bestLag = lag;
      }
    }

    final confidence = math.max<double>(
      0,
      _pearsonAtLag(clipEnvelope.values, masterEnvelope.values, bestLag),
    );
    final exclusionLags = clipEnvelope.lagForMs(config.sidelobeExclusionMs.toDouble());
    final peakToSidelobe = _peakToSidelobe(
      correlation,
      lowestLag: lowestLag,
      highestLag: highestLag,
      peakLag: bestLag,
      exclusionLags: exclusionLags,
    );
    final coarseOffsetMs = clipEnvelope.msForLag(bestLag);
    final curve = _curve(
      correlation,
      lowestLag: lowestLag,
      highestLag: highestLag,
      peakLag: bestLag,
      peakValue: bestValue,
      envelope: clipEnvelope,
    );

    var offsetMs = coarseOffsetMs;
    if (config.refine) {
      offsetMs = _refine(clip, master, sampleRate, coarseOffsetMs) ?? coarseOffsetMs;
    }
    return AlignmentResult(
      offsetMs: offsetMs,
      coarseOffsetMs: coarseOffsetMs,
      confidence: confidence,
      peakToSidelobe: peakToSidelobe,
      curve: curve,
      envelopeRate: clipEnvelope.rate,
    );
  }

  /// Pearson correlation over the overlapping region for [lag].
  static double _pearsonAtLag(Float64List clip, Float64List master, int lag) {
    final int clipStart;
    final int masterStart;
    final int overlap;
    if (lag >= 0) {
      clipStart = lag;
      masterStart = 0;
      overlap = math.min(clip.length - lag, master.length);
    } else {
      clipStart = 0;
      masterStart = -lag;
      overlap = math.min(clip.length, master.length + lag);
    }
    if (overlap < 2) return 0;
    var clipSum = 0.0;
    var masterSum = 0.0;
    for (var index = 0; index < overlap; index++) {
      clipSum += clip[clipStart + index];
      masterSum += master[masterStart + index];
    }
    final clipMean = clipSum / overlap;
    final masterMean = masterSum / overlap;
    var dot = 0.0;
    var clipNorm = 0.0;
    var masterNorm = 0.0;
    for (var index = 0; index < overlap; index++) {
      final clipValue = clip[clipStart + index] - clipMean;
      final masterValue = master[masterStart + index] - masterMean;
      dot += clipValue * masterValue;
      clipNorm += clipValue * clipValue;
      masterNorm += masterValue * masterValue;
    }
    final denominator = math.sqrt(clipNorm * masterNorm);
    return denominator > 0 ? dot / denominator : 0;
  }

  static double _peakToSidelobe(
    CrossCorrelation correlation, {
    required int lowestLag,
    required int highestLag,
    required int peakLag,
    required int exclusionLags,
  }) {
    final peak = correlation.valueAt(peakLag);
    var sidelobe = double.negativeInfinity;
    for (var lag = lowestLag; lag <= highestLag; lag++) {
      if ((lag - peakLag).abs() <= exclusionLags) continue;
      final value = correlation.valueAt(lag);
      if (value > sidelobe) sidelobe = value;
    }
    if (sidelobe <= 0 || peak <= 0) return AlignerConfig.maxPeakToSidelobe;
    return math.min(AlignerConfig.maxPeakToSidelobe, peak / sidelobe);
  }

  List<CorrelationPoint> _curve(
    CrossCorrelation correlation, {
    required int lowestLag,
    required int highestLag,
    required int peakLag,
    required double peakValue,
    required EnvelopeSignal envelope,
  }) {
    final spanLags = envelope.lagForMs(config.curveSpanMs.toDouble());
    final firstLag = math.max(lowestLag, peakLag - spanLags);
    final lastLag = math.min(highestLag, peakLag + spanLags);
    final lagCount = lastLag - firstLag + 1;
    if (lagCount <= 0) return const [];
    final step = math.max(1, (lagCount / config.curvePoints).ceil());
    final scale = peakValue > 0 ? 1 / peakValue : 1.0;
    final points = <CorrelationPoint>[];
    for (var lag = firstLag; lag <= lastLag; lag += step) {
      points.add(
        CorrelationPoint(
          lagMs: envelope.msForLag(lag),
          value: correlation.valueAt(lag) * scale,
        ),
      );
    }
    return points;
  }

  /// Searches around [coarseOffsetMs] at the refine rate, using the loudest
  /// excerpt of the master. Returns null when the excerpt does not fit inside
  /// the clip at any candidate lag.
  double? _refine(Float64List clip, Float64List master, int sampleRate, double coarseOffsetMs) {
    final clipEnvelope = Envelope.compute(
      clip,
      sampleRate: sampleRate,
      targetRate: config.refineRate,
      detrendWindowMs: config.detrendWindowMs,
    );
    final masterEnvelope = Envelope.compute(
      master,
      sampleRate: sampleRate,
      targetRate: config.refineRate,
      detrendWindowMs: config.detrendWindowMs,
    );
    final excerptLength = math.min(
      masterEnvelope.length,
      (config.refineExcerptSeconds * masterEnvelope.rate).round(),
    );
    if (excerptLength < 2) return null;
    final excerptStart = _loudestExcerptStart(masterEnvelope.values, excerptLength);

    // Centre the excerpt so the dot product below is a covariance.
    final excerpt = Float64List(excerptLength);
    var excerptSum = 0.0;
    for (var index = 0; index < excerptLength; index++) {
      excerpt[index] = masterEnvelope.values[excerptStart + index];
      excerptSum += excerpt[index];
    }
    final excerptMean = excerptSum / excerptLength;
    for (var index = 0; index < excerptLength; index++) {
      excerpt[index] -= excerptMean;
    }

    final coarseLag = clipEnvelope.lagForMs(coarseOffsetMs);
    final windowLags = clipEnvelope.lagForMs(config.refineWindowMs.toDouble());
    var bestLag = coarseLag;
    var bestValue = double.negativeInfinity;
    var found = false;
    for (var lag = coarseLag - windowLags; lag <= coarseLag + windowLags; lag++) {
      final clipStart = excerptStart + lag;
      final clipEnd = clipStart + excerptLength;
      if (clipStart < 0 || clipEnd > clipEnvelope.length) continue;
      // No clip mean is subtracted here, and it is not an omission.
      //
      // `excerpt` was mean-centred above, so its values sum to zero, and
      //
      //   sum (clip[s+i] - m) * excerpt[i]
      //     = sum clip[s+i] * excerpt[i]  -  m * sum excerpt[i]
      //     = sum clip[s+i] * excerpt[i]  -  0
      //
      // for any m at all. The mean was therefore computed, in its own full
      // pass over the excerpt, to subtract a term that is provably zero: half
      // the work of the hottest loop in the pipeline, for nothing.
      var dot = 0.0;
      for (var index = 0; index < excerptLength; index++) {
        dot += clipEnvelope.values[clipStart + index] * excerpt[index];
      }
      if (dot > bestValue) {
        bestValue = dot;
        bestLag = lag;
        found = true;
      }
    }
    return found ? clipEnvelope.msForLag(bestLag) : null;
  }

  /// Start index of the window with the most energy.
  static int _loudestExcerptStart(Float64List values, int windowLength) {
    if (windowLength >= values.length) return 0;
    var energy = 0.0;
    for (var index = 0; index < windowLength; index++) {
      energy += values[index] * values[index];
    }
    var bestEnergy = energy;
    var bestStart = 0;
    for (var start = 1; start + windowLength <= values.length; start++) {
      final leaving = values[start - 1];
      final entering = values[start + windowLength - 1];
      energy += entering * entering - leaving * leaving;
      if (energy > bestEnergy) {
        bestEnergy = energy;
        bestStart = start;
      }
    }
    return bestStart;
  }
}
