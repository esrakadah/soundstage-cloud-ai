"""Model Router and Cloud Run Gemma client for Stage 4."""

from __future__ import annotations

import os
import time
from typing import Any, Literal

import httpx
from pydantic import BaseModel

ModelTarget = Literal["gemma_cloud_run", "gemini_vertex_ai"]


class RouteDecision(BaseModel):
    """Deterministic routing outcome between self-hosted Gemma and Vertex AI Gemini."""

    target: ModelTarget
    model_id: str
    region: str
    reason: str
    privacy_local: bool
    estimated_cost_per_1k_usd: float


class GemmaInferenceReply(BaseModel):
    """Response payload and latency telemetry from Gemma on Cloud Run."""

    model: str
    text: str
    latency_ms: float
    eval_tokens: int


class ModelRouter:
    """Routes studio tasks between Gemma on Cloud Run and Gemini on Vertex AI."""

    LONG_CONTEXT_TOKEN_THRESHOLD = 8000
    MULTIMODAL_AUDIO_KEYWORDS = ("transcribe audio", "vocal stem", "wav", "mp4", "raw audio", "multimodal")
    COMPLEX_REASONING_KEYWORDS = ("across all sessions", "cross-session", "rag citation audit", "multi-track")

    def __init__(
        self,
        *,
        gemma_model: str = "gemma3:4b",
        gemma_region: str = "europe-west4",
        gemini_model: str = "gemini-3.5-flash",
        gemini_region: str = "europe-west3",
    ) -> None:
        self.gemma_model = gemma_model
        self.gemma_region = gemma_region
        self.gemini_model = gemini_model
        self.gemini_region = gemini_region

    def route(
        self,
        prompt: str,
        *,
        contains_audio_bytes: bool = False,
        privacy_sensitive: bool = False,
        multi_session_context_tokens: int = 0,
    ) -> RouteDecision:
        lowered = prompt.lower()

        if contains_audio_bytes or any(keyword in lowered for keyword in self.MULTIMODAL_AUDIO_KEYWORDS):
            return RouteDecision(
                target="gemini_vertex_ai",
                model_id=self.gemini_model,
                region=self.gemini_region,
                reason="Multimodal audio bytes require Vertex AI Gemini native audio understanding.",
                privacy_local=False,
                estimated_cost_per_1k_usd=0.65,
            )

        if (
            multi_session_context_tokens > self.LONG_CONTEXT_TOKEN_THRESHOLD
            or any(keyword in lowered for keyword in self.COMPLEX_REASONING_KEYWORDS)
        ):
            return RouteDecision(
                target="gemini_vertex_ai",
                model_id=self.gemini_model,
                region=self.gemini_region,
                reason="Long cross-session context exceeds local Gemma slot budget; escalate to Vertex AI Gemini.",
                privacy_local=False,
                estimated_cost_per_1k_usd=0.65,
            )

        if privacy_sensitive:
            return RouteDecision(
                target="gemma_cloud_run",
                model_id=self.gemma_model,
                region=self.gemma_region,
                reason="Privacy-sensitive NDA lyrics or session metadata stay on self-hosted Gemma on Cloud Run.",
                privacy_local=True,
                estimated_cost_per_1k_usd=0.22,
            )

        return RouteDecision(
            target="gemma_cloud_run",
            model_id=self.gemma_model,
            region=self.gemma_region,
            reason="Short studio assist / take-note summarization fits self-hosted Gemma on Cloud Run.",
            privacy_local=True,
            estimated_cost_per_1k_usd=0.22,
        )


class GemmaCloudRunClient:
    """Async HTTP client calling self-hosted Ollama / Gemma 3 on Cloud Run."""

    def __init__(
        self,
        base_url: str,
        *,
        model: str = "gemma3:4b",
        bearer_token: str | None = None,
        timeout_seconds: float = 30.0,
        transport: httpx.AsyncBaseTransport | None = None,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.bearer_token = bearer_token
        self.timeout_seconds = timeout_seconds
        self._transport = transport

    async def generate(self, prompt: str, *, system: str = "") -> GemmaInferenceReply:
        headers: dict[str, str] = {"Content-Type": "application/json"}
        if self.bearer_token:
            headers["Authorization"] = f"Bearer {self.bearer_token}"

        messages: list[dict[str, str]] = []
        if system:
            messages.append({"role": "system", "content": system})
        messages.append({"role": "user", "content": prompt})

        payload = {
            "model": self.model,
            "messages": messages,
            "stream": False,
        }

        started = time.perf_counter()
        async with httpx.AsyncClient(timeout=self.timeout_seconds, transport=self._transport) as client:
            response = await client.post(f"{self.base_url}/api/chat", json=payload, headers=headers)
            response.raise_for_status()
            data = response.json()
        elapsed_ms = (time.perf_counter() - started) * 1000.0

        message = data.get("message") or {}
        text = str(message.get("content", "")).strip()
        eval_count = int(data.get("eval_count", 0))
        return GemmaInferenceReply(
            model=str(data.get("model", self.model)),
            text=text,
            latency_ms=round(elapsed_ms, 2),
            eval_tokens=eval_count,
        )


def route_studio_task(
    prompt: str,
    contains_audio_bytes: bool = False,
    privacy_sensitive: bool = False,
    multi_session_context_tokens: int = 0,
) -> dict[str, Any]:
    """ADK tool: chooses between self-hosted Gemma on Cloud Run and Vertex AI Gemini."""
    router = ModelRouter(
        gemma_model=os.getenv("GEMMA_MODEL", "gemma3:4b"),
        gemma_region=os.getenv("GEMMA_REGION", "europe-west4"),
        gemini_model=os.getenv("GEMINI_MODEL", "gemini-3.5-flash"),
        gemini_region=os.getenv("GCP_REGION", "europe-west3"),
    )
    return router.route(
        prompt,
        contains_audio_bytes=contains_audio_bytes,
        privacy_sensitive=privacy_sensitive,
        multi_session_context_tokens=multi_session_context_tokens,
    ).model_dump()
