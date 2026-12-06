import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:soundstage_web_audio_lab/main.dart';
import 'package:soundstage_web_audio_lab/src/theme/lab_colors.dart';
import 'package:soundstage_web_audio_lab/src/visualizer/waveform_painter.dart';

void main() {
  group('WaveformPainter', () {
    test('shouldRepaint compares peaks, color, and zoom', () {
      final peaksA = WaveformPeaks(values: Float32List.fromList([0.2, 0.8]), bucketMs: 20);
      final peaksB = WaveformPeaks(values: Float32List.fromList([0.1, 0.9]), bucketMs: 20);

      final first = WaveformPainter(peaks: peaksA, pixelsPerSecond: 100, color: LabColors.halftoneBlue);
      final identical = WaveformPainter(peaks: peaksA, pixelsPerSecond: 100, color: LabColors.halftoneBlue);
      final zoomed = WaveformPainter(peaks: peaksA, pixelsPerSecond: 180, color: LabColors.halftoneBlue);
      final recolored = WaveformPainter(peaks: peaksA, pixelsPerSecond: 100, color: LabColors.googleGreen);
      final newPeaks = WaveformPainter(peaks: peaksB, pixelsPerSecond: 100, color: LabColors.halftoneBlue);

      expect(first.shouldRepaint(identical), isFalse);
      expect(first.shouldRepaint(zoomed), isTrue);
      expect(first.shouldRepaint(recolored), isTrue);
      expect(first.shouldRepaint(newPeaks), isTrue);
    });

    testWidgets('paints null, empty, and loaded peaks without throwing', (tester) async {
      final loaded = WaveformPeaks(values: Float32List.fromList([0.0, 0.4, 0.9, 0.2]), bucketMs: 20);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const SizedBox(
                  width: 300,
                  height: 60,
                  child: CustomPaint(
                    painter: WaveformPainter(peaks: null, pixelsPerSecond: 120, color: LabColors.halftoneBlue),
                  ),
                ),
                SizedBox(
                  width: 300,
                  height: 60,
                  child: CustomPaint(
                    painter: WaveformPainter(
                      peaks: WaveformPeaks.empty,
                      pixelsPerSecond: 120,
                      color: LabColors.halftoneBlue,
                    ),
                  ),
                ),
                SizedBox(
                  width: 300,
                  height: 60,
                  child: CustomPaint(
                    painter: WaveformPainter(peaks: loaded, pixelsPerSecond: 120, color: LabColors.halftoneBlue),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('SoundStageWebAudioLabApp layout', () {
    testWidgets('renders cleanly at 1280x800 desktop viewport', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const SoundStageWebAudioLabApp());
      await tester.pump();

      expect(find.text('Web Audio Synthesis & O(pixels) DSP Visualizer'), findsOneWidget);
      expect(find.text('Onset @ 600 ms'), findsOneWidget);
      expect(find.text('Onset @ 2100 ms'), findsOneWidget);
      expect(find.text('Onset @ 3800 ms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly at 600x900 narrow viewport', (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const SoundStageWebAudioLabApp());
      await tester.pump();

      expect(find.text('Web Audio Synthesis & O(pixels) DSP Visualizer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
