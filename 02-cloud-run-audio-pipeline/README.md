# Stage 2: Cloud Run Audio Pipeline (Firebase AI Logic vs. Cloud Run vs. Vertex AI)

Stateless Dart AOT Cloud Run service that moves vocal stem DSP (`WaveformPeaks`, `OnsetDetector`, optional FFT `Aligner`), GCS V4 signed uploads, and Vertex AI Gemini calls off mobile devices.

## Why Move Off Client-Side Firebase AI Logic

1. **Inline 14 MB WAV ceiling:** Client-side `GeminiLyricsTranscriber` caps inline WAV uploads at `14 MB` (`~7` minutes at 16 kHz mono PCM) so base64 JSON fits Vertex/Gemini inline limits. `POST /v1/analyze` enforces the same `14 MB` boundary with HTTP `413` and routes larger stems through `POST /v1/uploads/sign` -> direct GCS `PUT` -> `gcsUri` (`fileData`).
2. **Server-side IAM & zero client keys:** Cloud Run calls `https://<region>-aiplatform.googleapis.com` using the attached runtime service account via the Compute Metadata Server (`Metadata-Flavor: Google`). No Gemini API key ships in the mobile binary.
3. **EU data residency:** Pinning both Cloud Run and Vertex AI to `europe-west3` (Frankfurt) keeps audio bytes and inference traffic inside the EU.

## Compute & AI Platform Positioning

| Layer | Option | When to Pick It in SoundStage |
|---|---|---|
| Client SDK | Firebase AI Logic + App Check | Fast mobile prototyping on short `< 14 MB` slices with device attestation |
| PaaS Serverless | **Cloud Run (this service)** | Stateless HTTP bursts, zero idle billing, AOT Dart startup, signed GCS upload orchestration |
| Managed Kubernetes | GKE Autopilot / Standard | Multi-container pipelines or sustained high-throughput GPU worker pools |
| IaaS | Compute Engine VM | Custom kernel/FFmpeg drivers or persistent stateful audio daemons you patch yourself |
| Managed AI Endpoint | **Vertex AI Gemini (`europe-west3`)** | Enterprise IAM, VPC-SC, EU region pinning, GCS `fileUri` ingestion past `14 MB` |

## Endpoints

- `GET /health`: Cloud Run liveness/readiness check (avoids `/healthz`, which Cloud Run reserves).
- `POST /v1/uploads/sign`: Issues a GCS V4 signed `PUT` URL (`audio/wav`, up to 250 MB, 15-minute expiry; falls back to `dry_run` preview when `GCS_BUCKET` is unset locally).
- `POST /v1/analyze`: Runs `Wav.decode` + `WaveformPeaks` + `OnsetDetector` + optional `Aligner` on inline WAVs (`<= 14 MB`) or forwards `gcsUri` (`fileData`) to Vertex AI behind an `8 s` circuit breaker (`source: model | mock | fallback`).

## Local Verification, AOT Binary & Docker

```bash
# From repo root
fvm flutter pub get
make lint
make aot-build
make docker-build

# Run the scratch container locally (mock AI backend)
docker run --rm -p 8080:8080 --name soundstage-stage2 soundstage-audio-pipeline:local

# Run 30 concurrent benchmark requests against the container
make benchmark-local PORT=8080
```

## Deploy to Cloud Run (`europe-west3`, Private IAM)

```bash
gcloud run deploy soundstage-audio-pipeline \
  --source . \
  --project <YOUR_PROJECT_ID> \
  --region europe-west3 \
  --no-allow-unauthenticated \
  --set-env-vars GCP_PROJECT_ID=<YOUR_PROJECT_ID>,GCP_REGION=europe-west3,GCS_BUCKET=<YOUR_STEMS_BUCKET>,AI_BACKEND=vertex_ai,GEMINI_MODEL=gemini-3.5-flash,SIGNER_SERVICE_ACCOUNT_EMAIL=<YOUR_SA_EMAIL>
```

Setting `GCS_BUCKET` plus `SIGNER_SERVICE_ACCOUNT_EMAIL` wires `IamCredentialsBlobSigner` automatically so `POST /v1/uploads/sign` returns `v4_iam_signed` GCS upload URLs via `iamcredentials.googleapis.com`.

## Measured `europe-west3` KPIs

- `AI_BACKEND=mock` (`192,044`-byte 6s WAV, `c=4`): cold `/health` `228.34 ms`, warm `p50=155.62 ms`, `22.48 req/s`, `$0.0014/1k` compute.
- `AI_BACKEND=vertex_ai` (`gemini-3.5-flash`, `132,892`-byte ~4s WAV): `/health` `268.40 ms`, warm `p50=4,905.34 ms` (`1 ms` DSP vs. `4,692 ms` Gemini I/O), verified `200 OK` `_replayCache` fallback (`4/6` `model`, `2/6` `fallback`).

Test authenticated requests with a Cloud Run identity token:

```bash
fvm dart run 02-cloud-run-audio-pipeline/tool/benchmark.dart \
  --url https://<YOUR_CLOUD_RUN_URL> \
  --bearer-token "$(gcloud auth print-identity-token)" \
  --requests 30 \
  --concurrency 4
```
