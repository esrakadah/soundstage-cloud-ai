import 'dart:typed_data';

import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_waveform.dart';

/// Live synthesis and FFT spectrum probe.
///
/// Uses browser Web Audio (`AudioContext`, `OscillatorNode`, `AnalyserNode`)
/// on Flutter Web and a pure-Dart math fallback in VM widget tests.
abstract interface class WebAudioSynth {
  static const int fftSize = 256;
  static const int binCount = fftSize ~/ 2;
  static const double minFrequencyHz = 220;
  static const double maxFrequencyHz = 880;
  static const double defaultFrequencyHz = 440;

  bool get isPlaying;
  bool get isWebNative;
  SynthWaveform get waveform;
  double get frequencyHz;

  void start();
  void stop();
  void setWaveform(SynthWaveform waveform);
  void setFrequency(double frequencyHz);

  /// Writes unsigned 8-bit time-domain samples (`0..255`, midpoint `128`) into
  /// [target] without allocating a return buffer.
  void sampleTimeDomain(Uint8List target);

  /// Writes unsigned 8-bit FFT magnitude bins (`0..255`) into [target] without
  /// allocating a return buffer.
  void sampleFrequencySpectrum(Uint8List target);

  void dispose();
}
