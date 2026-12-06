"""Non-GenAI audio DSP and vocal onset classification tool for Google ADK.

Mirrors the exact Stage 1 Dart OnsetDetector thresholds (`rise_threshold=0.25`,
`lookback_ms=60`, `minimum_gap_ms=250`, `silence_floor=0.08`) using Python
stdlib only, keeping DSP inference strictly deterministic and free of LLM tokens.
"""

from __future__ import annotations

import base64
import io
import math
import struct
import wave
from dataclasses import asdict, dataclass
from typing import Any, Literal

TakeLabel = Literal["silent_or_ambient", "clipped_take", "vocal_room_bleed", "vocal_clean"]

DEFAULT_BUCKET_MS = 20
RISE_THRESHOLD = 0.25
LOOKBACK_MS = 60
MINIMUM_GAP_MS = 250
SILENCE_FLOOR = 0.08
CLIPPING_AMPLITUDE = 0.98
CLIPPING_RATIO_THRESHOLD = 0.01
AMBIENT_PEAK_THRESHOLD = 0.08
BLEED_BASELINE_THRESHOLD = 0.12


@dataclass(frozen=True)
class DspClassification:
    """Deterministic Non-GenAI signal telemetry and quality label."""

    take_id: str
    sample_rate: int
    duration_ms: int
    bucket_ms: int
    bucket_count: int
    rms_energy: float
    peak_amplitude: float
    clipping_ratio: float
    zero_crossing_rate: float
    baseline_floor: float
    onsets_ms: list[int]
    onset_count: int
    onset_density_per_sec: float
    classification: TakeLabel
    quality_score: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def decode_wav_mono(wav_bytes: bytes) -> tuple[list[float], int]:
    """Decodes 8-bit or 16-bit PCM WAV bytes into normalized mono samples in [-1.0, 1.0]."""
    with wave.open(io.BytesIO(wav_bytes), "rb") as reader:
        channels = reader.getnchannels()
        sample_width = reader.getsampwidth()
        sample_rate = reader.getframerate()
        frame_count = reader.getnframes()
        raw = reader.readframes(frame_count)

    if sample_width not in (1, 2):
        raise ValueError(f"Unsupported WAV sample width: {sample_width * 8} bits (expected 8 or 16)")
    if channels <= 0 or sample_rate <= 0:
        raise ValueError("Invalid WAV header metadata")

    total_values = frame_count * channels
    if sample_width == 2:
        ints = struct.unpack(f"<{total_values}h", raw[: total_values * 2])
        scale = 32768.0
        normalized = [value / scale for value in ints]
    else:
        normalized = [(byte - 128) / 128.0 for byte in raw[:total_values]]

    if channels == 1:
        return normalized, sample_rate

    mono: list[float] = []
    for frame_index in range(0, len(normalized), channels):
        frame_slice = normalized[frame_index : frame_index + channels]
        mono.append(sum(frame_slice) / channels)
    return mono, sample_rate


def downsample_peaks(samples: list[float], sample_rate: int, bucket_ms: int = DEFAULT_BUCKET_MS) -> list[float]:
    """Reduces mono PCM to normalized peak buckets matching Stage 1 WaveformPeaks."""
    if not samples:
        return []
    samples_per_bucket = max(1, (sample_rate * bucket_ms) // 1000)
    buckets: list[float] = []
    loudest = 0.0
    for start in range(0, len(samples), samples_per_bucket):
        end = min(len(samples), start + samples_per_bucket)
        peak = max(abs(samples[idx]) for idx in range(start, end))
        buckets.append(peak)
        if peak > loudest:
            loudest = peak
    if loudest > 0.0:
        buckets = [value / loudest for value in buckets]
    return buckets


def _raw_bucket_peaks(samples: list[float], sample_rate: int, bucket_ms: int = DEFAULT_BUCKET_MS) -> list[float]:
    if not samples:
        return []
    samples_per_bucket = max(1, (sample_rate * bucket_ms) // 1000)
    return [
        max(abs(samples[idx]) for idx in range(start, min(len(samples), start + samples_per_bucket)))
        for start in range(0, len(samples), samples_per_bucket)
    ]


def detect_onsets(peaks: list[float], bucket_ms: int = DEFAULT_BUCKET_MS) -> list[int]:
    """Finds vocal phrase onset timestamps in ms (exact Stage 1 OnsetDetector logic)."""
    onsets: list[int] = []
    lookback_buckets = max(1, LOOKBACK_MS // bucket_ms)
    last_onset_ms = -MINIMUM_GAP_MS

    for index, value in enumerate(peaks):
        recent = 0.0
        for back in range(max(0, index - lookback_buckets), index):
            if peaks[back] > recent:
                recent = peaks[back]
        ms = index * bucket_ms
        if value >= SILENCE_FLOOR and (value - recent) >= RISE_THRESHOLD and (ms - last_onset_ms) >= MINIMUM_GAP_MS:
            onsets.append(ms)
            last_onset_ms = ms
    return onsets


def classify_pcm_samples(
    samples: list[float],
    sample_rate: int,
    *,
    take_id: str = "take-01",
    bucket_ms: int = DEFAULT_BUCKET_MS,
) -> DspClassification:
    """Computes Non-GenAI acoustic telemetry and classifies a vocal take."""
    if not samples or sample_rate <= 0:
        raise ValueError("Audio signal must be non-empty with positive sample rate")

    sample_count = len(samples)
    duration_ms = int((sample_count * 1000) / sample_rate)
    rms_energy = math.sqrt(sum(sample * sample for sample in samples) / sample_count)
    peak_amplitude = max(abs(sample) for sample in samples)
    clipped_count = sum(1 for sample in samples if abs(sample) >= CLIPPING_AMPLITUDE)
    clipping_ratio = clipped_count / sample_count

    zero_crossings = 0
    for index in range(1, sample_count):
        if (samples[index - 1] < 0 <= samples[index]) or (samples[index - 1] >= 0 > samples[index]):
            zero_crossings += 1
    zero_crossing_rate = zero_crossings / max(1, sample_count - 1)

    normalized_peaks = downsample_peaks(samples, sample_rate, bucket_ms=bucket_ms)
    raw_peaks = _raw_bucket_peaks(samples, sample_rate, bucket_ms=bucket_ms)
    sorted_raw = sorted(raw_peaks)
    p20_index = min(len(sorted_raw) - 1, max(0, int(0.20 * (len(sorted_raw) - 1))))
    baseline_floor = sorted_raw[p20_index]

    onsets_ms = detect_onsets(normalized_peaks, bucket_ms=bucket_ms)
    onset_count = len(onsets_ms)
    duration_seconds = max(0.001, duration_ms / 1000.0)
    onset_density = onset_count / duration_seconds

    classification: TakeLabel
    if clipping_ratio >= CLIPPING_RATIO_THRESHOLD:
        classification = "clipped_take"
        quality_score = max(0.1, round(0.45 - min(0.35, clipping_ratio * 2.0), 3))
    elif peak_amplitude < AMBIENT_PEAK_THRESHOLD or (rms_energy < 0.03 and onset_count == 0):
        classification = "silent_or_ambient"
        quality_score = round(min(0.35, peak_amplitude * 2.0), 3)
    elif baseline_floor >= BLEED_BASELINE_THRESHOLD or onset_count == 0:
        classification = "vocal_room_bleed"
        quality_score = round(max(0.35, min(0.74, 0.72 - baseline_floor * 0.6)), 3)
    else:
        classification = "vocal_clean"
        onset_bonus = min(0.2, onset_count * 0.04)
        clean_floor_bonus = max(0.0, (0.12 - baseline_floor) * 0.8)
        quality_score = round(min(0.99, 0.72 + onset_bonus + clean_floor_bonus), 3)

    return DspClassification(
        take_id=take_id,
        sample_rate=sample_rate,
        duration_ms=duration_ms,
        bucket_ms=bucket_ms,
        bucket_count=len(normalized_peaks),
        rms_energy=round(rms_energy, 4),
        peak_amplitude=round(peak_amplitude, 4),
        clipping_ratio=round(clipping_ratio, 4),
        zero_crossing_rate=round(zero_crossing_rate, 4),
        baseline_floor=round(baseline_floor, 4),
        onsets_ms=onsets_ms,
        onset_count=onset_count,
        onset_density_per_sec=round(onset_density, 3),
        classification=classification,
        quality_score=quality_score,
    )


def classify_vocal_take(wav_base64: str, take_id: str = "take-01") -> dict[str, Any]:
    """ADK tool: decodes base64 mono/stereo WAV and runs Non-GenAI DSP onset classification."""
    wav_bytes = base64.b64decode(wav_base64)
    samples, sample_rate = decode_wav_mono(wav_bytes)
    result = classify_pcm_samples(samples, sample_rate, take_id=take_id)
    return result.to_dict()


def generate_synthetic_vocal_wav(mode: TakeLabel, *, sample_rate: int = 16000, duration_s: float = 3.0) -> bytes:
    """Generates deterministic synthetic 16-bit mono WAV test fixtures."""
    total_samples = int(sample_rate * duration_s)
    pcm_int16: list[int] = []
    phrase_windows = ((0.4, 0.9), (1.2, 1.7), (2.0, 2.5))

    for idx in range(total_samples):
        seconds = idx / sample_rate
        carrier = math.sin(2.0 * math.pi * 220.0 * seconds)
        if mode == "silent_or_ambient":
            sample = 0.015 * math.sin(2.0 * math.pi * 60.0 * seconds)
        elif mode == "clipped_take":
            sample = 1.25 * carrier
        elif mode == "vocal_room_bleed":
            bleed = 0.34 * math.sin(2.0 * math.pi * 110.0 * seconds)
            in_phrase = any(start <= seconds <= end for start, end in phrase_windows)
            sample = bleed + (0.14 * carrier if in_phrase else 0.0)
        else:  # vocal_clean
            in_phrase = any(start <= seconds <= end for start, end in phrase_windows)
            sample = (0.78 * carrier) if in_phrase else (0.015 * math.sin(2.0 * math.pi * 60.0 * seconds))

        clamped = max(-1.0, min(1.0, sample))
        pcm_int16.append(int(round(clamped * 32767.0)))

    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as writer:
        writer.setnchannels(1)
        writer.setsampwidth(2)
        writer.setframerate(sample_rate)
        writer.writeframes(struct.pack(f"<{len(pcm_int16)}h", *pcm_int16))
    return buffer.getvalue()
