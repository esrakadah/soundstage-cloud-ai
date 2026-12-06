import 'dart:js_interop';
import 'dart:typed_data';

import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth_interface.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_waveform.dart';

WebAudioSynth createPlatformSynth() => BrowserWebAudioSynth();

extension type _JsAudioNode(JSObject _) implements JSObject {}

@JS('AudioContext')
extension type _JsAudioContext._(JSObject _) implements JSObject {
  external factory _JsAudioContext();
  external _JsOscillatorNode createOscillator();
  external _JsGainNode createGain();
  external _JsAnalyserNode createAnalyser();
  external _JsAudioDestinationNode get destination;
  external String get state;
  external JSPromise<JSAny?> resume();
  external JSPromise<JSAny?> close();
}

extension type _JsAudioDestinationNode(JSObject _) implements _JsAudioNode {}

extension type _JsAudioParam(JSObject _) implements JSObject {
  external double get value;
  external set value(double nextValue);
}

extension type _JsOscillatorNode(JSObject _) implements _JsAudioNode {
  external String get type;
  external set type(String waveformType);
  external _JsAudioParam get frequency;
  external void connect(_JsAudioNode target);
  external void start();
  external void stop();
  external void disconnect();
}

extension type _JsGainNode(JSObject _) implements _JsAudioNode {
  external _JsAudioParam get gain;
  external void connect(_JsAudioNode target);
}

extension type _JsAnalyserNode(JSObject _) implements _JsAudioNode {
  external int get fftSize;
  external set fftSize(int size);
  external void connect(_JsAudioNode target);
  external void getByteTimeDomainData(JSUint8Array target);
  external void getByteFrequencyData(JSUint8Array target);
}

/// Browser-native Web Audio API implementation using `dart:js_interop`.
///
/// Lazily creates `AudioContext` on user gesture (`start`) to comply with
/// browser autoplay policies and feeds preallocated analyser buffers into
/// Flutter's `CustomPainter`.
class BrowserWebAudioSynth implements WebAudioSynth {
  static const double _defaultGain = 0.14;

  _JsAudioContext? _context;
  _JsOscillatorNode? _oscillator;
  _JsGainNode? _gainNode;
  _JsAnalyserNode? _analyser;
  JSUint8Array? _jsReadBuffer;

  bool _isPlaying = false;
  SynthWaveform _waveform = SynthWaveform.sine;
  double _frequencyHz = WebAudioSynth.defaultFrequencyHz;

  @override
  bool get isPlaying => _isPlaying;

  @override
  bool get isWebNative => true;

  @override
  SynthWaveform get waveform => _waveform;

  @override
  double get frequencyHz => _frequencyHz;

  @override
  void start() {
    if (_isPlaying) return;
    try {
      _connectGraph();
      _isPlaying = true;
    } on Object catch (_) {
      _isPlaying = false;
    }
  }

  void _connectGraph() {
    final context = _context ??= _JsAudioContext();
    if (context.state == 'suspended') {
      context.resume();
    }
    final oscillator = context.createOscillator();
    oscillator.type = _waveform.browserType;
    oscillator.frequency.value = _frequencyHz;

    final gain = _gainNode ??= context.createGain();
    gain.gain.value = _defaultGain;

    final analyser = _analyser ??= context.createAnalyser();
    analyser.fftSize = WebAudioSynth.fftSize;

    oscillator.connect(gain);
    gain.connect(analyser);
    analyser.connect(context.destination);
    oscillator.start();
    _oscillator = oscillator;
  }

  @override
  void stop() {
    _isPlaying = false;
    final oscillator = _oscillator;
    _oscillator = null;
    if (oscillator == null) return;
    try {
      oscillator.stop();
      oscillator.disconnect();
    } on Object catch (_) {}
  }

  @override
  void setWaveform(SynthWaveform waveform) {
    _waveform = waveform;
    final oscillator = _oscillator;
    if (oscillator != null) {
      oscillator.type = waveform.browserType;
    }
  }

  @override
  void setFrequency(double frequencyHz) {
    _frequencyHz = frequencyHz.clamp(WebAudioSynth.minFrequencyHz, WebAudioSynth.maxFrequencyHz);
    final oscillator = _oscillator;
    if (oscillator != null) {
      oscillator.frequency.value = _frequencyHz;
    }
  }

  @override
  void sampleTimeDomain(Uint8List target) {
    final analyser = _analyser;
    if (!_isPlaying || analyser == null) {
      target.fillRange(0, target.length, 128);
      return;
    }
    final buffer = _ensureJsBuffer(target.length);
    analyser.getByteTimeDomainData(buffer);
    final view = buffer.toDart;
    final count = target.length < view.length ? target.length : view.length;
    target.setRange(0, count, view);
  }

  @override
  void sampleFrequencySpectrum(Uint8List target) {
    final analyser = _analyser;
    if (!_isPlaying || analyser == null) {
      target.fillRange(0, target.length, 0);
      return;
    }
    final buffer = _ensureJsBuffer(target.length);
    analyser.getByteFrequencyData(buffer);
    final view = buffer.toDart;
    final count = target.length < view.length ? target.length : view.length;
    target.setRange(0, count, view);
  }

  JSUint8Array _ensureJsBuffer(int length) {
    final existing = _jsReadBuffer;
    if (existing != null && existing.toDart.length == length) {
      return existing;
    }
    final created = Uint8List(length).toJS;
    _jsReadBuffer = created;
    return created;
  }

  @override
  void dispose() {
    stop();
    final context = _context;
    _context = null;
    _gainNode = null;
    _analyser = null;
    _jsReadBuffer = null;
    if (context != null) {
      try {
        context.close();
      } on Object catch (_) {}
    }
  }
}
