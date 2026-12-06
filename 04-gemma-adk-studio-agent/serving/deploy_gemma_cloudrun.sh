#!/usr/bin/env bash
set -euo pipefail

# Replace <YOUR_PROJECT_ID> before running.
PROJECT_ID="${GCP_PROJECT_ID:-<YOUR_PROJECT_ID>}"
REGION_GPU="${GEMMA_GPU_REGION:-europe-west4}"
REGION_CPU="${GEMMA_CPU_REGION:-europe-west3}"
IMAGE_URI="${REGION_GPU}-docker.pkg.dev/${PROJECT_ID}/soundstage-cloud-ai/gemma3-4b:latest"

echo "1) Build & push self-hosted Gemma image (weights baked in):"
echo "gcloud builds submit --tag ${IMAGE_URI} -f serving/Dockerfile.gemma --project ${PROJECT_ID} ."

echo ""
echo "2) Deploy L4 GPU service (${REGION_GPU}, zero public unauthenticated access):"
cat <<EOF
gcloud run deploy soundstage-gemma-gpu \\
  --image ${IMAGE_URI} \\
  --project ${PROJECT_ID} \\
  --region ${REGION_GPU} \\
  --no-allow-unauthenticated \\
  --cpu 4 --memory 16Gi \\
  --gpu 1 --gpu-type nvidia-l4 \\
  --no-gpu-zonal-redundancy \\
  --no-cpu-throttling \\
  --min-instances 0 --max-instances 2 \\
  --concurrency 4
EOF

echo ""
echo "3) Deploy CPU-only fallback (${REGION_CPU}, lowest idle unit cost):"
cat <<EOF
gcloud run deploy soundstage-gemma-cpu \\
  --image ${IMAGE_URI} \\
  --project ${PROJECT_ID} \\
  --region ${REGION_CPU} \\
  --no-allow-unauthenticated \\
  --cpu 4 --memory 8Gi \\
  --min-instances 0 --max-instances 2 \\
  --concurrency 1
EOF
