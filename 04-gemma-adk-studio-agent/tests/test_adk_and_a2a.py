import base64

from starlette.testclient import TestClient

from soundstage_adk.a2a_server import build_agent_card, create_a2a_app
from soundstage_adk.agent import build_studio_agents
from soundstage_adk.dsp_classifier import generate_synthetic_vocal_wav


def test_adk_agent_hierarchy_registers_coordinator_and_sub_agents() -> None:
    coordinator, dsp_analyst, router_agent = build_studio_agents(model="gemini-2.5-flash")

    assert coordinator.name == "soundstage_studio_coordinator"
    assert [agent.name for agent in coordinator.sub_agents] == [
        "soundstage_dsp_analyst",
        "soundstage_model_router",
    ]
    assert len(dsp_analyst.tools) == 1
    assert len(router_agent.tools) == 1


def test_a2a_agent_card_and_jsonrpc_tasks_send_and_get() -> None:
    card = build_agent_card("https://studio-agent.example.run.app")
    assert card["url"] == "https://studio-agent.example.run.app/a2a"
    assert len(card["skills"]) == 3

    app = create_a2a_app(base_url="https://studio-agent.example.run.app")
    client = TestClient(app)

    health = client.get("/health")
    assert health.status_code == 200
    assert health.json()["status"] == "ok"

    card_res = client.get("/.well-known/agent.json")
    assert card_res.status_code == 200
    assert card_res.json()["name"] == "SoundStage Studio Assistant"

    wav_b64 = base64.b64encode(generate_synthetic_vocal_wav("vocal_clean")).decode("ascii")
    send_res = client.post(
        "/a2a",
        json={
            "jsonrpc": "2.0",
            "id": "req-1",
            "method": "tasks/send",
            "params": {
                "id": "task-100",
                "message": {
                    "role": "user",
                    "parts": [
                        {"type": "text", "text": "Inspect vocal take quality"},
                        {"type": "data", "data": {"wav_base64": wav_b64, "take_id": "take-a2a"}},
                    ],
                },
            },
        },
    )
    assert send_res.status_code == 200
    task = send_res.json()["result"]
    assert task["id"] == "task-100"
    assert task["status"]["state"] == "completed"
    data_part = task["artifacts"][0]["parts"][0]["data"]
    assert data_part["dsp"]["classification"] == "vocal_clean"
    assert data_part["routing"]["target"] == "gemini_vertex_ai"

    get_res = client.post(
        "/a2a",
        json={"jsonrpc": "2.0", "id": "req-2", "method": "tasks/get", "params": {"id": "task-100"}},
    )
    assert get_res.status_code == 200
    assert get_res.json()["result"]["id"] == "task-100"

    bad_res = client.post("/a2a", json={"jsonrpc": "2.0", "id": "req-3", "method": "tasks/unknown", "params": {}})
    assert bad_res.status_code == 400
    assert bad_res.json()["error"]["code"] == -32601
