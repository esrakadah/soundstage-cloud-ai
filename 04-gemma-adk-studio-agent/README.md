# Stage 4: Self-Hosted Gemma on Cloud Run, Google ADK & A2A Studio Assistant

Companion code for Article 4: serving open-weights **Gemma 3 (`gemma3:4b`)** on **Cloud Run** behind a **Google ADK** multi-agent hierarchy, exposing an **A2A** discovery card and JSON-RPC 2.0 endpoint, and pairing LLM routing with a deterministic **Non-GenAI DSP onset classifier**.

## Architecture

1. **Non-GenAI DSP Classifier (`src/soundstage_adk/dsp_classifier.py`):**
   - Pure-Python WAV decoder + 20 ms peak downsampler + exact Stage 1 `OnsetDetector` thresholds (`rise_threshold=0.25`, `lookback_ms=60`, `minimum_gap_ms=250`, `silence_floor=0.08`).
   - Classifies takes deterministically into `vocal_clean`, `vocal_room_bleed`, `silent_or_ambient`, or `clipped_take` with zero LLM calls.
2. **Model Router & Gemma Cloud Run Client (`src/soundstage_adk/router.py`):**
   - Routes privacy-sensitive NDA lyric tasks and short studio note cleanups to self-hosted **Gemma 3 4B on Cloud Run**.
   - Escalates multimodal audio byte transcription and long cross-session reasoning (`> 8,000` tokens) to **Gemini on Vertex AI** (`europe-west3`).
3. **Google ADK Multi-Agent Hierarchy (`src/soundstage_adk/agent.py`):**
   - `root_agent` (`soundstage_studio_coordinator`) coordinates `soundstage_dsp_analyst` (`classify_vocal_take`) and `soundstage_model_router` (`route_studio_task`) using `google.adk.agents.LlmAgent`.
4. **A2A Server (`src/soundstage_adk/a2a_server.py`):**
   - Serves `GET /.well-known/agent.json`, `GET /health`, and `POST /a2a` (`tasks/send`, `tasks/get`).

## Serving Gemma on Cloud Run (`europe-west4` GPU / `europe-west3` CPU)

- `serving/Dockerfile.gemma` pre-pulls `gemma3:4b` into `/models` during image build so Cloud Run revisions never download weights on cold start.
- Run `bash serving/deploy_gemma_cloudrun.sh` (after setting `GCP_PROJECT_ID=<YOUR_PROJECT_ID>`) to deploy private `--no-allow-unauthenticated` L4 GPU (`--gpu 1 --gpu-type nvidia-l4 --no-gpu-zonal-redundancy --no-cpu-throttling`, EU region `europe-west4`) or CPU fallback (`europe-west3`) services.
- Measured live L4 GPU KPIs (`gemma3:4b`): `125.18 s` cold wall (`63.79 s` model load), `536.71 ms` warm `p50` (`83.07 tok/s`), `549.97 ms` `p50` via `benchmark_gemma_vs_gemini.py --gemma-url` vs. `3,099.04 ms` warm `p50` on regional `gemini-3.5-flash` (`europe-west3`).

## Local Setup, Tests & Evals (Python `3.12`)

```bash
cd 04-gemma-adk-studio-agent
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -e ".[dev]"
.venv/bin/ruff check src tests tool
.venv/bin/pytest -v
.venv/bin/python tool/eval_stage4.py --strict
.venv/bin/python tool/benchmark_gemma_vs_gemini.py --dry-run
```
