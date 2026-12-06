/// One point of the correlation curve, for the visualizer.
class CorrelationPoint {
  /// Creates a point at [lagMs] with a normalised [value].
  const CorrelationPoint({required this.lagMs, required this.value});

  /// Lag in milliseconds.
  final double lagMs;

  /// Correlation normalised so the peak is 1.0.
  final double value;

  /// JSON form.
  Map<String, Object?> toJson() => {'lagMs': lagMs, 'value': value};
}

/// Where the song starts inside a take, and how sure we are.
class AlignmentResult {
  /// Creates a result; see the field docs for the meaning of each number.
  const AlignmentResult({
    required this.offsetMs,
    required this.coarseOffsetMs,
    required this.confidence,
    required this.peakToSidelobe,
    required this.curve,
    required this.envelopeRate,
  });

  /// Threshold below which the UI asks the user to check the clip.
  ///
  /// Takes filmed with the mix audible in the room score above 0.9; a take at
  /// roughly 0 dB signal-to-noise still aligns exactly but scores about 0.4;
  /// unrelated audio scores below 0.05. Tune on real clips in week one.
  static const double reliableConfidence = 0.3;

  /// Final offset in milliseconds: position of the song's first sample inside
  /// the clip. Positive means pre-roll, negative means the take started late.
  final double offsetMs;

  /// The offset before refinement, at envelope resolution (about 1 ms).
  final double coarseOffsetMs;

  /// Pearson correlation of the two envelopes at the chosen lag, clamped to
  /// [0, 1]. This is the number to trust.
  final double confidence;

  /// Peak height divided by the highest peak outside a small window around
  /// it. Weak for periodic music (a beat one bar later correlates almost as
  /// well), so it is reported, not relied on.
  final double peakToSidelobe;

  /// The correlation around the peak, for drawing.
  final List<CorrelationPoint> curve;

  /// Rate of the coarse envelope, in Hz.
  final double envelopeRate;

  /// Rounded offset for the composition model.
  int get offsetMsRounded => offsetMs.round();

  /// Whether the UI can accept this offset without asking the user.
  bool get isReliable => confidence >= reliableConfidence;

  /// JSON form, including the curve.
  Map<String, Object?> toJson() => {
    'offsetMs': offsetMs,
    'coarseOffsetMs': coarseOffsetMs,
    'confidence': confidence,
    'peakToSidelobe': peakToSidelobe,
    'envelopeRate': envelopeRate,
    'curve': curve.map((point) => point.toJson()).toList(),
  };

  @override
  String toString() =>
      'AlignmentResult(offset ${offsetMs.toStringAsFixed(1)} ms, confidence ${confidence.toStringAsFixed(3)})';
}
