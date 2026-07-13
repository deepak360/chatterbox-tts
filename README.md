# Chatterbox Voice Service

A self-hosted, ElevenLabs-shaped TTS API. Deploy it once as its own service on
GCP, then call it from mockmate (or anything else) with a POST request —
same pattern as calling ElevenLabs, just your own URL.

## 1. Add your persona voices

Drop 5-10 second reference clips into `voices/` before building, named to
match how you'll call them:

```
voices/maya.wav
voices/david.wav
voices/priya.wav
voices/robert.wav
```

See `voices/README.txt` for details.

## 2. Run it locally with Docker

Easiest option — Docker Compose (one command):

```bash
cp .env.example .env      # edit the API_KEY inside if you want something other than the default
docker compose up --build
```

No local NVIDIA GPU? Open `docker-compose.yml` and delete the whole `deploy:` block — it'll run on CPU instead (slower, but fine for testing).

Or use the included script, which also runs a smoke test automatically:
```bash
bash test-local.sh
```

Or do it by hand:
```bash
docker build -t chatterbox-service .
docker run --gpus all -p 8080:8080 -e API_KEY=devkey123 chatterbox-service
```

No local GPU? Drop `--gpus all` from the run command — it'll fall back to
CPU (slow, but fine for a smoke test).

Check it's alive:
```bash
curl http://localhost:8080/health
```

Generate speech, same shape as your ElevenLabs calls:
```bash
curl -X POST http://localhost:8080/v1/tts \
  -H "Content-Type: application/json" \
  -H "x-api-key: devkey123" \
  -d '{"text": "Hi, tell me about your last project.", "voice": "maya"}' \
  --output test.wav
```

## 3. Deploy to GCP (Cloud Run with a GPU)

Cloud Run's GPU support is fully managed — no drivers to install — and
scales to zero when nobody's calling it, so you're not paying for an idle
GPU between interviews.

```bash
# one-time setup
export PROJECT_ID=your-gcp-project-id
export REGION=us-central1   # check current L4 GPU region availability in GCP docs

gcloud config set project $PROJECT_ID
gcloud services enable run.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com

gcloud artifacts repositories create chatterbox-repo \
  --repository-format=docker \
  --location=$REGION

# build + push the image via Cloud Build (no local Docker required for this step)
gcloud builds submit --tag $REGION-docker.pkg.dev/$PROJECT_ID/chatterbox-repo/chatterbox-service:latest

# deploy with an L4 GPU attached
gcloud run deploy chatterbox-service \
  --image $REGION-docker.pkg.dev/$PROJECT_ID/chatterbox-repo/chatterbox-service:latest \
  --region $REGION \
  --cpu 8 --memory 32Gi \
  --gpu 1 --gpu-type nvidia-l4 --no-gpu-zonal-redundancy \
  --no-cpu-throttling \
  --max-instances 3 \
  --min-instances 1 \
  --timeout 300 \
  --set-env-vars API_KEY=REPLACE_WITH_A_REAL_SECRET \
  --allow-unauthenticated
```

The URL ends up public, but every request still needs the correct
`x-api-key` header — same calling pattern as ElevenLabs: one secret in a
header, no Google IAM tokens involved. If you'd rather lock this down at
the network level too, switch to `--no-allow-unauthenticated` (see notes
below and `DEPLOY_VERTEX.md` for the IAM-auth alternative).

Notes on the flags:
- `--cpu 8 --memory 32Gi` — Google's recommended minimums for an L4-attached service.
- `--no-cpu-throttling` — GPU workloads need consistent CPU, this keeps it from being throttled between requests.
- `--allow-unauthenticated` — the URL itself is public, but the `x-api-key` check in `main.py` is what actually protects it — same simple pattern as calling ElevenLabs. Switch to `--no-allow-unauthenticated` if you want Google Cloud IAM to also gate network access (more setup: your mockmate backend would need a service account and identity tokens).
- `--min-instances 1` — keeps one instance always warm, so there's no cold-start delay when a candidate starts an interview. This means you're paying for that GPU continuously, not just per-request. Set it to `0` instead if you'd rather save cost and accept a slow first response after idle periods.

## 4. Calling it from mockmate

Once deployed, `gcloud run services describe chatterbox-service --region $REGION` gives you the service URL. Call it exactly like you called ElevenLabs:

```bash
curl -X POST https://chatterbox-service-xxxxx.a.run.app/v1/tts \
  -H "Content-Type: application/json" \
  -H "x-api-key: REPLACE_WITH_A_REAL_SECRET" \
  -d '{"text": "Tell me about a time you disagreed with a teammate.", "voice": "david"}' \
  --output response.wav
```

Swap this URL in for the ElevenLabs endpoint in your mockmate code — the
request/response shape (POST JSON in, audio bytes out) is intentionally
close to what you already have.

## Cost note

This is configured with `--min-instances 1`, meaning one GPU instance stays
running continuously (no cold starts, but you're billed for that GPU 24/7,
not just during interviews). If cost becomes a concern, the cheapest lever is
switching to `--min-instances 0` (scale-to-zero) — you'd only be billed while
a request is actually being served, at the cost of a slow first response
after idle periods. You can also reduce always-on cost by only scaling to 1
during your expected usage hours (e.g. a scheduled Cloud Scheduler job that
flips `min-instances` up/down) rather than 24/7 — ask if you want that set up.
