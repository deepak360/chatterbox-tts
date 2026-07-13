# CUDA + PyTorch already matched and tested together — avoids version-mismatch headaches.
FROM pytorch/pytorch:2.4.0-cuda12.1-cudnn9-runtime

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    libsndfile1 ffmpeg git \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py .

# Put your persona reference clips (5-10s each) in ./voices before building,
# e.g. voices/maya.wav, voices/david.wav, voices/priya.wav, voices/robert.wav
COPY voices ./voices

ENV VOICES_DIR=/app/voices
ENV PORT=8080
EXPOSE 8080

CMD ["sh", "-c", "uvicorn main:app --host 0.0.0.0 --port ${PORT}"]
