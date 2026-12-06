/// Supported oscillator shapes for live Web Audio synthesis.
enum SynthWaveform {
  sine,
  sawtooth,
  square;

  String get label => switch (this) {
    SynthWaveform.sine => 'Sine',
    SynthWaveform.sawtooth => 'Sawtooth',
    SynthWaveform.square => 'Square',
  };

  String get browserType => name;
}
