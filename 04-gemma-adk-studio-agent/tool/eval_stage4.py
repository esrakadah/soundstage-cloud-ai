"""Deterministic evaluation suite for Stage 4 DSP classification and Gemma/Gemini routing."""

from __future__ import annotations

import base64
import sys

from soundstage_adk.dsp_classifier import TakeLabel, classify_vocal_take, generate_synthetic_vocal_wav
from soundstage_adk.router import ModelRouter, ModelTarget

DSP_CASES: tuple[TakeLabel, ...] = (
    "vocal_clean",
    "vocal_room_bleed",
    "silent_or_ambient",
    "clipped_take",
)

ROUTING_CASES: tuple[tuple[str, bool, bool, int, ModelTarget], ...] = (
    ("Transcribe audio stem for take 2", True, False, 0, "gemini_vertex_ai"),
    ("Compare raw audio wav stems", False, False, 0, "gemini_vertex_ai"),
    ("Run cross-session comparison across all sessions", False, False, 12000, "gemini_vertex_ai"),
    ("Audit RAG citation audit across takes", False, False, 4000, "gemini_vertex_ai"),
    ("Clean up unreleased NDA lyric verse notes", False, True, 500, "gemma_cloud_run"),
    ("Tag take-03 chorus mood quietly offline", False, True, 200, "gemma_cloud_run"),
    ("Summarize vocal cues from last take", False, False, 350, "gemma_cloud_run"),
    ("Format 3 bullet rehearsal checklist", False, False, 150, "gemma_cloud_run"),
)


def run_eval() -> tuple[int, int, list[str]]:
    failures: list[str] = []
    dsp_passed = 0
    for expected in DSP_CASES:
        wav_bytes = generate_synthetic_vocal_wav(expected)
        encoded = base64.b64encode(wav_bytes).decode("ascii")
        result = classify_vocal_take(encoded, take_id=f"eval-{expected}")
        actual = result["classification"]
        if actual == expected:
            dsp_passed += 1
        else:
            failures.append(f"DSP mismatch for {expected}: got {actual}")

    router = ModelRouter()
    routing_passed = 0
    for index, (prompt, has_audio, privacy, ctx_tokens, expected_target) in enumerate(ROUTING_CASES, start=1):
        decision = router.route(
            prompt,
            contains_audio_bytes=has_audio,
            privacy_sensitive=privacy,
            multi_session_context_tokens=ctx_tokens,
        )
        if decision.target == expected_target:
            routing_passed += 1
        else:
            failures.append(f"Routing case {index} expected {expected_target}, got {decision.target}")

    return dsp_passed, routing_passed, failures


def main() -> int:
    strict = "--strict" in sys.argv
    dsp_passed, routing_passed, failures = run_eval()
    dsp_total = len(DSP_CASES)
    routing_total = len(ROUTING_CASES)

    print("| Eval Suite | Passed | Total | Accuracy |")
    print("|---|---:|---:|---:|")
    print(f"| Non-GenAI DSP Classifier | `{dsp_passed}` | `{dsp_total}` | `{(dsp_passed / dsp_total) * 100:.1f}%` |")
    print(
        f"| Gemma vs. Gemini Model Router | `{routing_passed}` | `{routing_total}` | "
        f"`{(routing_passed / routing_total) * 100:.1f}%` |"
    )

    if failures:
        for failure in failures:
            print(f"FAIL: {failure}", file=sys.stderr)
        if strict:
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
