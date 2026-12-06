import 'dart:math' as math;
import 'dart:typed_data';

import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

/// A deterministic "song": decaying noise bursts on a beat grid plus a bass
/// tone, so the envelope has structure the way real music does.
Float64List synthMusic({required int sampleRate, required double seconds, int seed = 1}) {
  final random = math.Random(seed);
  final n = (seconds * sampleRate).round();
  final out = Float64List(n);
  const bpm = 96.0;
  final beat = (60.0 / bpm * sampleRate).round();
  for (var start = 0; start < n; start += beat) {
    final strength = 0.4 + 0.6 * random.nextDouble();
    final burstLength = math.min(n - start, (0.12 * sampleRate).round());
    for (var i = 0; i < burstLength; i++) {
      final decay = math.exp(-i / (0.03 * sampleRate));
      out[start + i] += strength * decay * (random.nextDouble() * 2 - 1);
    }
    final toneLength = math.min(n - start, beat);
    final freq = 55.0 * (1 + (start ~/ beat) % 4 * 0.25);
    for (var i = 0; i < toneLength; i++) {
      final decay = math.exp(-i / (0.25 * sampleRate));
      out[start + i] += 0.3 * decay * math.sin(2 * math.pi * freq * i / sampleRate);
    }
  }
  return out;
}

/// The camera audio of a take: the song shifted by [offsetMs], scaled by
/// [gain], with [noise] of room noise, plus a second of post-roll.
Float64List makeTake(
  Float64List song, {
  required int sampleRate,
  required int offsetMs,
  double gain = 0.8,
  double noise = 0.02,
  int seed = 2,
}) {
  final random = math.Random(seed);
  final offset = (offsetMs * sampleRate / 1000).round();
  final post = sampleRate;
  final Float64List body;
  if (offset >= 0) {
    body = Float64List(offset + song.length + post);
    body.setRange(offset, offset + song.length, song);
  } else {
    final kept = song.length + offset;
    body = Float64List(kept + post);
    body.setRange(0, kept, song, -offset);
  }
  for (var i = 0; i < body.length; i++) {
    body[i] = body[i] * gain + noise * (random.nextDouble() * 2 - 1);
  }
  return body;
}

void main() {
  const rate = 8000;
  final song = synthMusic(sampleRate: rate, seconds: 30);
  const aligner = Aligner();

  test('recovers a pre-roll offset to within a millisecond', () {
    final take = makeTake(song, sampleRate: rate, offsetMs: 2500);
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.coarseOffsetMs, closeTo(2500, 1.5));
    expect(result.offsetMs, closeTo(2500, 1.0));
    expect(result.confidence, greaterThan(0.8));
    expect(result.isReliable, isTrue);
    expect(result.offsetMsRounded, 2500);
  });

  test('recovers a negative offset when the take started late', () {
    final take = makeTake(song, sampleRate: rate, offsetMs: -1200);
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.coarseOffsetMs, closeTo(-1200, 1.5));
    expect(result.offsetMs, closeTo(-1200, 1.0));
    expect(result.confidence, greaterThan(0.8));
  });

  test('survives low gain and loud room noise', () {
    // Roughly 0 dB SNR: the offset stays exact while the confidence drops to
    // about 0.4, which is why the reliability threshold sits at 0.3 and not
    // at "looks like a real recording" levels of 0.9 plus.
    final take = makeTake(song, sampleRate: rate, offsetMs: 917, gain: 0.3, noise: 0.15, seed: 9);
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.offsetMs, closeTo(917, 2.0));
    expect(result.confidence, greaterThan(0.2));
  });

  test('works at 44.1 kHz where the envelope block does not divide evenly', () {
    const rate44 = 44100;
    final song44 = synthMusic(sampleRate: rate44, seconds: 12, seed: 5);
    final take = makeTake(song44, sampleRate: rate44, offsetMs: 1840);
    final result = aligner.align(master: song44, clip: take, sampleRate: rate44);
    expect(result.offsetMs, closeTo(1840, 1.5));
    expect(result.confidence, greaterThan(0.8));
  });

  test('gives low confidence for unrelated audio', () {
    // Noise with a slowly wandering loudness: no beat grid, nothing to match.
    final random = math.Random(3);
    final other = Float64List(song.length);
    var walk = 0.0;
    for (var i = 0; i < other.length; i++) {
      walk += (random.nextDouble() * 2 - 1) * 0.004;
      final loudness = 0.5 + 0.5 * math.sin(walk);
      other[i] = (random.nextDouble() * 2 - 1) * 0.5 * loudness;
    }
    final result = aligner.align(master: song, clip: other, sampleRate: rate);
    expect(result.confidence, lessThan(0.3));
    expect(result.isReliable, isFalse);
  });

  test('coarse-only mode skips refinement', () {
    const coarse = Aligner(config: AlignerConfig(refine: false));
    final take = makeTake(song, sampleRate: rate, offsetMs: 2500);
    final result = coarse.align(master: song, clip: take, sampleRate: rate);
    expect(result.offsetMs, result.coarseOffsetMs);
    expect(result.offsetMs, closeTo(2500, 1.5));
  });

  test('the curve is normalised around the peak and has a bounded length', () {
    final take = makeTake(song, sampleRate: rate, offsetMs: 2500);
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.curve, isNotEmpty);
    expect(result.curve.length, lessThanOrEqualTo(600));
    final maxValue = result.curve.map((point) => point.value).reduce(math.max);
    expect(maxValue, closeTo(1.0, 0.05));
    expect(result.curve.first.lagMs, lessThan(2500));
    expect(result.curve.last.lagMs, greaterThan(2500));
    expect(result.toJson()['confidence'], result.confidence);
  });

  test('survives phase / polarity inversion (inverted microphone waveform)', () {
    // Stage microphones or XLR lines with reversed polarity have inverted wave sign (-gain).
    // Envelope detection tracks energy/RMS, so alignment should still recover the true offset.
    final take = makeTake(song, sampleRate: rate, offsetMs: 1450, gain: -0.85, noise: 0.03, seed: 17);
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.offsetMs, closeTo(1450, 1.0));
    expect(result.confidence, greaterThan(0.8));
    expect(result.isReliable, isTrue);
  });

  test('recovers sub-millisecond offset at broadcast standard 48 kHz', () {
    const broadcastRate = 48000;
    final song48 = synthMusic(sampleRate: broadcastRate, seconds: 15, seed: 8);
    final take = makeTake(song48, sampleRate: broadcastRate, offsetMs: 3125, gain: 0.75, seed: 19);
    final result = aligner.align(master: song48, clip: take, sampleRate: broadcastRate);
    expect(result.offsetMs, closeTo(3125, 1.0));
    expect(result.confidence, greaterThan(0.8));
    expect(result.isReliable, isTrue);
  });

  test('survives heavy DC bias voltage without offset drift', () {
    // Faulty audio interfaces or ground loops can inject constant DC bias (+0.25).
    final take = makeTake(song, sampleRate: rate, offsetMs: 1800, seed: 23);
    for (var index = 0; index < take.length; index++) {
      take[index] += 0.25;
    }
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.offsetMs, closeTo(1800, 1.0));
    expect(result.confidence, greaterThan(0.15));
  });

  test('survives long silence pre-roll (10 seconds before music starts)', () {
    final take = makeTake(song, sampleRate: rate, offsetMs: 10000, noise: 0.01, seed: 31);
    final result = aligner.align(master: song, clip: take, sampleRate: rate);
    expect(result.offsetMs, closeTo(10000, 1.0));
    expect(result.confidence, greaterThan(0.8));
    expect(result.isReliable, isTrue);
  });

  test('refuses signals that are too short', () {
    expect(
      () => aligner.align(master: Float64List(10), clip: Float64List(10), sampleRate: rate),
      throwsArgumentError,
    );
  });
}
