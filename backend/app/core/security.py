"""Password hashing (Argon2id), JWT access tokens and opaque refresh tokens."""
import hashlib
import hmac
import secrets
import uuid
from datetime import datetime, timedelta, timezone

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError

from app.core.config import get_settings

_hasher = PasswordHasher()  # argon2-cffi defaults to Argon2id

# A pre-computed hash used to equalise timing when the account does not exist.
_DUMMY_HASH = _hasher.hash("fitnest-timing-equaliser")


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(password: str, password_hash: str | None) -> bool:
    try:
        return _hasher.verify(password_hash or _DUMMY_HASH, password) and password_hash is not None
    except (VerifyMismatchError, VerificationError, InvalidHashError):
        return False


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def create_access_token(*, user_id: uuid.UUID, session_id: uuid.UUID, workspace_id: uuid.UUID | None,
                        is_platform_admin: bool = False) -> tuple[str, int]:
    """Access tokens carry identity only. Role, gym and permissions are always re-read from the DB."""
    s = get_settings()
    ttl = s.access_token_ttl_minutes * 60
    now = utcnow()
    payload = {
        "sub": str(user_id),
        "sid": str(session_id),
        "ws": str(workspace_id) if workspace_id else None,
        "adm": bool(is_platform_admin),
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(seconds=ttl)).timestamp()),
        "typ": "access",
    }
    return jwt.encode(payload, s.jwt_secret, algorithm=s.jwt_algorithm), ttl


def decode_access_token(token: str) -> dict:
    s = get_settings()
    payload = jwt.decode(token, s.jwt_secret, algorithms=[s.jwt_algorithm])
    if payload.get("typ") != "access":
        raise jwt.InvalidTokenError("wrong token type")
    return payload


def new_opaque_token() -> str:
    return secrets.token_urlsafe(48)


def hash_token(token: str) -> str:
    """Refresh tokens / reset codes are stored only as SHA-256 digests."""
    return hashlib.sha256(token.encode()).hexdigest()


def new_numeric_code(digits: int = 6) -> str:
    return "".join(secrets.choice("0123456789") for _ in range(digits))


def constant_time_equals(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode(), b.encode())
