import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

/// A 16-bit mono WAV around [samples], optionally with a junk chunk before the
/// data and optionally lying about the data chunk's size.
Uint8List _wav(List<int> samples, {int sampleRate = 48000, bool withListChunk = false, int? declaredDataLength}) {
  final extra = withListChunk ? 8 + 4 : 0;
  final dataBytes = samples.length * 2;
  final bytes = Uint8List(44 + extra + dataBytes);
  final data = ByteData.sublistView(bytes);
  void ascii(int offset, String value) {
    for (var index = 0; index < value.length; index++) {
      bytes[offset + index] = value.codeUnitAt(index);
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  var offset = 36;
  if (withListChunk) {
    // AVFoundation writes metadata chunks before `data`; a reader that stops at
    // the first unknown chunk never reaches the audio.
    ascii(offset, 'LIST');
    data.setUint32(offset + 4, 4, Endian.little);
    ascii(offset + 8, 'INFO');
    offset += 12;
  }
  ascii(offset, 'data');
  data.setUint32(offset + 4, declaredDataLength ?? dataBytes, Endian.little);
  offset += 8;
  for (final sample in samples) {
    data.setInt16(offset, sample, Endian.little);
    offset += 2;
  }
  return bytes;
}

void main() {
  group('Reading only the header', () {
    test('Reports what the fmt chunk says, including the bit depth', () {
      final header = Wav.readHeader(_wav([0, 0, 0]));

      expect(header.sampleRate, 48000);
      expect(header.channelCount, 1);
      expect(header.bitsPerSample, 16, reason: 'WavData never carried this, which is why the header reader exists');
      expect(header.format, 1);
      expect(header.isFloat, isFalse);
    });

    test('Derives the frame count and the duration from the data chunk', () {
      final header = Wav.readHeader(_wav(List<int>.filled(48000, 0)));

      expect(header.frameCount, 48000);
      expect(header.durationMs, 1000);
      expect(header.bytesPerFrame, 2);
    });

    // This is what proves the reader never touched the audio: the samples are
    // not there at all and it still answers every question.
    test('Answers from a prefix, without the samples being present', () {
      final whole = _wav(List<int>.filled(48000, 1000));
      final prefix = Uint8List.sublistView(whole, 0, 44);

      final header = Wav.readHeader(prefix, fileLength: whole.length);

      expect(header.sampleRate, 48000);
      expect(header.bitsPerSample, 16);
      expect(header.frameCount, 48000);
      expect(header.durationMs, 1000);
    });

    test('Walks past a metadata chunk written before the audio', () {
      final header = Wav.readHeader(_wav([1, 2, 3], withListChunk: true));

      expect(header.frameCount, 3);
      expect(header.sampleRate, 48000);
    });

    // A recorder killed mid-take never patches the data chunk's size, because
    // the writer does that on stop. The file is still full of audio.
    test('Falls back to the file when the data chunk claims nothing', () {
      final header = Wav.readHeader(_wav(List<int>.filled(100, 5), declaredDataLength: 0));

      expect(header.dataLength, 200);
      expect(header.frameCount, 100);
    });

    test('Falls back when the data chunk claims more than exists', () {
      final header = Wav.readHeader(_wav(List<int>.filled(10, 5), declaredDataLength: 999999));

      expect(header.frameCount, 10);
    });

    test('Refuses a file that is not RIFF/WAVE', () {
      // What AVAudioRecorder writes when the path does not end in .wav.
      final caf = Uint8List.fromList('caff'.codeUnits + List<int>.filled(60, 0));

      expect(() => Wav.readHeader(caf), throwsA(isA<FormatException>()));
    });

    test('Round-trips what the encoder writes', () {
      final encoded = Wav.encode16(Float64List.fromList([0, 0.5, -0.5]), 44100);

      final header = Wav.readHeader(encoded);

      expect(header.sampleRate, 44100);
      expect(header.channelCount, 1);
      expect(header.bitsPerSample, 16);
      expect(header.frameCount, 3);
    });
  });

  group('Scanning for the loudest sample', () {
    test('Finds a peak that sits between two meter ticks', () {
      // 48000 frames is a second. A meter polled every 50 ms sees 20 of them;
      // this one loud sample sits between two of those looks, which is exactly
      // how a sampled peak misses a clip.
      final samples = List<int>.filled(48000, 100)..[12345] = 32767;

      expect(Wav.scanPeak(_wav(samples)), closeTo(1, 0.0001));
    });

    test('Finds it whether it is positive or negative', () {
      final negative = List<int>.filled(1000, 0)..[500] = -32768;

      expect(Wav.scanPeak(_wav(negative)), closeTo(1, 0.0001));
    });

    test('Reports silence as zero rather than something near it', () {
      expect(Wav.scanPeak(_wav(List<int>.filled(1000, 0))), 0);
    });

    test('Reports a quiet take as quiet', () {
      final quiet = List<int>.filled(1000, 0)..[10] = 3276;

      expect(Wav.scanPeak(_wav(quiet)), closeTo(0.1, 0.001));
    });

    test('Agrees with a full decode, which is the expensive way to ask', () {
      final samples = List<int>.generate(2000, (index) => (index % 200) * 150 - 15000);
      final bytes = _wav(samples);

      final decoded = Wav.decode(bytes).toMono();
      final loudest = decoded.map((sample) => sample.abs()).reduce((a, b) => a > b ? a : b);

      expect(Wav.scanPeak(bytes), closeTo(loudest, 0.0001));
    });

    test('Ignores bytes past the data chunk', () {
      final samples = List<int>.filled(100, 1000);
      final bytes = _wav(samples, declaredDataLength: 100);

      expect(Wav.scanPeak(bytes), closeTo(1000 / 32767, 0.001));
    });
  });
}
