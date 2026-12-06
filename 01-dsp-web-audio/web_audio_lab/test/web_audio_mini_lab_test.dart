import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundstage_web_audio_lab/src/theme/lab_colors.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_mini_lab.dart';
import 'package:soundstage_web_audio_lab/src/web_audio/web_audio_synth.dart';

void main() {
  group('createWebAudioSynth (VM fallback)', () {
    test('produces resting buffers while stopped and harmonic bins when started', () {
      final synth = createWebAudioSynth();
      addTearDown(synth.dispose);

      expect(synth.isWebNative, isFalse);
      expect(synth.isPlaying, isFalse);
      expect(synth.waveform, SynthWaveform.sine);

      final timeDomain = Uint8List(WebAudioSynth.binCount);
      final spectrum = Uint8List(WebAudioSynth.binCount);

      synth.sampleTimeDomain(timeDomain);
      synth.sampleFrequencySpectrum(spectrum);
      expect(timeDomain.every((sample) => sample == 128), isTrue);
      expect(spectrum.every((bin) => bin == 0), isTrue);

      synth.start();
      expect(synth.isPlaying, isTrue);

      synth.sampleTimeDomain(timeDomain);
      synth.sampleFrequencySpectrum(spectrum);
      expect(timeDomain.any((sample) => sample != 128), isTrue);
      expect(spectrum.any((bin) => bin > 0), isTrue);

      synth.setWaveform(SynthWaveform.sawtooth);
      expect(synth.waveform, SynthWaveform.sawtooth);
      synth.setFrequency(1200);
      expect(synth.frequencyHz, WebAudioSynth.maxFrequencyHz);
      synth.setFrequency(50);
      expect(synth.frequencyHz, WebAudioSynth.minFrequencyHz);

      synth.stop();
      expect(synth.isPlaying, isFalse);
      synth.sampleTimeDomain(timeDomain);
      synth.sampleFrequencySpectrum(spectrum);
      expect(timeDomain.every((sample) => sample == 128), isTrue);
      expect(spectrum.every((bin) => bin == 0), isTrue);
    });
  });

  group('WebAudioMiniLab widget', () {
    testWidgets('toggles playback, switches waveform, and updates frequency slider', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: LabColors.navy),
          home: const Scaffold(
            body: SizedBox(width: 900, height: 640, child: WebAudioMiniLab()),
          ),
        ),
      );

      expect(find.byType(WebAudioMiniLab), findsOneWidget);
      expect(find.text('Play Synth'), findsOneWidget);
      expect(find.text('440 Hz'), findsOneWidget);

      await tester.tap(find.text('Play Synth'));
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.text('Stop Synth'), findsOneWidget);

      await tester.tap(find.text('Sawtooth'));
      await tester.pump(const Duration(milliseconds: 32));

      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged?.call(660);
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.text('660 Hz'), findsOneWidget);

      await tester.tap(find.text('Stop Synth'));
      await tester.pump();
      expect(find.text('Play Synth'), findsOneWidget);
    });

    testWidgets('disposes cleanly if removed while playing', (tester) async {
      final synth = createWebAudioSynth();
      addTearDown(synth.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: LabColors.navy),
          home: Scaffold(
            body: SizedBox(width: 900, height: 640, child: WebAudioMiniLab(synth: synth)),
          ),
        ),
      );

      await tester.tap(find.text('Play Synth'));
      await tester.pump(const Duration(milliseconds: 32));
      expect(synth.isPlaying, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(synth.isPlaying, isFalse);
    });
  });
}
