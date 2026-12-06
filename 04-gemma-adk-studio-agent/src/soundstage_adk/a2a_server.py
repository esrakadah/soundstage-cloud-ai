"""A2A Agent Card and JSON-RPC 2.0 server exposing SoundStage DSP & routing skills."""

from __future__ import annotations

import os
import uuid
from typing import Any

from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse
from starlette.routing import Route

from soundstage_adk.dsp_classifier import classify_vocal_take
from soundstage_adk.router import ModelRouter


def build_agent_card(base_url: str) -> dict[str, Any]:
    """Returns the A2A discovery card served at `/.well-known/agent.json`."""
    normalized = base_url.rstrip("/")
    return {
        "name": "SoundStage Studio Assistant",
        "description": (
            "Multi-agent audio studio assistant combining Non-GenAI DSP onset classification "
            "with Gemma on Cloud Run and Vertex AI Gemini routing."
        ),
        "url": f"{normalized}/a2a",
        "version": "0.1.0",
        "capabilities": {
            "streaming": False,
            "pushNotifications": False,
            "stateTransitionHistory": True,
        },
        "defaultInputModes": ["text/plain", "audio/wav"],
        "defaultOutputModes": ["application/json", "text/plain"],
        "skills": [
            {
                "id": "dsp_onset_classification",
                "name": "Vocal Take DSP & Onset Classifier",
                "description": "Deterministic Non-GenAI RMS, room-bleed, clipping, and 20 ms onset classification.",
                "tags": ["dsp", "audio", "non-genai"],
            },
            {
                "id": "model_routing",
                "name": "Gemma Cloud Run vs. Gemini Router",
                "description": "Routes privacy-sensitive or short studio prompts to Gemma on Cloud Run.",
                "tags": ["gemma", "cloud-run", "vertex-ai", "routing"],
            },
            {
                "id": "gemma_studio_assist",
                "name": "Gemma Studio Assist",
                "description": "Handles low-latency lyric note cleanup and take tagging.",
                "tags": ["gemma", "adk", "a2a"],
            },
        ],
    }


def _extract_prompt_and_audio(params: dict[str, Any]) -> tuple[str, str | None, str, bool, int]:
    message = params.get("message") or {}
    parts = message.get("parts") or []
    prompt_segments: list[str] = []
    wav_base64: str | None = None
    take_id = str(params.get("takeId") or "take-01")
    privacy_sensitive = bool(params.get("privacySensitive", False))
    context_tokens = int(params.get("multiSessionContextTokens", 0))

    for part in parts:
        if not isinstance(part, dict):
            continue
        if part.get("type") == "text" and isinstance(part.get("text"), str):
            prompt_segments.append(part["text"])
        elif part.get("type") == "data" and isinstance(part.get("data"), dict):
            data = part["data"]
            if isinstance(data.get("wav_base64"), str):
                wav_base64 = data["wav_base64"]
            if isinstance(data.get("take_id"), str):
                take_id = data["take_id"]
            if isinstance(data.get("privacy_sensitive"), bool):
                privacy_sensitive = data["privacy_sensitive"]
            if isinstance(data.get("multi_session_context_tokens"), int):
                context_tokens = data["multi_session_context_tokens"]

    prompt = " ".join(prompt_segments).strip() or "Analyze studio take"
    return prompt, wav_base64, take_id, privacy_sensitive, context_tokens


def create_a2a_app(base_url: str | None = None) -> Starlette:
    """Creates the Starlette ASGI app serving `/health`, Agent Card, and JSON-RPC `/a2a`."""
    resolved_base_url = base_url or os.getenv("A2A_BASE_URL", "http://localhost:8080")
    task_store: dict[str, dict[str, Any]] = {}
    router = ModelRouter()

    async def health(_: Request) -> JSONResponse:
        return JSONResponse({"status": "ok", "service": "soundstage-gemma-adk-a2a"})

    async def agent_card(_: Request) -> JSONResponse:
        return JSONResponse(build_agent_card(resolved_base_url))

    async def handle_a2a(request: Request) -> JSONResponse:
        try:
            body = await request.json()
        except Exception:
            return JSONResponse(
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}},
                status_code=400,
            )

        rpc_id = body.get("id")
        method = body.get("method")
        params = body.get("params") or {}

        if method == "tasks/send":
            task_id = str(params.get("id") or uuid.uuid4())
            prompt, wav_base64, take_id, privacy_sensitive, context_tokens = _extract_prompt_and_audio(params)

            dsp_result: dict[str, Any] | None = None
            if wav_base64 is not None:
                dsp_result = classify_vocal_take(wav_base64, take_id=take_id)

            decision = router.route(
                prompt,
                contains_audio_bytes=wav_base64 is not None,
                privacy_sensitive=privacy_sensitive,
                multi_session_context_tokens=context_tokens,
            )

            artifact_payload: dict[str, Any] = {"routing": decision.model_dump()}
            if dsp_result is not None:
                artifact_payload["dsp"] = dsp_result

            task = {
                "id": task_id,
                "status": {"state": "completed"},
                "artifacts": [
                    {
                        "name": "soundstage_studio_analysis",
                        "parts": [{"type": "data", "data": artifact_payload}],
                    }
                ],
            }
            task_store[task_id] = task
            return JSONResponse({"jsonrpc": "2.0", "id": rpc_id, "result": task})

        if method == "tasks/get":
            task_id = str(params.get("id") or "")
            task = task_store.get(task_id)
            if task is None:
                return JSONResponse(
                    {"jsonrpc": "2.0", "id": rpc_id, "error": {"code": -32602, "message": f"Unknown task: {task_id}"}},
                    status_code=404,
                )
            return JSONResponse({"jsonrpc": "2.0", "id": rpc_id, "result": task})

        return JSONResponse(
            {"jsonrpc": "2.0", "id": rpc_id, "error": {"code": -32601, "message": f"Method not found: {method}"}},
            status_code=400,
        )

    routes = [
        Route("/health", health, methods=["GET"]),
        Route("/.well-known/agent.json", agent_card, methods=["GET"]),
        Route("/a2a", handle_a2a, methods=["POST"]),
    ]
    return Starlette(routes=routes)


app = create_a2a_app()
