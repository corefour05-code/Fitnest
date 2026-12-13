"""Owner AI assistant: tool calling, tenant isolation, voice flow and limits. Sarvam is faked (no network)."""
import base64
import json

import pytest

from app.api.v1.assistant import sarvam_factory
from app.core.config import get_settings
from app.integrations.ai.sarvam import detect_language, speakable, strip_reasoning
from app.main import app
from conftest import login, make_member, make_plan, next_phone, register_gym


class FakeSarvam:
    """Scripted stand-in: first asks for `tool` with `args`, then answers from the tool result."""

    def __init__(self, tool="member_attendance", args=None, transcript="இன்னைக்கு ரவி வந்தாரா?"):
        self.tool, self.args, self.transcript = tool, args or {"name": "Ravi"}, transcript
        self.chat_calls: list[list[dict]] = []
        self.spoken: list[tuple[str, str]] = []

    def chat(self, messages, tools=None, max_tokens=800):
        self.chat_calls.append(json.loads(json.dumps(messages)))
        tool_msgs = [m for m in messages if m["role"] == "tool"]
        if not tool_msgs:
            assert tools, "tools must be offered to the model"
            return {"role": "assistant", "content": None, "tool_calls": [
                {"id": "c1", "type": "function", "function": {"name": self.tool, "arguments": json.dumps(self.args)}}]}
        result = json.loads(tool_msgs[-1]["content"])
        return {"role": "assistant", "content": "<think>hidden</think>RESULT " + json.dumps(result, ensure_ascii=False)}

    def transcribe(self, audio, filename, content_type, keyterms=None):
        return {"transcript": self.transcript, "language_code": "ta-IN"}

    def speak(self, text, language_code):
        self.spoken.append((text, language_code))
        return b"ID3-fake-mp3"


@pytest.fixture
def fake():
    f = FakeSarvam()
    app.dependency_overrides[sarvam_factory] = lambda: (lambda: f)
    yield f
    app.dependency_overrides.pop(sarvam_factory, None)


def _result(reply: str) -> dict:
    assert reply.startswith("RESULT "), reply
    return json.loads(reply[len("RESULT "):])


def test_not_configured_and_owner_only(client):
    owner, _ = register_gym(client)
    r = owner.post("/assistant/chat", {"message": "today collection?"})
    assert r.status_code == 503 and r.json()["error"]["code"] == "integration_not_configured"
    assert owner.get("/assistant/status").json()["enabled"] is False

    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    member = login(client, m["member"]["phone"], m["temporary_password"])
    assert member.post("/assistant/chat", {"message": "hi"}).status_code == 403

    phone = next_phone("+9170")
    res = owner.post("/staff", {"full_name": "Desk", "phone": phone, "job_title": "Front desk",
                                "permissions": ["reports.view", "attendance.view", "members.view"]}).json()
    staff = login(client, phone, res["temporary_password"])
    assert staff.post("/assistant/chat", {"message": "hi"}).status_code == 403  # owners only, even with perms


def test_chat_answers_from_tool_results(client, fake):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"], name="Ravi Kumar")
    owner.post("/attendance/check-in", {"member_id": m["member"]["id"]})

    r = owner.post("/assistant/chat", {"message": "இன்னைக்கு ரவி வந்தாரா?"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["tools_used"] == ["member_attendance"]
    data = _result(body["reply"])
    assert data["member"] == "Ravi Kumar" and data["came"] is True and data["visits"][0]["check_in"]
    assert "hidden" not in body["reply"]  # reasoning is stripped
    # The model saw the gym's name and today's date, and no phone numbers were sent to it.
    sent = json.dumps(fake.chat_calls[-1], ensure_ascii=False)
    assert "Iron Temple" in sent and m["member"]["phone"] not in sent


def test_assistant_cannot_see_other_gyms(client, fake):
    gym_a, _ = register_gym(client, name="Gym A")
    plan = make_plan(gym_a)
    make_member(gym_a, plan_id=plan["id"], name="Ravi Kumar")
    gym_b, _ = register_gym(client, name="Gym B")
    data = _result(gym_b.post("/assistant/chat", {"message": "Did Ravi come today?"}).json()["reply"])
    assert data["status"] == "not_found"


def test_ambiguous_names_ask_for_clarification(client, fake):
    owner, _ = register_gym(client)
    make_member(owner, name="Ravi Kumar")
    make_member(owner, name="Ravi Shankar")
    data = _result(owner.post("/assistant/chat", {"message": "Ravi details"}).json()["reply"])
    assert data["status"] == "multiple_matches" and len(data["candidates"]) == 2


def test_bad_tool_arguments_do_not_crash(client, fake):
    owner, _ = register_gym(client)
    fake.tool, fake.args = "collections", {"start_date": "not-a-date"}
    data = _result(owner.post("/assistant/chat", {"message": "collection?"}).json()["reply"])
    assert "error" in data


def test_collections_tool(client, fake):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="1500.00")
    make_member(owner, plan_id=plan["id"], payment="1500.00")
    fake.tool, fake.args = "collections", {}
    data = _result(owner.post("/assistant/chat", {"message": "this month collection"}).json()["reply"])
    assert data["net_collections"] == "1500.00" and "not profit" in data["note"]


def test_voice_question_gets_spoken_reply(client, fake):
    owner, _ = register_gym(client)
    make_member(owner, name="Ravi Kumar")
    r = client.post("/api/v1/assistant/voice", headers=owner.h,
                    files={"audio": ("q.m4a", b"\x00" * 4000, "audio/mp4")},
                    data={"history": json.dumps([{"role": "user", "content": "hello"}])})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["transcript"] == fake.transcript and body["heard_language"] == "ta-IN"
    assert base64.b64decode(body["audio_base64"]) == b"ID3-fake-mp3" and body["audio_format"] == "mp3"
    assert fake.spoken[-1][1] == "ta-IN"  # romanised reply to a Tamil question is spoken in Tamil

    empty = client.post("/api/v1/assistant/voice", headers=owner.h, files={"audio": ("q.m4a", b"\x00", "audio/mp4")})
    assert empty.json()["error"]["code"] == "audio_empty"


def test_daily_limit(client, fake, monkeypatch):
    owner, _ = register_gym(client)
    monkeypatch.setattr(get_settings(), "assistant_daily_limit", 2)
    fake.tool, fake.args = "gym_overview", {}
    assert owner.post("/assistant/chat", {"message": "a"}).status_code == 200
    assert owner.post("/assistant/chat", {"message": "b"}).status_code == 200
    r = owner.post("/assistant/chat", {"message": "c"})
    assert r.status_code == 429 and r.json()["error"]["code"] == "assistant_limit_reached"


def test_language_helpers():
    assert detect_language("ஆம், ரவி வந்தார்") == "ta-IN"
    assert detect_language("हाँ, रवि आए थे") == "hi-IN"
    assert detect_language("Yes, Ravi came at 6:40") == "en-IN"
    assert speakable("**Total:** ₹1,500\n- Ravi") == "Total: ₹1,500\nRavi"
    assert strip_reasoning("<think>x</think> ok") == "ok"


def test_sarvam_client_request_shapes(monkeypatch):
    """The real client against a mock transport: correct endpoints, auth header, and speaker fallback."""
    import httpx

    from app.integrations.ai.sarvam import SarvamClient

    monkeypatch.setattr(get_settings(), "sarvam_api_key", "sk_test")
    seen = []

    def handler(req: httpx.Request):
        seen.append(req)
        assert req.headers["api-subscription-key"] == "sk_test"
        if req.url.path == "/v1/chat/completions":
            body = json.loads(req.content)
            assert body["model"] and body["tools"] and body["reasoning_effort"] == "low"
            return httpx.Response(200, json={"choices": [{"message": {"role": "assistant", "content": "ok"}}]})
        if req.url.path == "/speech-to-text":
            assert b'name="language_code"' in req.content and b"unknown" in req.content
            return httpx.Response(200, json={"transcript": " vanakkam ", "language_code": "ta-IN"})
        if req.url.path == "/text-to-speech":
            body = json.loads(req.content)
            if "speaker" in body:
                return httpx.Response(400, text='{"error":"invalid speaker"}')
            return httpx.Response(200, json={"audios": [base64.b64encode(b"mp3").decode()]})
        return httpx.Response(404)

    http = httpx.Client(base_url="https://api.sarvam.ai", transport=httpx.MockTransport(handler),
                        headers={"api-subscription-key": "sk_test"})
    c = SarvamClient(http=http)
    assert c.chat([{"role": "user", "content": "hi"}], tools=[{"type": "function"}])["content"] == "ok"
    assert c.transcribe(b"x" * 10, "q.m4a", "audio/mp4")["transcript"] == "vanakkam"
    assert c.speak("**வணக்கம்**", "ta-IN") == b"mp3"  # retried without the rejected speaker
    assert json.loads(seen[-1].content)["text"] == "வணக்கம்"


def test_sarvam_errors_are_friendly(monkeypatch):
    import httpx

    from app.integrations.ai.sarvam import AssistantUnavailable, SarvamClient

    monkeypatch.setattr(get_settings(), "sarvam_api_key", "sk_test")
    http = httpx.Client(base_url="https://api.sarvam.ai",
                        transport=httpx.MockTransport(lambda r: httpx.Response(403, text="bad key sk_test")))
    with pytest.raises(AssistantUnavailable) as e:
        SarvamClient(http=http).chat([{"role": "user", "content": "hi"}])
    assert "sk_test" not in e.value.message
