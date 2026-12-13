"""Owner AI assistant (chat + voice). Owner-only; every answer is computed for the caller's own gym."""
import json

from fastapi import APIRouter, Depends, File, Form, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.deps import TenantContext, require_owner
from app.core.errors import AppError
from app.database.session import get_db
from app.integrations.ai.sarvam import SarvamClient
from app.services import assistant_service as svc

router = APIRouter(prefix="/assistant", tags=["assistant"])

MAX_AUDIO_BYTES = 3 * 1024 * 1024  # ~30 s of compressed speech; Sarvam's REST limit is 30 s
AUDIO_TYPES = {"audio/mp4", "audio/m4a", "audio/x-m4a", "audio/aac", "audio/mpeg", "audio/mp3", "audio/wav",
               "audio/x-wav", "audio/ogg", "audio/webm", "audio/3gpp", "audio/amr", "application/octet-stream"}


class Turn(BaseModel):
    role: str = Field(pattern="^(user|assistant)$")
    content: str = Field(max_length=2000)


class ChatIn(BaseModel):
    message: str = Field(min_length=1, max_length=1000)
    history: list[Turn] = Field(default_factory=list, max_length=20)
    speak: bool = False


def sarvam_factory():
    """Returns a constructor, so the client (and its "not configured" check) is created after auth."""
    return SarvamClient


@router.get("/status")
def status(ctx: TenantContext = Depends(require_owner())):
    s = get_settings()
    return {"enabled": s.assistant_enabled, "voice": s.assistant_enabled,
            "daily_limit": s.assistant_daily_limit, "tools": svc.available_tools()}


@router.post("/chat")
def chat(body: ChatIn, ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db),
         make_client=Depends(sarvam_factory)):
    client = make_client()
    result = svc.answer(db, ctx, body.message, [t.model_dump() for t in body.history], client)
    return svc.with_speech(result, client) if body.speak else result


@router.post("/voice")
def voice(audio: UploadFile = File(...), history: str = Form("[]"),
          ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db),
          make_client=Depends(sarvam_factory)):
    """Spoken question -> transcript -> answer -> spoken reply (MP3, base64)."""
    client = make_client()
    data = audio.file.read(MAX_AUDIO_BYTES + 1)
    if len(data) > MAX_AUDIO_BYTES:
        raise AppError("Recording is too long. Keep questions under 30 seconds.", code="audio_too_long")
    if len(data) < 1000:
        raise AppError("The recording was empty. Hold the mic button while speaking.", code="audio_empty")
    ctype = (audio.content_type or "application/octet-stream").split(";")[0]
    if ctype not in AUDIO_TYPES:
        raise AppError("Unsupported audio format", code="audio_format")
    try:
        turns = [Turn(**t).model_dump() for t in json.loads(history or "[]")][-20:]
    except (ValueError, TypeError):
        turns = []

    heard = client.transcribe(data, audio.filename or "question.m4a", ctype, svc.keyterms(db, ctx))
    if not heard["transcript"]:
        raise AppError("Sorry, I couldn't hear that clearly. Please try again.", code="no_speech")
    result = svc.answer(db, ctx, heard["transcript"], turns, client)
    result = svc.with_speech(result, client, heard["language_code"])
    return {"transcript": heard["transcript"], "heard_language": heard["language_code"], **result}
