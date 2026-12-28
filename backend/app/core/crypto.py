"""Symmetric encryption for biometric face templates and rotating HMAC tokens for QR check-in."""
import base64
import hashlib
import hmac
import json
import time
import uuid

from cryptography.fernet import Fernet, InvalidToken

from app.core.config import get_settings

QR_BUCKET_SECONDS = 120  # rotating QR refreshes every 2 minutes; accepts current or previous bucket


def _derive_key(purpose: str) -> bytes:
    s = get_settings()
    seed = f"{purpose}:{s.jwt_secret}".encode("utf-8")
    return hashlib.sha256(seed).digest()


def _fernet() -> Fernet:
    return Fernet(base64.urlsafe_b64encode(_derive_key("face-template-v1")))


def encrypt_embedding(embedding: list[float]) -> str:
    payload = json.dumps([round(float(x), 6) for x in embedding], separators=(",", ":")).encode("utf-8")
    return _fernet().encrypt(payload).decode("ascii")


def decrypt_embedding(ciphertext: str) -> list[float]:
    try:
        raw = _fernet().decrypt(ciphertext.encode("ascii"))
    except (InvalidToken, ValueError) as exc:
        raise ValueError("Unable to decrypt stored face template") from exc
    return [float(x) for x in json.loads(raw.decode("utf-8"))]


def _qr_sig(gym_id: uuid.UUID, member_id: uuid.UUID, bucket: int) -> str:
    msg = f"FN1:{gym_id}:{member_id}:{bucket}".encode("utf-8")
    return hmac.new(_derive_key("qr-checkin-v1"), msg, hashlib.sha256).hexdigest()[:24]


def create_qr_token(gym_id: uuid.UUID, member_id: uuid.UUID, *, now: float | None = None) -> tuple[str, int]:
    ts = now if now is not None else time.time()
    bucket = int(ts // QR_BUCKET_SECONDS)
    sig = _qr_sig(gym_id, member_id, bucket)
    expires_in = int((bucket + 1) * QR_BUCKET_SECONDS - ts)
    return f"FN1.{member_id}.{bucket}.{sig}", max(expires_in, 1)


def verify_qr_token(gym_id: uuid.UUID, token: str, *, now: float | None = None) -> uuid.UUID | None:
    parts = (token or "").strip().split(".")
    if len(parts) != 4 or parts[0] != "FN1":
        return None
    try:
        member_id = uuid.UUID(parts[1])
        bucket = int(parts[2])
    except ValueError:
        return None
    current_bucket = int((now if now is not None else time.time()) // QR_BUCKET_SECONDS)
    if bucket < current_bucket - 1 or bucket > current_bucket + 1:
        return None
    expected = _qr_sig(gym_id, member_id, bucket)
    if not hmac.compare_digest(parts[3], expected):
        return None
    return member_id


# ---------------------------------------------------------------- permanent gym wall QR
def _gym_qr_sig(gym_id: uuid.UUID) -> str:
    msg = f"FNG1:{gym_id}".encode("utf-8")
    return hmac.new(_derive_key("gym-qr-v1"), msg, hashlib.sha256).hexdigest()[:24]


def create_gym_qr_token(gym_id: uuid.UUID) -> str:
    """Permanent, deterministic QR token for a gym's reception wall poster."""
    return f"FNG1.{gym_id}.{_gym_qr_sig(gym_id)}"


def verify_gym_qr_token(token: str) -> uuid.UUID | None:
    parts = (token or "").strip().split(".")
    if len(parts) != 3 or parts[0] != "FNG1":
        return None
    try:
        gym_id = uuid.UUID(parts[1])
    except ValueError:
        return None
    if not hmac.compare_digest(parts[2], _gym_qr_sig(gym_id)):
        return None
    return gym_id
