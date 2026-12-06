import asyncio

import httpx

from soundstage_adk.router import GemmaCloudRunClient, ModelRouter, route_studio_task


def test_model_router_separates_gemma_cloud_run_from_vertex_gemini() -> None:
    router = ModelRouter()

    audio_route = router.route("Transcribe vocal stem", contains_audio_bytes=True)
    assert audio_route.target == "gemini_vertex_ai"
    assert audio_route.privacy_local is False

    long_route = router.route("Synthesize studio timeline", multi_session_context_tokens=16000)
    assert long_route.target == "gemini_vertex_ai"

    nda_route = router.route("Summarize unreleased chorus draft", privacy_sensitive=True)
    assert nda_route.target == "gemma_cloud_run"
    assert nda_route.privacy_local is True
    assert nda_route.estimated_cost_per_1k_usd < audio_route.estimated_cost_per_1k_usd

    tool_dict = route_studio_task("Format 3 rehearsal checklist items", privacy_sensitive=False)
    assert tool_dict["target"] == "gemma_cloud_run"


def test_gemma_cloud_run_client_calls_ollama_chat_with_bearer_token() -> None:
    captured_headers: dict[str, str] = {}

    def handler(request: httpx.Request) -> httpx.Response:
        captured_headers.update(dict(request.headers))
        assert request.url.path == "/api/chat"
        return httpx.Response(
            200,
            json={
                "model": "gemma3:4b",
                "message": {"role": "assistant", "content": "Take 2 chorus aligned cleanly at -115 ms."},
                "eval_count": 14,
            },
        )

    client = GemmaCloudRunClient(
        "https://gemma-service.example.run.app",
        bearer_token="cloud-run-id-token",
        transport=httpx.MockTransport(handler),
    )
    reply = asyncio.run(client.generate("Summarize take 2 alignment"))

    assert captured_headers.get("authorization") == "Bearer cloud-run-id-token"
    assert reply.model == "gemma3:4b"
    assert reply.eval_tokens == 14
    assert "Take 2 chorus" in reply.text
