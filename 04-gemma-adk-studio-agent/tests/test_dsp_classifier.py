import base64

from soundstage_adk.dsp_classifier import (
    classify_vocal_take,
    decode_wav_mono,
    generate_synthetic_vocal_wav,
)


def test_clean_vocal_detects_three_onsets_and_classifies_vocal_clean() -> None:
    wav_bytes = generate_synthetic_vocal_wav("vocal_clean")
    samples, sample_rate = decode_wav_mono(wav_bytes)
    assert sample_rate == 16000
    assert len(samples) == 48000

    encoded = base64.b64encode(wav_bytes).decode("ascii")
    result = classify_vocal_take(encoded, take_id="take-clean")

    assert result["take_id"] == "take-clean"
    assert result["classification"] == "vocal_clean"
    assert result["onsets_ms"] == [400, 1200, 2000]
    assert result["onset_count"] == 3
    assert result["quality_score"] >= 0.8


def test_room_bleed_silent_and_clipped_takes_classify_deterministically() -> None:
    for expected in ("vocal_room_bleed", "silent_or_ambient", "clipped_take"):
        wav_bytes = generate_synthetic_vocal_wav(expected)
        encoded = base64.b64encode(wav_bytes).decode("ascii")
        result = classify_vocal_take(encoded, take_id=f"take-{expected}")
        assert result["classification"] == expected
        assert result["quality_score"] < 0.75
