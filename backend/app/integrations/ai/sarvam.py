"""Sarvam AI client: chat completions (with tool calling), speech-to-text and text-to-speech.

Configured only through environment variables (SARVAM_API_KEY etc.). The API key is never logged or
returned to clients. Only the question, the minimum tool results needed to answer it, and audio for
transcription are sent to Sarvam.
"""
import base64
import json
import logging
import re

import httpx

from app.core.config import get_settings
from app.core.errors import AppError, IntegrationNotConfigured

log = logging.getLogger("fitnest.sarvam")

# Languages Sarvam text-to-speech can speak.
TTS_LANGUAGES = {"bn-IN", "en-IN", "gu-IN", "hi-IN", "kn-IN", "ml-IN", "mr-IN", "od-IN", "pa-IN", "ta-IN", "te-IN"}

_SCRIPTS = [  # (first codepoint, last codepoint, language)
    (0x0B80, 0x0BFF, "ta-IN"), (0x0900, 0x097F, "hi-IN"), (0x0980, 0x09FF, "bn-IN"), (0x0A00, 0x0A7F, "pa-IN"),
    (0x0A80, 0x0AFF, "gu-IN"), (0x0B00, 0x0B7F, "od-IN"), (0x0C00, 0x0C7F, "te-IN"), (0x0C80, 0x0CFF, "kn-IN"),
    (0x0D00, 0x0D7F, "ml-IN"),
]


class AssistantUnavailable(AppError):
    status_code = 502
    code = "assistant_unavailable"


def detect_language(text: str) -> str:
    """Language for the spoken reply, from the script the text is written in (romanised text -> en-IN)."""
    counts: dict[str, int] = {}
    for ch in text:
        cp = ord(ch)
        for lo, hi, lang in _SCRIPTS:
            if lo <= cp <= hi:
                counts[lang] = counts.get(lang, 0) + 1
                break
    return max(counts, key=counts.get) if counts else "en-IN"


def speakable(text: str, limit: int = 2400) -> str:
    """Strip markdown so the voice does not read symbols aloud; respect the TTS length limit."""
    t = re.sub(r"[*_`#|>]+", "", text)
    t = re.sub(r"^\s*[-•]\s+", "", t, flags=re.M)
    t = re.sub(r"\s+\n", "\n", t).strip()
    return t[:limit]


def strip_reasoning(text: str | None) -> str:
    return re.sub(r"<think>.*?</think>", "", text or "", flags=re.S).strip()


class SarvamClient:
    def __init__(self, http: httpx.Client | None = None):
        s = get_settings()
        if not s.sarvam_api_key:
            raise IntegrationNotConfigured(
                "The AI assistant is not configured yet. Add SARVAM_API_KEY to the server environment.")
        self.s = s
        self.http = http or httpx.Client(
            base_url=s.sarvam_base_url, timeout=httpx.Timeout(60.0, connect=10.0),
            headers={"api-subscription-key": s.sarvam_api_key})

    def _check(self, r: httpx.Response, what: str) -> dict:
        if r.status_code >= 400:
            # Log the provider's message for operators; never echo it (or the key) to the client.
            log.warning("sarvam %s failed: %s %s", what, r.status_code, r.text[:500])
            if r.status_code in (401, 403):
                raise AssistantUnavailable("The AI service rejected the API key. Check SARVAM_API_KEY.")
            if r.status_code == 429:
                raise AssistantUnavailable("The AI service is busy or the usage quota is exhausted. Try again shortly.")
            raise AssistantUnavailable("The AI service could not process this request. Please try again.")
        return r.json()

    def chat(self, messages: list[dict], tools: list[dict] | None = None, max_tokens: int = 800) -> dict:
        body: dict = {"model": self.s.sarvam_chat_model, "messages": messages, "max_tokens": max_tokens,
                      "temperature": 0.2}
        if tools:
            body["tools"] = tools
            body["tool_choice"] = "auto"
        effort = self.s.sarvam_reasoning_effort
        if effort and "conversations" not in self.s.sarvam_chat_model:
            body["reasoning_effort"] = None if effort == "none" else effort
        try:
            r = self.http.post("/v1/chat/completions", json=body)
        except httpx.HTTPError as e:
            log.warning("sarvam chat network error: %s", e)
            raise AssistantUnavailable("Could not reach the AI service. Please try again.") from e
        data = self._check(r, "chat")
        return data["choices"][0]["message"]

    def transcribe(self, audio: bytes, filename: str, content_type: str, keyterms: list[str] | None = None) -> dict:
        form = {"model": self.s.sarvam_stt_model, "language_code": "unknown", "mode": "transcribe"}
        if keyterms and self.s.sarvam_stt_model.endswith("v4"):
            form["keyterms"] = json.dumps([k[:64] for k in keyterms[:50]])
        try:
            r = self.http.post("/speech-to-text", data=form, files={"file": (filename, audio, content_type)})
        except httpx.HTTPError as e:
            raise AssistantUnavailable("Could not reach the speech service. Please try again.") from e
        data = self._check(r, "speech-to-text")
        return {"transcript": (data.get("transcript") or "").strip(), "language_code": data.get("language_code")}

    def speak(self, text: str, language_code: str) -> bytes | None:
        """MP3 audio for the reply, or None if the language is not supported for speech."""
        lang = language_code if language_code in TTS_LANGUAGES else "en-IN"
        text = speakable(text)
        if not text:
            return None
        body = {"text": text, "language_code": lang, "model": self.s.sarvam_tts_model,
                "speaker": self.s.sarvam_tts_speakers.get(lang, self.s.sarvam_tts_speaker),
                "pace": self.s.sarvam_tts_pace, "speech_sample_rate": 24000, "output_audio_codec": "mp3"}
        try:
            r = self.http.post("/text-to-speech", json=body)
            if r.status_code == 400 and "speaker" in r.text.lower():
                # Configured voice not valid for this model/language: fall back to the model's default voice.
                log.warning("sarvam tts speaker %r rejected for %s; using default voice", body["speaker"], lang)
                body.pop("speaker")
                r = self.http.post("/text-to-speech", json=body)
        except httpx.HTTPError as e:
            raise AssistantUnavailable("Could not reach the voice service. Please try again.") from e
        data = self._check(r, "text-to-speech")
        audios = data.get("audios") or []
        return base64.b64decode(audios[0]) if audios else None


def get_client() -> SarvamClient:
    return SarvamClient()
