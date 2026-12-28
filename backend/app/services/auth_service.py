import logging
import uuid
from datetime import timedelta

from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.deps import AuthContext, resolve_write_policy
from app.core.errors import AppError, Forbidden, Unauthorized
from app.core.rate_limit import limiter
from app.core.security import (create_access_token, hash_password, hash_token, new_numeric_code,
                               new_opaque_token, utcnow, verify_password)
from app.models import (Gym, GymMember, GymSubscription, GymUser, PasswordResetCode, RefreshToken, SaasPlan,
                        StaffPermission, User, UserSession)
from app.permissions.catalog import all_permission_codes
from app.schemas.auth import ActiveWorkspaceOut, MeOut, TokenOut, UserOut, WorkspaceOut
from app.schemas.common import normalize_phone
from app.services.common import audit

log = logging.getLogger("fitnest.auth")
GENERIC_LOGIN_ERROR = "Incorrect email/mobile number or password"


def find_user_by_identifier(db: Session, identifier: str) -> User | None:
    identifier = identifier.strip()
    if "@" in identifier:
        return db.scalar(select(User).where(User.email == identifier.lower()))
    try:
        phone = normalize_phone(identifier)
    except ValueError:
        return None
    user = db.scalar(select(User).where(User.phone == phone))
    if user:
        return user
    # Indian numbers are saved either as "98450 12345" or "+91 98450 12345"; accept either way of typing it.
    digits = phone.lstrip("+")
    alt = None
    if len(digits) == 10 and not phone.startswith("+"):
        alt = "+91" + digits
    elif phone.startswith("+91") and len(digits) == 12:
        alt = digits[2:]
    return db.scalar(select(User).where(User.phone == alt)) if alt else None


def active_workspaces(db: Session, user: User) -> list[GymUser]:
    return list(db.scalars(
        select(GymUser).join(Gym, Gym.id == GymUser.gym_id)
        .where(GymUser.user_id == user.id, GymUser.status == "active")
        .order_by(GymUser.created_at)))


def _issue_refresh(db: Session, session: UserSession) -> str:
    raw = new_opaque_token()
    db.add(RefreshToken(session_id=session.id, token_hash=hash_token(raw),
                        expires_at=utcnow() + timedelta(days=get_settings().refresh_token_ttl_days)))
    return raw


def build_me(db: Session, user: User, session: UserSession) -> MeOut:
    wss = active_workspaces(db, user)
    ws_out = [WorkspaceOut(id=w.id, gym_id=w.gym_id, gym_name=w.gym.name, gym_logo_url=w.gym.logo_url, role=w.role)
              for w in wss]
    active = None
    current = next((w for w in wss if w.id == session.workspace_id), None)
    if current:
        if current.role == "owner":
            perms = sorted(all_permission_codes())
        elif current.role == "staff":
            perms = sorted(db.scalars(select(StaffPermission.permission_code)
                                      .where(StaffPermission.gym_user_id == current.id)))
        else:
            perms = []
        sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == current.gym_id))
        plan = db.get(SaasPlan, sub.plan_id) if sub else None
        sub_status, write_allowed = resolve_write_policy(db, current.gym, sub)
        member_id = None
        is_trainer = False
        if current.role == "member":
            member_id = db.scalar(select(GymMember.id).where(GymMember.gym_user_id == current.id))
        else:
            is_trainer = db.scalar(select(GymMember.id).where(
                GymMember.gym_id == current.gym_id, GymMember.trainer_id == current.id,
                GymMember.is_archived.is_(False)).limit(1)) is not None
        active = ActiveWorkspaceOut(id=current.id, gym_id=current.gym_id, gym_name=current.gym.name,
                                    gym_logo_url=current.gym.logo_url, role=current.role, permissions=perms,
                                    subscription_status=sub_status, write_allowed=write_allowed,
                                    onboarding_completed=current.gym.onboarding_completed,
                                    currency=current.gym.currency, member_id=member_id,
                                    plan_code=plan.code if plan else None, plan_name=plan.name if plan else None,
                                    features=sorted(plan.feature_flags or []) if plan else [],
                                    is_trainer=is_trainer)
        home = current.role
    elif user.is_platform_admin and not wss:
        home = "admin"
    elif wss:
        home = "select_workspace"
    else:
        home = "no_access"
    return MeOut(user=UserOut.model_validate(user), workspaces=ws_out, active_workspace=active, home=home)


def _token_response(db: Session, user: User, session: UserSession, refresh: str) -> TokenOut:
    access, ttl = create_access_token(user_id=user.id, session_id=session.id, workspace_id=session.workspace_id,
                                      is_platform_admin=user.is_platform_admin)
    return TokenOut(access_token=access, refresh_token=refresh, expires_in=ttl, me=build_me(db, user, session))


def login(db: Session, identifier: str, password: str, *, ip: str, user_agent: str | None) -> TokenOut:
    s = get_settings()
    limiter.hit(f"login:ip:{ip}", s.login_rate_limit_per_minute, 60)
    limiter.hit(f"login:id:{identifier.strip().lower()}", s.login_rate_limit_per_minute, 60)

    user = find_user_by_identifier(db, identifier)
    now = utcnow()
    if user and user.locked_until and user.locked_until > now:
        verify_password(password, None)  # keep timing uniform
        raise Unauthorized("Too many failed attempts. Try again later or reset your password.",
                           code="account_locked")
    if not verify_password(password, user.password_hash if user else None) or not user:
        if user:
            user.failed_login_count += 1
            if user.failed_login_count >= s.max_failed_logins:
                user.locked_until = now + timedelta(minutes=s.lockout_minutes)
                user.failed_login_count = 0
                audit(db, action="auth.locked", entity_type="user", entity_id=user.id, actor_user_id=user.id, ip=ip)
            db.commit()
        raise Unauthorized(GENERIC_LOGIN_ERROR, code="invalid_credentials")
    if not user.is_active:
        raise Unauthorized(GENERIC_LOGIN_ERROR, code="invalid_credentials")

    user.failed_login_count = 0
    user.locked_until = None
    user.last_login_at = now
    wss = active_workspaces(db, user)
    session = UserSession(user_id=user.id, workspace_id=wss[0].id if len(wss) == 1 else None,
                          user_agent=(user_agent or "")[:255], ip_address=ip)
    db.add(session)
    db.flush()
    refresh = _issue_refresh(db, session)
    audit(db, action="auth.login", entity_type="user", entity_id=user.id, actor_user_id=user.id, ip=ip)
    db.commit()
    return _token_response(db, user, session, refresh)


def refresh_tokens(db: Session, raw_refresh: str) -> TokenOut:
    tok = db.scalar(select(RefreshToken).where(RefreshToken.token_hash == hash_token(raw_refresh)).with_for_update())
    if tok is None:
        raise Unauthorized("Invalid refresh token", code="token_invalid")
    session = db.get(UserSession, tok.session_id)
    if tok.used_at is not None:
        # Reuse of a rotated token: assume theft and revoke the whole session.
        if session and session.revoked_at is None:
            session.revoked_at = utcnow()
            audit(db, action="auth.refresh_reuse", entity_type="session", entity_id=session.id,
                  actor_user_id=session.user_id)
            db.commit()
        raise Unauthorized("Session has been revoked", code="session_revoked")
    if tok.expires_at < utcnow() or not session or session.revoked_at is not None:
        raise Unauthorized("Session has expired", code="session_expired")
    user = db.get(User, session.user_id)
    if not user or not user.is_active:
        raise Unauthorized("Account is disabled")
    tok.used_at = utcnow()
    # Drop a workspace selection that is no longer valid.
    if session.workspace_id:
        gu = db.get(GymUser, session.workspace_id)
        if not gu or gu.status != "active" or gu.user_id != user.id:
            session.workspace_id = None
    new_raw = _issue_refresh(db, session)
    db.commit()
    return _token_response(db, user, session, new_raw)


def select_workspace(db: Session, auth: AuthContext, workspace_id: uuid.UUID) -> TokenOut:
    gu = db.get(GymUser, workspace_id)
    if not gu or gu.user_id != auth.user.id or gu.status != "active":
        raise Forbidden("You do not have access to this workspace")
    auth.session.workspace_id = gu.id
    # Rotate refresh token on privilege-context change.
    db.execute(update(RefreshToken).where(RefreshToken.session_id == auth.session.id,
                                          RefreshToken.used_at.is_(None)).values(used_at=utcnow()))
    refresh = _issue_refresh(db, auth.session)
    db.commit()
    return _token_response(db, auth.user, auth.session, refresh)


def logout(db: Session, auth: AuthContext, *, all_sessions: bool = False) -> None:
    now = utcnow()
    if all_sessions:
        db.execute(update(UserSession).where(UserSession.user_id == auth.user.id,
                                             UserSession.revoked_at.is_(None)).values(revoked_at=now))
    else:
        auth.session.revoked_at = now
    audit(db, action="auth.logout_all" if all_sessions else "auth.logout", entity_type="user",
          entity_id=auth.user.id, actor_user_id=auth.user.id)
    db.commit()


def request_password_reset(db: Session, identifier: str, *, ip: str, background=None) -> None:
    """Always succeeds from the caller's perspective so account existence is not revealed."""
    s = get_settings()
    limiter.hit(f"otp:ip:{ip}", s.otp_rate_limit_per_hour * 3, 3600)
    limiter.hit(f"otp:id:{identifier.strip().lower()}", s.otp_rate_limit_per_hour, 3600)
    user = find_user_by_identifier(db, identifier)
    if not user or not user.is_active:
        return
    code = new_numeric_code()
    db.execute(update(PasswordResetCode).where(PasswordResetCode.user_id == user.id,
                                               PasswordResetCode.used_at.is_(None)).values(used_at=utcnow()))
    db.add(PasswordResetCode(user_id=user.id, code_hash=hash_token(code),
                             expires_at=utcnow() + timedelta(minutes=s.password_reset_code_ttl_minutes)))
    db.commit()
    from app.integrations.notifications.messaging import deliver_password_reset_code
    if background is not None:
        background.add_task(deliver_password_reset_code, user, code)
    else:
        deliver_password_reset_code(user, code)


def reset_password(db: Session, identifier: str, code: str, new_password: str, *, ip: str) -> None:
    limiter.hit(f"reset:ip:{ip}", 20, 3600)
    user = find_user_by_identifier(db, identifier)
    invalid = AppError("The code is invalid or has expired", code="invalid_code")
    if not user:
        raise invalid
    rc = db.scalar(select(PasswordResetCode).where(PasswordResetCode.user_id == user.id,
                                                   PasswordResetCode.used_at.is_(None))
                   .order_by(PasswordResetCode.created_at.desc()))
    if not rc or rc.expires_at < utcnow() or rc.attempts >= 5:
        raise invalid
    if rc.code_hash != hash_token(code):
        rc.attempts += 1
        db.commit()
        raise invalid
    rc.used_at = utcnow()
    user.password_hash = hash_password(new_password)
    user.must_change_password = False
    user.failed_login_count = 0
    user.locked_until = None
    db.execute(update(UserSession).where(UserSession.user_id == user.id, UserSession.revoked_at.is_(None))
               .values(revoked_at=utcnow()))
    audit(db, action="auth.password_reset", entity_type="user", entity_id=user.id, actor_user_id=user.id, ip=ip)
    db.commit()


def change_password(db: Session, auth: AuthContext, current: str, new: str) -> None:
    if not verify_password(current, auth.user.password_hash):
        raise AppError("Current password is incorrect", code="invalid_password")
    auth.user.password_hash = hash_password(new)
    auth.user.must_change_password = False
    # Revoke every other session.
    db.execute(update(UserSession).where(UserSession.user_id == auth.user.id, UserSession.id != auth.session.id,
                                         UserSession.revoked_at.is_(None)).values(revoked_at=utcnow()))
    audit(db, action="auth.password_changed", entity_type="user", entity_id=auth.user.id,
          actor_user_id=auth.user.id)
    db.commit()


def admin_reset_user_password(db: Session, *, target_user: User, gym_id: uuid.UUID, actor_user_id: uuid.UUID,
                              new_password: str | None = None, must_change: bool = True) -> dict:
    """Owner (for staff/members) or permitted staff (for members) resets a user's password.

    Existing passwords are never readable (Argon2id one-way hash). All active sessions are revoked.
    """
    import secrets
    from app.schemas.common import _password_ok

    if new_password and new_password.strip():
        pw = new_password.strip()
        try:
            _password_ok(pw)
        except ValueError as exc:
            raise AppError(str(exc), code="weak_password") from exc
    else:
        # Always include letters and digits to satisfy _password_ok.
        pw = f"Fn{secrets.token_urlsafe(6)}9"
    target_user.password_hash = hash_password(pw)
    target_user.must_change_password = must_change
    target_user.failed_login_count = 0
    target_user.locked_until = None
    db.execute(update(UserSession).where(UserSession.user_id == target_user.id, UserSession.revoked_at.is_(None))
               .values(revoked_at=utcnow()))
    audit(db, action="auth.password_reset_by_manager", entity_type="user", entity_id=target_user.id,
          gym_id=gym_id, actor_user_id=actor_user_id, changes={"must_change": must_change})
    db.commit()
    return {
        "login": target_user.phone or target_user.email,
        "temporary_password": pw,
        "must_change_password": must_change,
    }
