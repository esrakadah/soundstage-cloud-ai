"""Google ADK multi-agent hierarchy for SoundStage Studio Assistant."""

from __future__ import annotations

import os

from google.adk.agents import LlmAgent

from soundstage_adk.dsp_classifier import classify_vocal_take
from soundstage_adk.router import route_studio_task


def build_studio_agents(model: str | None = None) -> tuple[LlmAgent, LlmAgent, LlmAgent]:
    """Builds the coordinator and two specialist Google ADK LlmAgents."""
    selected_model = model or os.getenv("ADK_MODEL", "gemini-2.5-flash")

    dsp_analyst_agent = LlmAgent(
        name="soundstage_dsp_analyst",
        model=selected_model,
        description="Runs deterministic Non-GenAI acoustic DSP and onset density classification on vocal WAVs.",
        instruction=(
            "Use classify_vocal_take on base64 WAV audio to compute RMS, clipping ratio, baseline room bleed, "
            "and 20 ms onset timestamps. Never invent timestamps or bypass the DSP tool."
        ),
        tools=[classify_vocal_take],
    )

    routing_agent = LlmAgent(
        name="soundstage_model_router",
        model=selected_model,
        description="Routes studio tasks between self-hosted Gemma on Cloud Run and Vertex AI Gemini.",
        instruction=(
            "Call route_studio_task to decide whether a studio prompt runs locally on self-hosted Gemma on Cloud Run "
            "or escalates to Vertex AI Gemini for multimodal audio or large cross-session context."
        ),
        tools=[route_studio_task],
    )

    coordinator = LlmAgent(
        name="soundstage_studio_coordinator",
        model=selected_model,
        description="Coordinates SoundStage vocal quality analysis and Gemma/Gemini model routing.",
        instruction=(
            "Delegate acoustic inspection to soundstage_dsp_analyst and model placement decisions to "
            "soundstage_model_router. Keep deterministic DSP numbers verbatim in your response."
        ),
        sub_agents=[dsp_analyst_agent, routing_agent],
    )

    return coordinator, dsp_analyst_agent, routing_agent


root_agent, dsp_analyst_agent, routing_agent = build_studio_agents()
