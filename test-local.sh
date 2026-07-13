#!/usr/bin/env bash
# Builds and runs the service locally for a quick smoke test before deploying.
set -euo pipefail

API_KEY="devkey123"

echo "==> Building image"
docker build -t chatterbox-service .

echo "==> Running container (Ctrl+C to stop)"
echo "    If you don't have a local NVIDIA GPU, remove --gpus all from this script."
docker run --rm --gpus all -p 8080:8080 -e API_KEY="$API_KEY" chatterbox-service &
CONTAINER_PID=$!

echo "==> Waiting for the server to come up..."
for i in {1..30}; do
  if curl -s -o /dev/null http://localhost:8080/health; then
    break
  fi
  sleep 2
done

echo "==> Health check:"
curl -s http://localhost:8080/health && echo

echo "==> Listing voices:"
curl -s http://localhost:8080/v1/voices -H "x-api-key: $API_KEY" && echo

echo "==> Generating a test clip (test.wav)..."
curl -s -X POST http://localhost:8080/v1/tts \
  -H "Content-Type: application/json" \
  -H "x-api-key: $API_KEY" \
  -d '{"text": "Hi, tell me about your last project.", "voice": "maya"}' \
  --output test.wav

echo "==> Done — check test.wav. Stopping container."
kill $CONTAINER_PID 2>/dev/null || true
