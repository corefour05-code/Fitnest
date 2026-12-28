"""Owner AI assistant (chat + voice). Owner-only; every answer is computed for the caller's own gym."""
import json

from fastapi import APIRouter, Depends, File, Form, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.deps import TenantContext, require_owner
from app.core.entitlements import consume, has_feature, release, require_feature, usage_summary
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
def status(ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    s = get_settings()
    in_plan = has_feature(ctx, "ai_assistant")
    return {"enabled": s.assistant_enabled and in_plan, "configured": s.assistant_enabled, "in_plan": in_plan,
            "voice": s.assistant_enabled and has_feature(ctx, "ai_voice"), "plan": ctx.plan_name,
            "usage": usage_summary(db, ctx)["ai_questions"], "tools": svc.available_tools()}


def _ask(db: Session, ctx: TenantContext, question: str, history: list[dict], client) -> dict:
    """Counts one question against the plan's monthly allowance; refunded if no answer is produced."""
    consume(db, ctx, "ai_questions")
    try:
        return svc.answer(db, ctx, question, history, client)
    except Exception:
        release(db, ctx, "ai_questions")
        raise


@router.post("/chat", dependencies=[Depends(require_feature("ai_assistant"))])
def chat(body: ChatIn, ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db),
         make_client=Depends(sarvam_factory)):
    client = make_client()
    result = _ask(db, ctx, body.message, [t.model_dump() for t in body.history], client)
    # Spoken replies are part of the voice feature; without it the text answer is still returned.
    if body.speak and has_feature(ctx, "ai_voice"):
        return svc.with_speech(result, client)
    return result


@router.post("/voice", dependencies=[Depends(require_feature("ai_assistant")), Depends(require_feature("ai_voice"))])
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

    consume(db, ctx, "ai_questions")
    try:
        heard = client.transcribe(data, audio.filename or "question.m4a", ctype, svc.keyterms(db, ctx))
        if not heard["transcript"]:
            raise AppError("Sorry, I couldn't hear that clearly. Please try again.", code="no_speech")
        result = svc.answer(db, ctx, heard["transcript"], turns, client)
        result = svc.with_speech(result, client, heard["language_code"])
        return {"transcript": heard["transcript"], "heard_language": heard["language_code"], **result}
    except Exception:
        release(db, ctx, "ai_questions")
        raise
