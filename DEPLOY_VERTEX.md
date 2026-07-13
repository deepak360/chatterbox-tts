# Deploying to Vertex AI (alternative to Cloud Run)

Same container image, same `main.py` — no code changes needed. Vertex AI
just wraps it differently: your container becomes a "Model" resource
deployed to an "Endpoint" resource, instead of a standalone Cloud Run service.

Two things to know before you commit to this path (see main README.md for
the fuller comparison against Cloud Run):
- Call it via `:rawPredict`, not `:predict` — this passes your request/response
  through untouched, so the existing `/v1/tts` endpoint (raw WAV bytes) works
  as-is. `:predict` would force everything into an `instances`/`predictions`
  JSON wrapper, which is awkward for binary audio.
- Auth is Google Cloud IAM (a bearer token), not the `x-api-key` header —
  your calling service needs a service account with `roles/aiplatform.user`.

## 1. Build and push the image (same as the Cloud Run path)

```bash
export PROJECT_ID=your-gcp-project-id
export REGION=us-central1

gcloud artifacts repositories create chatterbox-repo \
  --repository-format=docker --location=$REGION   # skip if you already created this

gcloud builds submit --tag $REGION-docker.pkg.dev/$PROJECT_ID/chatterbox-repo/chatterbox-service:latest
```

## 2. Upload it as a Vertex AI Model

This points Vertex AI at your existing routes — no changes to `main.py`.

```bash
gcloud ai models upload \
  --region=$REGION \
  --display-name=chatterbox-tts \
  --container-image-uri=$REGION-docker.pkg.dev/$PROJECT_ID/chatterbox-repo/chatterbox-service:latest \
  --container-health-route=/health \
  --container-predict-route=/v1/tts \
  --container-ports=8080
```

Note the model ID it prints — you'll need it in the next step.

## 3. Create an endpoint and deploy the model to it (with a GPU)

```bash
gcloud ai endpoints create \
  --region=$REGION \
  --display-name=chatterbox-endpoint

# note the ENDPOINT_ID this prints

gcloud ai endpoints deploy-model ENDPOINT_ID \
  --region=$REGION \
  --model=MODEL_ID \
  --display-name=chatterbox-deployment \
  --machine-type=g2-standard-8 \
  --accelerator-type=NVIDIA_L4 \
  --accelerator-count=1 \
  --min-replica-count=1 \
  --max-replica-count=3
```

`g2-standard-8` is the machine family that pairs with L4 GPUs on GCP, matching
what we used on Cloud Run. `min-replica-count=1` keeps it warm (no cold
start) — check current docs if you want to try scale-to-zero, support for
this varies by machine/accelerator type and is less mature than Cloud Run's.

## 4. Calling it (from mockmate or anywhere else)

Requires a bearer token from a service account with `roles/aiplatform.user`.
For a quick manual test using your own gcloud login:

```bash
curl -X POST \
  -H "Authorization: Bearer $(gcloud auth print-access-token)" \
  -H "Content-Type: application/json" \
  "https://$REGION-aiplatform.googleapis.com/v1/projects/$PROJECT_ID/locations/$REGION/endpoints/ENDPOINT_ID:rawPredict" \
  -d '{"text": "Tell me about your last project.", "voice": "maya"}' \
  --output response.wav
```

For your mockmate backend, use a Google Cloud client library (e.g.
`google-auth` in Python) to mint a token from a service account, rather than
shelling out to `gcloud`.

## Which should you actually use?

If this is purely for the mockmate interview feature and nothing else in your
stack already lives on Vertex AI, Cloud Run (see main README.md) is simpler:
a plain API key instead of IAM plumbing, and better-proven scale-to-zero for
bursty traffic. Vertex AI makes more sense if you want this voice service
sitting alongside other ML models/pipelines you're already managing there, or
your org standardizes deployments through Vertex AI Model Registry.
