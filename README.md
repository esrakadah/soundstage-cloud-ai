# SoundStage Cloud AI

Public progressive reference architecture for **SoundStage**: deterministic Dart audio DSP, Flutter Web Audio synthesis, and Google Cloud AI pipelines.

## Core Seam

> AI proposes semantic structure; deterministic code owns every millisecond.

## Progressive Stages

| Stage | Folder | Scope | Status |
|---|---|---|---|
| Stage 1 | `01-dsp-web-audio/` | Pure-Dart radix-2 FFT alignment, `OnsetDetector`, `O(pixels)` `WaveformPainter`, and `dart:js_interop` Web Audio synth + oscilloscope | Ready |
| Stage 2 | `02-cloud-run-audio-pipeline/` | Stateless Dart AOT Cloud Run audio pipeline, GCS V4 signed uploads past the 14 MB inline limit, EU Vertex AI client (`europe-west3`), and benchmark harness | Ready |
| Stage 3 | `03-audio-rag-vector-search/` | Grounded audio and lyric RAG with Gemini Embeddings, Vector Search, prompt chaining, and retrieval evals | Planned |
| Stage 4 | `04-gemma-adk-studio-agent/` | Self-hosted Gemma on Cloud Run vs. Gemini API with Google ADK, A2A routing, and DSP tools | Planned |

## Quickstart (Stages 1 & 2)

Requires Flutter `3.44.9` (pinned in `.fvmrc`).

```bash
fvm flutter pub get
make lint
make web-build
make aot-build
make docker-build
```

## License

Apache License 2.0. See [LICENSE](LICENSE).
