#!/usr/bin/env bash
# Deploys the Chatterbox voice service to Cloud Run with an L4 GPU.
# Fill in the variables below, then run: bash deploy.sh
set -euo pipefail

# ---- fill these in ----
PROJECT_ID="your-gcp-project-id"
REGION="us-central1"              # check current L4 GPU region availability if this fails
API_KEY="REPLACE_WITH_A_REAL_SECRET"
# ------------------------

SERVICE_NAME="chatterbox-service"
REPO_NAME="chatterbox-repo"
IMAGE="$REGION-docker.pkg.dev/$PROJECT_ID/$REPO_NAME/$SERVICE_NAME:latest"

echo "==> Setting project"
gcloud config set project "$PROJECT_ID"

echo "==> Enabling required APIs (safe to re-run)"
gcloud services enable run.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com

echo "==> Creating Artifact Registry repo (safe to re-run; will error harmlessly if it exists)"
gcloud artifacts repositories create "$REPO_NAME" \
  --repository-format=docker \
  --location="$REGION" || echo "  (repo may already exist, continuing)"

echo "==> Building and pushing the image via Cloud Build"
gcloud builds submit --tag "$IMAGE"

echo "==> Deploying to Cloud Run with an L4 GPU, always-warm (min-instances=1)"
gcloud run deploy "$SERVICE_NAME" \
  --image "$IMAGE" \
  --region "$REGION" \
  --cpu 8 --memory 32Gi \
  --gpu 1 --gpu-type nvidia-l4 --no-gpu-zonal-redundancy \
  --no-cpu-throttling \
  --max-instances 3 \
  --min-instances 1 \
  --timeout 300 \
  --set-env-vars "API_KEY=$API_KEY" \
  --allow-unauthenticated
# Note: the URL is public, but every request still needs the correct
# x-api-key header (checked inside main.py) — same calling pattern as
# ElevenLabs: one secret in a header, no Google IAM tokens involved.
# If you'd rather lock this down at the network level too (only your
# mockmate backend can reach it at all), switch this to
# --no-allow-unauthenticated and see DEPLOY_VERTEX.md-style IAM auth notes.

echo "==> Done. Service URL:"
gcloud run services describe "$SERVICE_NAME" --region "$REGION" --format="value(status.url)"
