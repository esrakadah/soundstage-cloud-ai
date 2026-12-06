import 'dart:math' as math;
import 'dart:typed_data';

import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth_interface.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_waveform.dart';

WebAudioSynth createPlatformSynth() => StubWebAudioSynth();

/// Deterministic pure-Dart oscillator fallback used in VM widget tests where
/// browser `AudioContext` is absent.
class StubWebAudioSynth implements WebAudioSynth {
  bool _isPlaying = false;
  SynthWaveform _waveform = SynthWaveform.sine;
  double _frequencyHz = WebAudioSynth.defaultFrequencyHz;
  double _phase = 0;

  @override
  bool get isPlaying => _isPlaying;

  @override
  bool get isWebNative => false;

  @override
  SynthWaveform get waveform => _waveform;

  @override
  double get frequencyHz => _frequencyHz;

  @override
  void start() {
    _isPlaying = true;
  }

  @override
  void stop() {
    _isPlaying = false;
  }

  @override
  void setWaveform(SynthWaveform waveform) {
    _waveform = waveform;
  }

  @override
  void setFrequency(double frequencyHz) {
    _frequencyHz = frequencyHz.clamp(WebAudioSynth.minFrequencyHz, WebAudioSynth.maxFrequencyHz);
  }

  @override
  void sampleTimeDomain(Uint8List target) {
    if (!_isPlaying) {
      target.fillRange(0, target.length, 128);
      return;
    }
    final cyclesAcrossWindow = (_frequencyHz / 110).clamp(1.5, 10.0);
    for (var index = 0; index < target.length; index++) {
      final normalized = ((index / target.length) * cyclesAcrossWindow + _phase) % 1.0;
      final amplitude = _sampleAmplitude(normalized);
      target[index] = (128 + amplitude * 92).round().clamp(0, 255);
    }
    _phase = (_phase + 0.045) % 1.0;
  }

  @override
  void sampleFrequencySpectrum(Uint8List target) {
    target.fillRange(0, target.length, 0);
    if (!_isPlaying || target.isEmpty) return;

    final fundamentalBin = ((_frequencyHz / 2400) * target.length).round().clamp(2, target.length - 1);
    final harmonicLimit = switch (_waveform) {
      SynthWaveform.sine => 1,
      SynthWaveform.sawtooth => 6,
      SynthWaveform.square => 5,
    };

    for (var harmonic = 1; harmonic <= harmonicLimit; harmonic++) {
      if (_waveform == SynthWaveform.square && harmonic.isEven) continue;
      final centerBin = fundamentalBin * harmonic;
      if (centerBin >= target.length) break;
      final peak = (235 / harmonic).round().clamp(16, 255);
      _splatPeak(target, centerBin, peak);
    }
  }

  @override
  void dispose() {
    _isPlaying = false;
  }

  double _sampleAmplitude(double cycleFraction) {
    return switch (_waveform) {
      SynthWaveform.sine => math.sin(2 * math.pi * cycleFraction),
      SynthWaveform.sawtooth => 2 * cycleFraction - 1,
      SynthWaveform.square => cycleFraction < 0.5 ? 0.9 : -0.9,
    };
  }

  void _splatPeak(Uint8List target, int centerBin, int peak) {
    for (var offset = -2; offset <= 2; offset++) {
      final bin = centerBin + offset;
      if (bin < 0 || bin >= target.length) continue;
      final attenuation = 1.0 - (offset.abs() * 0.3);
      final candidate = (peak * attenuation).round().clamp(0, 255);
      if (candidate > target[bin]) {
        target[bin] = candidate;
      }
    }
  }
}
