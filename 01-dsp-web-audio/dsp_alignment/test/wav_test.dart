import 'dart:math' as math;
import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

void main() {
  test('16-bit mono round trip', () {
    final samples = Float64List.fromList(
      List.generate(1000, (frame) => math.sin(2 * math.pi * 440 * frame / 8000) * 0.5),
    );
    final bytes = Wav.encode16(samples, 8000);
    expect(bytes.length, 44 + 2000);
    final decoded = Wav.decode(bytes);
    expect(decoded.sampleRate, 8000);
    expect(decoded.channelCount, 1);
    expect(decoded.frameCount, 1000);
    for (var frame = 0; frame < samples.length; frame++) {
      expect(decoded.channels[0][frame], closeTo(samples[frame], 1 / 32768));
    }
    expect(decoded.toMono(), same(decoded.channels[0]));
  });

  test('clips out-of-range samples instead of wrapping', () {
    final samples = Float64List.fromList([1.5, -1.5, 0.0]);
    final decoded = Wav.decode(Wav.encode16(samples, 8000));
    expect(decoded.channels[0][0], closeTo(1.0, 1e-3));
    expect(decoded.channels[0][1], closeTo(-1.0, 1e-3));
  });

  test('rejects things that are not WAV files', () {
    expect(() => Wav.decode(Uint8List.fromList(List.filled(64, 0))), throwsFormatException);
  });

  test('decodes stereo 24-bit PCM written by hand and mixes it to mono', () {
    const frames = 4;
    final left = [0.5, -0.5, 0.25, 0.0];
    final right = [0.5, 0.5, -0.25, 0.0];
    const dataLength = frames * 2 * 3;
    final bytes = Uint8List(44 + dataLength);
    final data = ByteData.sublistView(bytes);
    void fourCc(int offset, String id) {
      for (var i = 0; i < 4; i++) {
        bytes[offset + i] = id.codeUnitAt(i);
      }
    }

    fourCc(0, 'RIFF');
    data.setUint32(4, 36 + dataLength, Endian.little);
    fourCc(8, 'WAVE');
    fourCc(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 2, Endian.little);
    data.setUint32(24, 48000, Endian.little);
    data.setUint32(28, 48000 * 6, Endian.little);
    data.setUint16(32, 6, Endian.little);
    data.setUint16(34, 24, Endian.little);
    fourCc(36, 'data');
    data.setUint32(40, dataLength, Endian.little);
    var position = 44;
    void write24(double sample) {
      var encoded = (sample * 8388607).round();
      if (encoded < 0) encoded += 0x1000000;
      bytes[position] = encoded & 0xFF;
      bytes[position + 1] = (encoded >> 8) & 0xFF;
      bytes[position + 2] = (encoded >> 16) & 0xFF;
      position += 3;
    }

    for (var frame = 0; frame < frames; frame++) {
      write24(left[frame]);
      write24(right[frame]);
    }

    final decoded = Wav.decode(bytes);
    expect(decoded.sampleRate, 48000);
    expect(decoded.channelCount, 2);
    expect(decoded.frameCount, frames);
    for (var frame = 0; frame < frames; frame++) {
      expect(decoded.channels[0][frame], closeTo(left[frame], 1e-6));
      expect(decoded.channels[1][frame], closeTo(right[frame], 1e-6));
    }
    final mono = decoded.toMono();
    expect(mono[0], closeTo(0.5, 1e-6));
    expect(mono[1], closeTo(0.0, 1e-6));
    expect(mono[2], closeTo(0.0, 1e-6));
  });
}
