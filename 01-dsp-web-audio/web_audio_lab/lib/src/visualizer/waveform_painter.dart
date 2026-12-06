import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';

/// Paints [WaveformPeaks] as a symmetric bar waveform. One bar per pixel
/// column, each the loudest bucket under that column, so the drawing is
/// correct at every zoom and never paints more bars than there are pixels.
class WaveformPainter extends CustomPainter {
  const WaveformPainter({
    required this.peaks,
    required this.pixelsPerSecond,
    required this.color,
    this.minimumBarFraction = 0.04,
  });

  /// Null while the lane is still loading: a flat placeholder is drawn.
  final WaveformPeaks? peaks;
  final double pixelsPerSecond;
  final Color color;

  /// Even silence shows a hairline, so an empty stretch reads as audio that
  /// is there and quiet rather than as a missing file.
  final double minimumBarFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final loaded = peaks;
    if (loaded == null || loaded.values.isEmpty) {
      final paint = Paint()
        ..color = color.withValues(alpha: 0.25)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(0, centerY), Offset(size.width, centerY), paint);
      return;
    }
    final shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        color.withValues(alpha: 0.95),
        color.withValues(alpha: 0.65),
        color.withValues(alpha: 0.95),
      ],
      stops: const [0.0, 0.5, 1.0],
    ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final paint = Paint()
      ..shader = shader
      ..strokeWidth = 1;
    final maxHalfHeight = size.height / 2 - 2;
    final msPerPixel = 1000 / pixelsPerSecond;
    final columns = size.width.floor();
    for (var column = 0; column < columns; column++) {
      final fromMs = column * msPerPixel;
      final toMs = fromMs + msPerPixel;
      final fromBucket = (fromMs / loaded.bucketMs).floor();
      final toBucket = math.min(loaded.values.length, math.max(fromBucket + 1, (toMs / loaded.bucketMs).ceil()));
      if (fromBucket >= loaded.values.length) break;
      var peak = 0.0;
      for (var bucket = fromBucket; bucket < toBucket; bucket++) {
        peak = math.max(peak, loaded.values[bucket]);
      }
      final halfHeight = math.max(minimumBarFraction, peak) * maxHalfHeight;
      final x = column + 0.5;
      canvas.drawLine(Offset(x, centerY - halfHeight), Offset(x, centerY + halfHeight), paint);
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) =>
      oldDelegate.peaks != peaks || oldDelegate.color != color || oldDelegate.pixelsPerSecond != pixelsPerSecond;
}
