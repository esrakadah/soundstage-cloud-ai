import 'dart:math' as math;
import 'dart:typed_data';

/// Decoded PCM audio, one Float64List per channel, samples in [-1, 1].
class WavData {
  /// Creates decoded audio at [sampleRate] with one list per channel.
  const WavData({required this.sampleRate, required this.channels});

  /// Frames per second.
  final int sampleRate;

  /// One list of samples per channel.
  final List<Float64List> channels;

  /// Number of channels.
  int get channelCount => channels.length;

  /// Number of frames (samples per channel).
  int get frameCount => channels.isEmpty ? 0 : channels.first.length;

  /// Length in seconds.
  double get durationSeconds => frameCount / sampleRate;

  /// Average of all channels.
  Float64List toMono() {
    if (channels.length == 1) return channels.first;
    final mono = Float64List(frameCount);
    for (final channel in channels) {
      for (var frame = 0; frame < mono.length; frame++) {
        mono[frame] += channel[frame];
      }
    }
    final scale = 1 / channels.length;
    for (var frame = 0; frame < mono.length; frame++) {
      mono[frame] *= scale;
    }
    return mono;
  }
}

/// Minimal RIFF/WAVE reader and writer: PCM 8, 16, 24 and 32 bit and IEEE
/// float 32 and 64, mono or multichannel. Enough for DAW exports and for the
/// test fixtures; the app itself decodes through AVFoundation.
/// What a WAV file's header says about it, without reading a single sample.
///
/// Exists because the interesting questions about a recording, what rate it
/// landed at and how long it is, are answered by 44 bytes, while [Wav.decode]
/// answers them by materialising every sample: a four minute 48 kHz mono take
/// is 23 MB of bytes becoming 92 MB of doubles. [WavData] also never carried
/// [bitsPerSample] at all, so the expensive route could not answer the one
/// question a recorder most needs to ask.
class WavHeader {
  const WavHeader({
    required this.format,
    required this.channelCount,
    required this.sampleRate,
    required this.bitsPerSample,
    required this.dataStart,
    required this.dataLength,
  });

  /// 1 for integer PCM, 3 for IEEE float, already resolved through a
  /// `WAVE_FORMAT_EXTENSIBLE` sub-format GUID when there was one.
  final int format;

  final int channelCount;
  final int sampleRate;
  final int bitsPerSample;

  /// Byte offset of the first sample.
  final int dataStart;

  /// Length of the data chunk in bytes, already reconciled with the file.
  final int dataLength;

  int get bytesPerSample => bitsPerSample ~/ Wav.bitsPerByte;

  int get bytesPerFrame => bytesPerSample * channelCount;

  int get frameCount => bytesPerFrame == 0 ? 0 : dataLength ~/ bytesPerFrame;

  int get durationMs => sampleRate == 0 ? 0 : (frameCount * 1000) ~/ sampleRate;

  bool get isFloat => format == Wav.formatFloat;

  @override
  String toString() =>
      'WavHeader($sampleRate Hz, $channelCount ch, $bitsPerSample bit, '
      'format $format, ${durationMs}ms)';
}

class Wav {
  Wav._();

  static const int _formatPcm = 1;

  /// IEEE float, which a header reader has to be able to name.
  static const int formatFloat = 3;
  static const int _formatFloat = formatFloat;
  static const int _formatExtensible = 0xFFFE;

  static const int _riffHeaderLength = 12;
  static const int _chunkHeaderLength = 8;
  static const int _fmtChunkMinimumLength = 16;
  static const int _fmtExtensibleMinimumLength = 26;
  static const int _fmtSubFormatOffset = 24;
  static const int _pcmFileHeaderLength = 44;

  /// Eight, named because a header reader divides by it.
  static const int bitsPerByte = 8;
  static const int _bitsPerByte = bitsPerByte;

  static const double _int16Scale = 32768;
  static const double _int24Scale = 8388608;
  static const double _int32Scale = 2147483648;
  static const int _int24SignBit = 0x800000;
  static const int _int24Range = 0x1000000;
  static const int _uint8Midpoint = 128;
  static const int _int16Maximum = 32767;

  /// Reads only the header of a WAV file.
  ///
  /// [bytes] may be the whole file or just its first few kilobytes: everything
  /// this returns lives before the first sample. Pass [fileLength] when [bytes]
  /// is a prefix, so a data chunk whose declared size is missing or wrong can
  /// still be reconciled against the real file.
  ///
  /// A recorder killed mid-take leaves the data chunk's size at zero, because
  /// the writer patches it on stop. That file is still readable and its length
  /// is the only thing that says how much audio is in it.
  static WavHeader readHeader(Uint8List bytes, {int? fileLength}) {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < _riffHeaderLength || _fourCc(bytes, 0) != 'RIFF' || _fourCc(bytes, 8) != 'WAVE') {
      throw const FormatException('not a RIFF/WAVE file');
    }
    var format = 0;
    var channelCount = 0;
    var sampleRate = 0;
    var bitsPerSample = 0;
    var dataStart = -1;
    var dataLength = 0;
    var offset = _riffHeaderLength;
    while (offset + _chunkHeaderLength <= bytes.length) {
      final chunkId = _fourCc(bytes, offset);
      final chunkSize = data.getUint32(offset + 4, Endian.little);
      final body = offset + _chunkHeaderLength;
      if (chunkId == 'fmt ') {
        if (chunkSize < _fmtChunkMinimumLength || body + _fmtChunkMinimumLength > bytes.length) {
          throw const FormatException('fmt chunk is too short');
        }
        format = data.getUint16(body, Endian.little);
        channelCount = data.getUint16(body + 2, Endian.little);
        sampleRate = data.getUint32(body + 4, Endian.little);
        bitsPerSample = data.getUint16(body + 14, Endian.little);
        if (format == _formatExtensible && chunkSize >= _fmtExtensibleMinimumLength) {
          // The real format sits in the first two bytes of the sub-format GUID.
          format = data.getUint16(body + _fmtSubFormatOffset, Endian.little);
        }
      } else if (chunkId == 'data') {
        dataStart = body;
        dataLength = chunkSize;
        break;
      }
      offset = body + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }
    if (dataStart < 0) throw const FormatException('no data chunk');
    if (channelCount <= 0 || sampleRate <= 0) {
      throw const FormatException('no fmt chunk before data');
    }
    if (bitsPerSample ~/ _bitsPerByte == 0) throw const FormatException('bad bits per sample');
    final available = (fileLength ?? bytes.length) - dataStart;
    return WavHeader(
      format: format,
      channelCount: channelCount,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      dataStart: dataStart,
      dataLength: dataLength <= 0 || dataLength > available ? available : dataLength,
    );
  }

  /// The loudest sample in [bytes], `[0, 1]`, without materialising the audio.
  ///
  /// A recorder needs this to answer one question honestly: did the take clip.
  /// Sampling a meter cannot answer it, because a meter polled twenty times a
  /// second steps over the single sample that reached full scale, and on iOS
  /// the meter reports average power rather than peak in the first place.
  /// Reading every sample cannot miss it.
  ///
  /// Walks the data chunk in place rather than building a [Float64List], so a
  /// four minute take costs the file's own bytes and nothing else.
  static double scanPeak(Uint8List bytes, {WavHeader? header}) {
    final parsed = header ?? readHeader(bytes);
    final data = ByteData.sublistView(bytes);
    final bytesPerSample = parsed.bytesPerSample;
    final end = math.min(bytes.length, parsed.dataStart + parsed.dataLength);
    var loudest = 0.0;
    for (var position = parsed.dataStart; position + bytesPerSample <= end; position += bytesPerSample) {
      final magnitude = _readSample(data, position, parsed.format, parsed.bitsPerSample).abs();
      if (magnitude > loudest) {
        loudest = magnitude;
        // Full scale, and nothing above it: a converter at its ceiling cannot
        // report louder, so there is no reason to keep reading.
        if (loudest >= 1) return 1;
      }
    }
    return loudest;
  }

  /// Decodes a WAV file held in [bytes].
  static WavData decode(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final header = readHeader(bytes);
    final format = header.format;
    final channelCount = header.channelCount;
    final bitsPerSample = header.bitsPerSample;
    final dataStart = header.dataStart;
    final bytesPerSample = header.bytesPerSample;
    final frameCount = header.frameCount;
    final channels = List<Float64List>.generate(channelCount, (_) => Float64List(frameCount));
    var position = dataStart;
    for (var frame = 0; frame < frameCount; frame++) {
      for (var channel = 0; channel < channelCount; channel++) {
        channels[channel][frame] = _readSample(data, position, format, bitsPerSample);
        position += bytesPerSample;
      }
    }
    return WavData(sampleRate: header.sampleRate, channels: channels);
  }

  static double _readSample(ByteData data, int position, int format, int bitsPerSample) {
    if (format == _formatFloat && bitsPerSample == 32) {
      return data.getFloat32(position, Endian.little);
    }
    if (format == _formatFloat && bitsPerSample == 64) {
      return data.getFloat64(position, Endian.little);
    }
    switch (bitsPerSample) {
      case 16:
        return data.getInt16(position, Endian.little) / _int16Scale;
      case 24:
        final byte0 = data.getUint8(position);
        final byte1 = data.getUint8(position + 1);
        final byte2 = data.getUint8(position + 2);
        var value = byte0 | (byte1 << 8) | (byte2 << 16);
        if ((value & _int24SignBit) != 0) value -= _int24Range;
        return value / _int24Scale;
      case 32:
        return data.getInt32(position, Endian.little) / _int32Scale;
      case 8:
        return (data.getUint8(position) - _uint8Midpoint) / _uint8Midpoint;
      default:
        throw FormatException('unsupported sample size: $bitsPerSample bits');
    }
  }

  /// Encodes mono samples in [-1, 1] as 16-bit PCM.
  static Uint8List encode16(Float64List mono, int sampleRate) {
    const bytesPerSample = 2;
    const channelCount = 1;
    const bitsPerSample = 16;
    final dataLength = mono.length * bytesPerSample;
    final bytes = Uint8List(_pcmFileHeaderLength + dataLength);
    final data = ByteData.sublistView(bytes);
    _writeFourCc(bytes, 0, 'RIFF');
    data.setUint32(4, _pcmFileHeaderLength - _chunkHeaderLength + dataLength, Endian.little);
    _writeFourCc(bytes, 8, 'WAVE');
    _writeFourCc(bytes, 12, 'fmt ');
    data.setUint32(16, _fmtChunkMinimumLength, Endian.little);
    data.setUint16(20, _formatPcm, Endian.little);
    data.setUint16(22, channelCount, Endian.little);
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(28, sampleRate * bytesPerSample * channelCount, Endian.little);
    data.setUint16(32, bytesPerSample * channelCount, Endian.little);
    data.setUint16(34, bitsPerSample, Endian.little);
    _writeFourCc(bytes, 36, 'data');
    data.setUint32(40, dataLength, Endian.little);
    var position = _pcmFileHeaderLength;
    for (var frame = 0; frame < mono.length; frame++) {
      final clipped = mono[frame].clamp(-1.0, 1.0);
      data.setInt16(position, (clipped * _int16Maximum).round(), Endian.little);
      position += bytesPerSample;
    }
    return bytes;
  }

  static String _fourCc(Uint8List bytes, int offset) => String.fromCharCodes(bytes.sublist(offset, offset + 4));

  static void _writeFourCc(Uint8List bytes, int offset, String id) {
    for (var index = 0; index < 4; index++) {
      bytes[offset + index] = id.codeUnitAt(index);
    }
  }
}
