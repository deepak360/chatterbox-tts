"""
Chatterbox Voice Service
-------------------------
A small HTTP API wrapping Chatterbox TTS, meant to be called the same way
your app currently calls ElevenLabs: POST some text (+ a voice name), get
audio bytes back.

Endpoints:
  GET  /health          liveness check
  GET  /v1/voices        list available persona voices (baked into the image under ./voices)
  POST /v1/tts           { "text": str, "voice": str|null, "exaggeration": float, "cfg_weight": float }
                         -> returns audio/wav bytes

Auth: set the API_KEY env var in deployment, then pass header  x-api-key: <value>
      on every request. If API_KEY is unset, auth is skipped (fine for local testing only).
"""

import os
import io
import time
from pathlib import Path
from typing import Optional

import torch
import torchaudio as ta
from fastapi import FastAPI, HTTPException, Header
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from chatterbox.tts import ChatterboxTTS

APP_API_KEY = os.environ.get("API_KEY")  # set in Cloud Run env vars for real deployments
VOICES_DIR = Path(os.environ.get("VOICES_DIR", "/app/voices"))
DEVICE = "cuda" if torch.cuda.is_available() else "cpu"

app = FastAPI(title="Chatterbox Voice Service")

_model = None  # lazy-loaded so /health responds instantly even before the model is warm


def get_model():
    global _model
    if _model is None:
        print(f"[chatterbox] loading model on {DEVICE} ...")
        _model = ChatterboxTTS.from_pretrained(device=DEVICE)
        print("[chatterbox] model loaded.")
    return _model


class TTSRequest(BaseModel):
    text: str
    voice: Optional[str] = None      # matches a filename in ./voices, e.g. "maya" -> voices/maya.wav
    exaggeration: float = 0.5        # 0 = flat/calm, 1 = very expressive
    cfg_weight: float = 0.5          # higher = closer to the reference voice, lower = more expressive drift


def check_auth(x_api_key: Optional[str]):
    if APP_API_KEY and x_api_key != APP_API_KEY:
        raise HTTPException(status_code=401, detail="Invalid or missing API key")


@app.get("/health")
def health():
    return {"status": "ok", "device": DEVICE, "model_loaded": _model is not None}


@app.get("/v1/voices")
def list_voices(x_api_key: Optional[str] = Header(None)):
    check_auth(x_api_key)
    if not VOICES_DIR.exists():
        return {"voices": []}
    return {"voices": sorted(f.stem for f in VOICES_DIR.glob("*.wav"))}


@app.post("/v1/tts")
def text_to_speech(req: TTSRequest, x_api_key: Optional[str] = Header(None)):
    check_auth(x_api_key)

    if not req.text or not req.text.strip():
        raise HTTPException(status_code=400, detail="`text` cannot be empty")

    model = get_model()

    audio_prompt_path = None
    if req.voice:
        candidate = VOICES_DIR / f"{req.voice}.wav"
        if not candidate.exists():
            raise HTTPException(
                status_code=404,
                detail=f"Voice '{req.voice}' not found. Call GET /v1/voices to see what's available.",
            )
        audio_prompt_path = str(candidate)

    start = time.time()
    wav = model.generate(
        req.text,
        audio_prompt_path=audio_prompt_path,
        exaggeration=req.exaggeration,
        cfg_weight=req.cfg_weight,
    )
    print(f"[chatterbox] generated {len(req.text)} chars in {time.time() - start:.2f}s")

    buffer = io.BytesIO()
    ta.save(buffer, wav, model.sr, format="wav")
    buffer.seek(0)
    return StreamingResponse(buffer, media_type="audio/wav")
