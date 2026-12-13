"""Owner AI assistant: answers questions about the gym from live data, in the owner's language.

Flow: question -> language model chooses allow-listed tools -> backend runs them for the signed-in
owner's gym -> model writes a short answer using only those results -> (optional) spoken reply.
"""
import base64
import json
import logging

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.deps import TenantContext
from app.core.errors import AppError
from app.core.rate_limit import limiter
from app.integrations.ai.sarvam import SarvamClient, detect_language, strip_reasoning
from app.models import StaffProfile
from app.services.assistant_tools import TOOLS, run_tool, tool_specs
from app.services.common import gym_today

log = logging.getLogger("fitnest.assistant")

MAX_TOOL_ROUNDS = 4
MAX_HISTORY = 8

LANGUAGE_NAMES = {"ta-IN": "Tamil", "hi-IN": "Hindi", "te-IN": "Telugu", "kn-IN": "Kannada", "ml-IN": "Malayalam",
                  "mr-IN": "Marathi", "bn-IN": "Bengali", "gu-IN": "Gujarati", "pa-IN": "Punjabi", "od-IN": "Odia",
                  "en-IN": "English"}


def _system_prompt(ctx: TenantContext) -> str:
    s = get_settings()
    today = gym_today(ctx.gym)
    return f"""You are the {s.app_name} assistant for the owner of the gym "{ctx.gym.name}".
Today is {today.isoformat()} ({today.strftime('%A')}). Currency: {ctx.gym.currency}.

How to answer:
- Use the tools to get facts. Never invent numbers, names, dates or times. If no tool can answer, say you
  cannot see that information yet.
- Reply in the same language and style the owner used: Tamil, Hindi, Telugu, English, or mixed
  (e.g. Tanglish/Hinglish). If they write in a native script, answer in that script.
- Your reply may be read aloud: keep it short and natural, 1 to 4 sentences. No markdown, tables or emojis.
  For long lists, mention the count and the first few names.
- Pass names to tools in English letters as they would be saved (e.g. "ரவி" -> "Ravi").
- Work out dates yourself: "today", "yesterday", "last week", "this month" -> YYYY-MM-DD.
- If a tool returns several matching people, ask which one the owner means.
- Say amounts like a person would, e.g. "₹12,500". Collections are money received, not profit.
- You can only read data. If asked to change something, say it can be done in the app.
- Only discuss this gym's business. Politely decline unrelated requests."""


class AssistantLimit(AppError):
    status_code = 429
    code = "assistant_limit_reached"


def _clean_history(history: list[dict] | None) -> list[dict]:
    out = []
    for h in (history or [])[-MAX_HISTORY:]:
        role, content = h.get("role"), str(h.get("content") or "")[:1500]
        if role in ("user", "assistant") and content.strip():
            out.append({"role": role, "content": content})
    return out


def answer(db: Session, ctx: TenantContext, question: str, history: list[dict] | None = None,
           client: SarvamClient | None = None) -> dict:
    question = (question or "").strip()[:1000]
    if not question:
        raise AppError("Please ask a question", code="empty_question")
    s = get_settings()
    try:
        limiter.hit(f"assistant:{ctx.gym_id}", s.assistant_daily_limit, 86400)
    except AppError as e:
        raise AssistantLimit("Daily assistant limit reached for this gym. It resets within 24 hours.") from e
    client = client or SarvamClient()

    messages = [{"role": "system", "content": _system_prompt(ctx)}, *_clean_history(history),
                {"role": "user", "content": question}]
    tools_used: list[str] = []
    for _ in range(MAX_TOOL_ROUNDS):
        msg = client.chat(messages, tools=tool_specs())
        calls = msg.get("tool_calls") or []
        if not calls:
            reply = strip_reasoning(msg.get("content"))
            break
        messages.append({"role": "assistant", "content": msg.get("content") or "", "tool_calls": calls})
        for call in calls:
            fn = call.get("function", {})
            name = fn.get("name", "")
            try:
                args = json.loads(fn.get("arguments") or "{}")
                if not isinstance(args, dict):
                    args = {}
            except json.JSONDecodeError:
                args = {}
            try:
                result = run_tool(db, ctx, name, args)
                tools_used.append(name)
            except AppError as e:
                result = {"error": e.message}
            messages.append({"role": "tool", "tool_call_id": call.get("id", name), "name": name,
                             "content": json.dumps(result, default=str, ensure_ascii=False)})
    else:
        # Too many tool rounds: ask for a final answer without tools.
        reply = strip_reasoning(client.chat(messages).get("content"))

    if not reply:
        reply = "Sorry, I couldn't find an answer to that. Please try asking in a different way."
    log.info("assistant gym=%s tools=%s", ctx.gym_id, tools_used)  # never log the question or data
    return {"reply": reply, "language_code": detect_language(reply), "tools_used": tools_used}


def with_speech(result: dict, client: SarvamClient, language_hint: str | None = None) -> dict:
    lang = result["language_code"]
    if lang == "en-IN" and language_hint and language_hint in LANGUAGE_NAMES:
        lang = language_hint  # romanised reply to a spoken Tamil/Hindi question: speak in that language
    audio = client.speak(result["reply"], lang)
    result["audio_base64"] = base64.b64encode(audio).decode() if audio else None
    result["audio_format"] = "mp3" if audio else None
    return result


def keyterms(db: Session, ctx: TenantContext) -> list[str]:
    """Words that help speech recognition: the gym's name and staff names."""
    staff = db.scalars(select(StaffProfile).where(StaffProfile.gym_id == ctx.gym_id,
                                                  StaffProfile.employment_status != "exited").limit(40)).all()
    return [ctx.gym.name, *[sp.gym_user.user.full_name for sp in staff]]


def available_tools() -> list[dict]:
    return [{"name": t.name, "description": t.description} for t in TOOLS.values()]
