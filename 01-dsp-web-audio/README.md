# Stage 1: Pure-Dart DSP & Flutter Web Audio Lab

Companion code for Article 1 and the DevFest Istanbul 2026 talk.

## Architecture

1. **`dsp_alignment/` (`soundstage_dsp_alignment`)**: Pure-Dart library with zero runtime dependencies.
   - `Fft`: 114-line iterative radix-2 complex FFT with precomputed twiddles.
   - `Envelope`: rectifies mono PCM, box-averages to ~1 kHz, subtracts a 500 ms moving average to suppress room bleed, and scales to unit RMS.
   - `CrossCorrelation` + `Aligner`: coarse FFT cross-correlation and 8 kHz sample refinement.
   - `WaveformPeaks` + `OnsetDetector`: reduces mono PCM to 20 ms peak buckets once and snaps delayed human lyric taps within a 180 ms window.
2. **`web_audio_lab/` (`soundstage_web_audio_lab`)**: Flutter Web and VM-tested visualizer app.
   - Conditional `WebAudioSynth`: `dart:js_interop` (`AudioContext`, `OscillatorNode`, `GainNode`, `AnalyserNode`) on Web, plus a pure-Dart math oscillator fallback for VM tests.
   - `OscilloscopePainter`, `SpectrumPainter`, and `WaveformPainter`: `O(pixels)` `CustomPainter` loops that render in constant frame time at any audio duration.

## Verification & Local Run

```bash
# From repository root
fvm flutter pub get
make lint
make web-build
make run-web
```
