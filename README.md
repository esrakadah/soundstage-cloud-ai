# SoundStage Cloud AI

Public progressive reference architecture for **SoundStage**: deterministic Dart audio DSP, Flutter Web Audio synthesis, and Google Cloud AI pipelines.

## Core Seam

> AI proposes semantic structure; deterministic code owns every millisecond.

## Progressive Stages

| Stage | Folder | Scope | Status |
|---|---|---|---|
| Stage 1 | `01-dsp-web-audio/` | Pure-Dart radix-2 FFT alignment, `OnsetDetector`, `O(pixels)` `WaveformPainter`, and `dart:js_interop` Web Audio synth + oscilloscope | Ready |
| Stage 2 | `02-cloud-run-audio-pipeline/` | Stateless Dart AOT Cloud Run audio pipeline, GCS V4 signed uploads past the 14 MB inline limit, EU Vertex AI client (`europe-west3`), and benchmark harness | Ready |
| Stage 3 | `03-audio-rag-vector-search/` | Grounded audio and lyric RAG with Gemini Embeddings (`text-embedding-004`), Firestore Vector Search (`COSINE`), 3-step prompt chaining, and strict citation evals | Ready |
| Stage 4 | `04-gemma-adk-studio-agent/` | Self-hosted Gemma on Cloud Run vs. Gemini API with Google ADK multi-agent hierarchy, A2A server, Non-GenAI DSP onset classifier, and unit-cost benchmarks | Ready |

## Quickstart

### Stages 1 to 3 (Dart & Flutter `3.44.9`)

```bash
fvm flutter pub get
make lint
make eval-rag
make web-build
make aot-build
make docker-build
```

### Stage 4 (Python `3.12`, Google ADK, A2A & Gemma)

```bash
cd 04-gemma-adk-studio-agent
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -e ".[dev]"
.venv/bin/ruff check src tests tool
.venv/bin/pytest -v
.venv/bin/python tool/eval_stage4.py --strict
```

## License

Apache License 2.0. See [LICENSE](LICENSE).
