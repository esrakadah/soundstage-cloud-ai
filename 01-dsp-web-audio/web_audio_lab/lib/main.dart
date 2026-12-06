import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:soundstage_web_audio_lab/src/theme/lab_colors.dart';
import 'package:soundstage_web_audio_lab/src/visualizer/waveform_painter.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_mini_lab.dart';

void main() {
  runApp(const SoundStageWebAudioLabApp());
}

/// Stage 1 interactive lab pairing live Web Audio synthesis with O(pixels)
/// waveform and onset visualization.
class SoundStageWebAudioLabApp extends StatelessWidget {
  const SoundStageWebAudioLabApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SoundStage Web Audio & DSP Lab',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: LabColors.navy,
        colorScheme: const ColorScheme.dark(
          surface: LabColors.navy,
          primary: LabColors.googleBlue,
          secondary: LabColors.halftoneBlue,
          onSurface: LabColors.offWhite,
        ),
      ),
      home: const _LabHomePage(),
    );
  }
}

class _LabHomePage extends StatefulWidget {
  const _LabHomePage();

  @override
  State<_LabHomePage> createState() => _LabHomePageState();
}

class _LabHomePageState extends State<_LabHomePage> {
  static const int _sampleRateHz = 8000;
  static const int _durationSeconds = 6;
  static const double _defaultPixelsPerSecond = 120;
  static const double _wideBreakpoint = 900;

  late final WaveformPeaks _peaks;
  late final List<int> _onsetsMs;
  double _pixelsPerSecond = _defaultPixelsPerSecond;

  @override
  void initState() {
    super.initState();
    _peaks = _buildSyntheticVocalPeaks();
    _onsetsMs = OnsetDetector.detect(_peaks);
  }

  static WaveformPeaks _buildSyntheticVocalPeaks() {
    const sampleCount = _sampleRateHz * _durationSeconds;
    final samples = Float64List(sampleCount);
    const phraseWindows = [
      (startMs: 600, endMs: 1500, amplitude: 0.78),
      (startMs: 2100, endMs: 3100, amplitude: 0.92),
      (startMs: 3800, endMs: 4900, amplitude: 0.85),
    ];

    for (var index = 0; index < sampleCount; index++) {
      final ms = (index * 1000) / _sampleRateHz;
      var value = 0.02 * math.sin(2 * math.pi * 60 * (index / _sampleRateHz));
      for (final window in phraseWindows) {
        if (ms >= window.startMs && ms <= window.endMs) {
          final carrier = math.sin(2 * math.pi * 220 * (index / _sampleRateHz));
          value = window.amplitude * carrier;
          break;
        }
      }
      samples[index] = value;
    }
    return WaveformPeaks.fromSamples(samples, sampleRate: _sampleRateHz);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _LabHeader(),
              const SizedBox(height: 16),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth >= _wideBreakpoint) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Expanded(flex: 6, child: WebAudioMiniLab()),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 5,
                            child: _WaveformOnsetPanel(
                              peaks: _peaks,
                              onsetsMs: _onsetsMs,
                              pixelsPerSecond: _pixelsPerSecond,
                              onZoomChanged: (value) => setState(() => _pixelsPerSecond = value),
                            ),
                          ),
                        ],
                      );
                    }
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 460, child: WebAudioMiniLab()),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 360,
                            child: _WaveformOnsetPanel(
                              peaks: _peaks,
                              onsetsMs: _onsetsMs,
                              pixelsPerSecond: _pixelsPerSecond,
                              onZoomChanged: (value) => setState(() => _pixelsPerSecond = value),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LabHeader extends StatelessWidget {
  const _LabHeader();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'SoundStage Cloud AI · Stage 1',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: LabColors.halftoneBlue,
          ),
        ),
        SizedBox(height: 4),
        Text(
          'Web Audio Synthesis & O(pixels) DSP Visualizer',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: LabColors.offWhite,
          ),
        ),
      ],
    );
  }
}

class _WaveformOnsetPanel extends StatelessWidget {
  const _WaveformOnsetPanel({
    required this.peaks,
    required this.onsetsMs,
    required this.pixelsPerSecond,
    required this.onZoomChanged,
  });

  final WaveformPeaks peaks;
  final List<int> onsetsMs;
  final double pixelsPerSecond;
  final ValueChanged<double> onZoomChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: LabColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: LabColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'WAVEFORM PEAKS & ONSET DETECTOR',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: LabColors.googleGreen,
                  ),
                ),
              ),
              Text(
                '${pixelsPerSecond.round()} px/s',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: LabColors.googleYellow,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${peaks.values.length} buckets (${peaks.bucketMs} ms each) · ${onsetsMs.length} vocal onsets detected',
            style: const TextStyle(fontSize: 13, color: LabColors.mutedText),
          ),
          Slider(
            min: 60,
            max: 240,
            value: pixelsPerSecond,
            onChanged: onZoomChanged,
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: LabColors.surfaceInset,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: LabColors.outline),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        painter: WaveformPainter(
                          peaks: peaks,
                          pixelsPerSecond: pixelsPerSecond,
                          color: LabColors.halftoneBlue,
                        ),
                      ),
                      for (final onsetMs in onsetsMs)
                        if ((onsetMs / 1000.0) * pixelsPerSecond <= constraints.maxWidth)
                          Positioned(
                            left: (onsetMs / 1000.0) * pixelsPerSecond,
                            top: 0,
                            bottom: 0,
                            child: Container(
                              width: 2,
                              color: LabColors.googleYellow.withValues(alpha: 0.85),
                            ),
                          ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final onsetMs in onsetsMs)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: LabColors.surfaceInset,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: LabColors.googleYellow.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    'Onset @ $onsetMs ms',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: LabColors.googleYellow,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
