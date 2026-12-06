import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:soundstage_web_audio_lab/src/theme/lab_colors.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth.dart';

/// Interactive browser synthesis and real-time canvas visualizer.
class WebAudioMiniLab extends StatefulWidget {
  const WebAudioMiniLab({this.synth, super.key});

  final WebAudioSynth? synth;

  @override
  State<WebAudioMiniLab> createState() => _WebAudioMiniLabState();
}

class _WebAudioMiniLabState extends State<WebAudioMiniLab> with SingleTickerProviderStateMixin {
  late final WebAudioSynth _synth;
  late final Ticker _ticker;
  final Uint8List _timeDomain = Uint8List(WebAudioSynth.binCount);
  final Uint8List _spectrum = Uint8List(WebAudioSynth.binCount);
  int _frameVersion = 0;

  @override
  void initState() {
    super.initState();
    _synth = widget.synth ?? createWebAudioSynth();
    _ticker = createTicker(_handleTick);
    _synth.sampleTimeDomain(_timeDomain);
    _synth.sampleFrequencySpectrum(_spectrum);
  }

  @override
  void dispose() {
    _ticker.dispose();
    if (widget.synth == null) {
      _synth.dispose();
    } else {
      _synth.stop();
    }
    super.dispose();
  }

  void _handleTick(Duration _) {
    if (!mounted || !_synth.isPlaying) return;
    _synth.sampleTimeDomain(_timeDomain);
    _synth.sampleFrequencySpectrum(_spectrum);
    setState(() => _frameVersion++);
  }

  void _togglePlayback() {
    if (_synth.isPlaying) {
      _synth.stop();
      _ticker.stop();
      _synth.sampleTimeDomain(_timeDomain);
      _synth.sampleFrequencySpectrum(_spectrum);
      setState(() => _frameVersion++);
      return;
    }
    _synth.start();
    if (_synth.isPlaying) {
      _synth.sampleTimeDomain(_timeDomain);
      _synth.sampleFrequencySpectrum(_spectrum);
      if (!_ticker.isActive) {
        _ticker.start();
      }
    }
    setState(() => _frameVersion++);
  }

  void _selectWaveform(SynthWaveform waveform) {
    _synth.setWaveform(waveform);
    if (_synth.isPlaying) {
      _synth.sampleTimeDomain(_timeDomain);
      _synth.sampleFrequencySpectrum(_spectrum);
    }
    setState(() => _frameVersion++);
  }

  void _updateFrequency(double frequencyHz) {
    _synth.setFrequency(frequencyHz);
    if (_synth.isPlaying) {
      _synth.sampleTimeDomain(_timeDomain);
      _synth.sampleFrequencySpectrum(_spectrum);
    }
    setState(() => _frameVersion++);
  }

  @override
  Widget build(BuildContext context) {
    final modeLabel = _synth.isWebNative ? 'LIVE WEB AUDIO API' : 'PURE-DART DSP FALLBACK';
    final modeColor = _synth.isWebNative ? LabColors.googleGreen : LabColors.halftoneBlue;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: LabColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: LabColors.halftoneBlue.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _ModeBadge(label: modeLabel, color: modeColor),
              const Spacer(),
              FilledButton.icon(
                onPressed: _togglePlayback,
                style: FilledButton.styleFrom(
                  backgroundColor: _synth.isPlaying ? LabColors.googleRed : LabColors.googleBlue,
                  foregroundColor: LabColors.navy,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                ),
                icon: Icon(_synth.isPlaying ? Icons.stop : Icons.play_arrow, size: 18),
                label: Text(
                  _synth.isPlaying ? 'Stop Synth' : 'Play Synth',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final shape in SynthWaveform.values)
                      ChoiceChip(
                        label: Text(shape.label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        selected: _synth.waveform == shape,
                        onSelected: (_) => _selectWaveform(shape),
                        selectedColor: LabColors.halftoneBlue.withValues(alpha: 0.25),
                        backgroundColor: LabColors.surfaceInset,
                        side: BorderSide(
                          color: _synth.waveform == shape ? LabColors.halftoneBlue : LabColors.outline,
                        ),
                        labelStyle: TextStyle(
                          color: _synth.waveform == shape ? LabColors.offWhite : LabColors.mutedText,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${_synth.frequencyHz.round()} Hz',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: LabColors.googleYellow,
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: LabColors.halftoneBlue,
              inactiveTrackColor: LabColors.outline,
              thumbColor: LabColors.googleYellow,
              overlayColor: LabColors.googleYellow.withValues(alpha: 0.16),
            ),
            child: Slider(
              min: WebAudioSynth.minFrequencyHz,
              max: WebAudioSynth.maxFrequencyHz,
              value: _synth.frequencyHz,
              onChanged: _updateFrequency,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _CanvasFrame(
                    label: 'TIME DOMAIN · OSCILLOSCOPE',
                    accentColor: LabColors.googleBlue,
                    painter: OscilloscopePainter(samples: _timeDomain, version: _frameVersion),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: _CanvasFrame(
                    label: 'FREQUENCY DOMAIN · ANALYSERNODE FFT (${WebAudioSynth.binCount} BINS)',
                    accentColor: LabColors.halftonePink,
                    painter: SpectrumPainter(bins: _spectrum, version: _frameVersion),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeBadge extends StatelessWidget {
  const _ModeBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _CanvasFrame extends StatelessWidget {
  const _CanvasFrame({required this.label, required this.accentColor, required this.painter});

  final String label;
  final Color accentColor;
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: LabColors.surfaceInset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: LabColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: accentColor,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ClipRect(
              child: CustomPaint(painter: painter, child: const SizedBox.expand()),
            ),
          ),
        ],
      ),
    );
  }
}

/// Draws 8-bit PCM samples (`0..255`, midpoint `128`) as an `O(pixels)` path.
class OscilloscopePainter extends CustomPainter {
  const OscilloscopePainter({required this.samples, required this.version});

  final Uint8List samples;
  final int version;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final centerY = size.height / 2;
    final axisPaint = Paint()
      ..color = LabColors.outline
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, centerY), Offset(size.width, centerY), axisPaint);

    if (samples.isEmpty) return;
    final columns = math.max(2, size.width.floor());
    final path = Path();
    final halfSpan = size.height / 2 - 4;
    for (var column = 0; column < columns; column++) {
      final sampleIndex = (column * samples.length) ~/ columns;
      final normalized = (samples[sampleIndex] - 128) / 128.0;
      final x = column.toDouble();
      final y = centerY - normalized * halfSpan;
      if (column == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final wavePaint = Paint()
      ..color = LabColors.googleBlue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    canvas.drawPath(path, wavePaint);
  }

  @override
  bool shouldRepaint(covariant OscilloscopePainter oldDelegate) =>
      oldDelegate.version != version || oldDelegate.samples != samples;
}

/// Draws FFT magnitude bins bounded strictly by available pixel width.
class SpectrumPainter extends CustomPainter {
  const SpectrumPainter({required this.bins, required this.version});

  final Uint8List bins;
  final int version;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || bins.isEmpty) return;
    const barPitch = 6.0;
    const barWidth = 4.0;
    final barCount = math.max(1, (size.width / barPitch).floor());
    final shader = const LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [LabColors.googleGreen, LabColors.halftoneBlue, LabColors.halftonePink],
    ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final barPaint = Paint()..shader = shader;
    final maxBarHeight = size.height - 2;
    for (var bar = 0; bar < barCount; bar++) {
      final fromBin = (bar * bins.length) ~/ barCount;
      final toBin = math.max(fromBin + 1, ((bar + 1) * bins.length) ~/ barCount);
      var peak = 0;
      for (var bin = fromBin; bin < toBin && bin < bins.length; bin++) {
        if (bins[bin] > peak) peak = bins[bin];
      }
      final fraction = math.max(0.03, peak / 255.0);
      final height = fraction * maxBarHeight;
      final left = bar * barPitch;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, size.height - height, barWidth, height),
          const Radius.circular(2),
        ),
        barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant SpectrumPainter oldDelegate) =>
      oldDelegate.version != version || oldDelegate.bins != bins;
}
