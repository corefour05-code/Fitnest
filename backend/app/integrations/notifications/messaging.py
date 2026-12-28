"""Outbound email/SMS/push delivery.

Delivery providers require credentials. When a provider is not configured we do NOT pretend
the message was sent: the result is reported as `disabled`, and in development the content
is logged so engineers can test flows locally.
"""
import json
import logging
import smtplib
from email.message import EmailMessage

from app.core.config import get_settings

log = logging.getLogger("fitnest.messaging")


def send_email(to: str, subject: str, body: str) -> str:
    s = get_settings()
    if s.email_provider != "smtp" or not s.smtp_host:
        if not s.is_production:
            log.info("[email disabled] to=%s subject=%s body=%s", to, subject, body)
        return "disabled"
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = s.smtp_from, to, subject
    msg.set_content(body)
    try:
        with smtplib.SMTP(s.smtp_host, s.smtp_port, timeout=10) as smtp:
            smtp.starttls()
            if s.smtp_username:
                smtp.login(s.smtp_username, s.smtp_password)
            smtp.send_message(msg)
        return "sent"
    except Exception:
        log.exception("email delivery failed")
        return "failed"


def deliver_password_reset_code(user, code: str) -> str:
    s = get_settings()
    body = (f"Your {s.app_name} password reset code is {code}. It expires in "
            f"{s.password_reset_code_ttl_minutes} minutes. If you did not request this, ignore this message.")
    if user.email:
        return send_email(user.email, f"{s.app_name} password reset code", body)
    # SMS provider integration is awaiting credentials; never log codes in production.
    if not s.is_production:
        log.info("[sms disabled] to=%s body=%s", user.phone, body)
    return "disabled"


class PushSender:
    """Firebase Cloud Messaging (HTTP v1). Requires FCM_ENABLED and a service-account JSON."""

    def __init__(self) -> None:
        s = get_settings()
        self.enabled = bool(s.fcm_enabled and s.fcm_service_account_json)
        self._app = None
        if self.enabled:
            try:
                import firebase_admin  # optional dependency
                from firebase_admin import credentials
                cred = credentials.Certificate(json.loads(s.fcm_service_account_json))
                self._app = firebase_admin.initialize_app(cred, name="fitnest")
            except Exception:
                log.exception("FCM initialisation failed; push disabled")
                self.enabled = False

    def send(self, tokens: list[str], title: str, body: str, data: dict | None = None) -> str:
        if not self.enabled or not tokens:
            return "disabled"
        try:
            from firebase_admin import messaging
            msg = messaging.MulticastMessage(tokens=tokens,
                                             notification=messaging.Notification(title=title, body=body),
                                             data={k: str(v) for k, v in (data or {}).items()})
            resp = messaging.send_each_for_multicast(msg, app=self._app)
            return "sent" if resp.success_count else "failed"
        except Exception:
            log.exception("push delivery failed")
            return "failed"


    def send_many(self, tokens: list[str], title: str, body: str, data: dict | None = None) -> tuple[set[str], set[str]]:
        """Sends to any number of devices (FCM allows 500 per call). Returns (delivered, dead) tokens;
        dead tokens belong to uninstalled apps and should be deleted."""
        ok: set[str] = set()
        dead: set[str] = set()
        if not self.enabled or not tokens:
            return ok, dead
        from firebase_admin import messaging
        payload = {k: str(v) for k, v in (data or {}).items()}
        for i in range(0, len(tokens), 500):
            chunk = tokens[i:i + 500]
            try:
                resp = messaging.send_each_for_multicast(
                    messaging.MulticastMessage(tokens=chunk, notification=messaging.Notification(title=title, body=body),
                                               data=payload), app=self._app)
            except Exception:
                log.exception("push delivery failed")
                continue
            for tok, r in zip(chunk, resp.responses):
                if r.success:
                    ok.add(tok)
                elif isinstance(r.exception, (messaging.UnregisteredError, messaging.SenderIdMismatchError)):
                    dead.add(tok)
        return ok, dead


_push: PushSender | None = None


def push_sender() -> PushSender:
    global _push
    if _push is None:
        _push = PushSender()
    return _push
