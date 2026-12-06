import sys
from pathlib import Path

TOOL_DIR = str(Path(__file__).resolve().parents[1] / "tool")
if TOOL_DIR not in sys.path:
    sys.path.insert(0, TOOL_DIR)

from benchmark_gemma_vs_gemini import default_profiles  # noqa: E402
from eval_stage4 import run_eval  # noqa: E402


def test_serving_profiles_compute_positive_unit_economics() -> None:
    profiles = default_profiles()
    assert len(profiles) == 3
    for profile in profiles:
        assert profile.total_cost_per_1k_usd() > 0


def test_stage4_strict_eval_passes_all_cases() -> None:
    dsp_passed, routing_passed, failures = run_eval()
    assert failures == []
    assert dsp_passed == 4
    assert routing_passed == 8
