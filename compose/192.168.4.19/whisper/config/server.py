#!/usr/bin/env python3
"""OpenAI-compatible faster-whisper STT server for CPU inference."""

import os
import tempfile
import threading
from typing import Optional

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.responses import PlainTextResponse
from faster_whisper import WhisperModel
import uvicorn

DEFAULT_MODEL = os.environ.get("WHISPER_MODEL", "small")
COMPUTE_TYPE = os.environ.get("WHISPER_COMPUTE_TYPE", "int8")
CPU_THREADS = int(os.environ.get("WHISPER_CPU_THREADS", "4"))

app = FastAPI(title="Faster Whisper STT API", version="1.0.0")

_model_cache: dict[str, WhisperModel] = {}
_model_lock = threading.Lock()


def get_model(model_name: str) -> WhisperModel:
    """Load and cache a WhisperModel instance thread-safely."""
    with _model_lock:
        if model_name not in _model_cache:
            _model_cache[model_name] = WhisperModel(
                model_name,
                device="cpu",
                compute_type=COMPUTE_TYPE,
                cpu_threads=CPU_THREADS,
            )
        return _model_cache[model_name]


@app.on_event("startup")
def preload_default_model() -> None:
    """Preload the default Whisper model on startup."""
    get_model(DEFAULT_MODEL)


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "default_model": DEFAULT_MODEL,
        "compute_type": COMPUTE_TYPE,
    }


@app.get("/v1/models")
async def list_models():
    return {
        "object": "list",
        "data": [
            {"id": "whisper", "object": "model", "created": 1700000000, "owned_by": "faster-whisper"},
            {"id": "whisper-1", "object": "model", "created": 1700000000, "owned_by": "faster-whisper"},
            {"id": DEFAULT_MODEL, "object": "model", "created": 1700000000, "owned_by": "faster-whisper"},
        ],
    }


@app.post("/v1/audio/transcriptions")
async def transcribe(
    file: UploadFile = File(...),
    model: Optional[str] = Form(None),
    language: Optional[str] = Form(None),
    prompt: Optional[str] = Form(None),
    response_format: Optional[str] = Form("json"),
    temperature: Optional[float] = Form(0.0),
):
    target_model = DEFAULT_MODEL
    if model and model not in ("whisper", "whisper-1", "default"):
        target_model = model

    suffix = os.path.splitext(file.filename or "")[1] or ".wav"
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        tmp.write(await file.read())
        tmp_path = tmp.name

    try:
        whisper_model = get_model(target_model)
        kwargs = {
            "beam_size": 5,
            "vad_filter": True,
            "temperature": temperature if temperature is not None else 0.0,
        }
        if language:
            kwargs["language"] = language
        if prompt:
            kwargs["initial_prompt"] = prompt

        segments, _ = whisper_model.transcribe(tmp_path, **kwargs)
        transcription_text = " ".join(seg.text.strip() for seg in segments if seg.text.strip()).strip()

        if response_format == "text":
            return PlainTextResponse(transcription_text)

        return {"text": transcription_text}

    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc
    finally:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass


if __name__ == "__main__":
    host = os.environ.get("HOST", "0.0.0.0")
    port = int(os.environ.get("PORT", "8081"))
    uvicorn.run(app, host=host, port=port)
