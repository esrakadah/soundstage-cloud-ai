"""Stage 4: Gemma on Cloud Run, Google ADK multi-agent hierarchy, A2A server, and Non-GenAI DSP."""

from soundstage_adk.a2a_server import app, build_agent_card, create_a2a_app
from soundstage_adk.agent import build_studio_agents, root_agent
from soundstage_adk.dsp_classifier import (
    DspClassification,
    classify_pcm_samples,
    classify_vocal_take,
    decode_wav_mono,
    detect_onsets,
    downsample_peaks,
    generate_synthetic_vocal_wav,
)
from soundstage_adk.router import GemmaCloudRunClient, ModelRouter, RouteDecision, route_studio_task

__all__ = [
    "DspClassification",
    "GemmaCloudRunClient",
    "ModelRouter",
    "RouteDecision",
    "app",
    "build_agent_card",
    "build_studio_agents",
    "classify_pcm_samples",
    "classify_vocal_take",
    "create_a2a_app",
    "decode_wav_mono",
    "detect_onsets",
    "downsample_peaks",
    "generate_synthetic_vocal_wav",
    "root_agent",
    "route_studio_task",
]
