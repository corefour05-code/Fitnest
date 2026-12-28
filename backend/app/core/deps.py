"""Authentication, tenant context and authorization dependencies.

The tenant (gym) is *always* derived from the authenticated session's selected workspace,
re-validated against the database on every request. Clients cannot supply gym_id or role.
"""
import uuid
from dataclasses import dataclass, field

import jwt
from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.errors import Forbidden, ReadOnlyWorkspace, Unauthorized
from app.core.security import decode_access_token
from app.database.session import get_db
from app.models import Gym, GymSubscription, GymUser, SaasPlan, StaffPermission, User, UserSession
from app.permissions.catalog import all_permission_codes

bearer = HTTPBearer(auto_error=False)


@dataclass
class AuthContext:
    user: User
    session: UserSession
    workspace_id: uuid.UUID | None


@dataclass
class TenantContext:
    user: User
    gym_user: GymUser
    gym: Gym
    role: str
    permissions: set[str] = field(default_factory=set)
    subscription_status: str | None = None
    write_allowed: bool = True
    # Fitnest plan entitlements (see app.core.entitlements)
    plan_code: str | None = None
    plan_name: str | None = None
    features: frozenset[str] = frozenset()
    quotas: dict = field(default_factory=dict)

    @property
    def gym_id(self) -> uuid.UUID:
        return self.gym.id

    def has(self, perm: str) -> bool:
        return self.role == "owner" or perm in self.permissions


def get_auth(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer),
             db: Session = Depends(get_db)) -> AuthContext:
    if not creds or creds.scheme.lower() != "bearer":
        raise Unauthorized("Authentication required")
    try:
        payload = decode_access_token(creds.credentials)
        user_id = uuid.UUID(payload["sub"])
        session_id = uuid.UUID(payload["sid"])
    except (jwt.PyJWTError, KeyError, ValueError):
        raise Unauthorized("Invalid or expired token", code="token_invalid")
    # One round trip for session + user (each query costs network latency to the database).
    row = db.execute(select(UserSession, User).join(User, User.id == UserSession.user_id)
                     .where(UserSession.id == session_id)).first()
    session, user = row if row else (None, None)
    if not session or session.revoked_at is not None or session.user_id != user_id:
        raise Unauthorized("Session is no longer valid", code="session_revoked")
    if not user or not user.is_active:
        raise Unauthorized("Account is disabled")
    request.state.user_id = user.id
    return AuthContext(user=user, session=session, workspace_id=session.workspace_id)


def get_platform_admin(auth: AuthContext = Depends(get_auth)) -> User:
    if not auth.user.is_platform_admin:
        raise Forbidden("Platform administrator access required")
    return auth.user


_UNSET = object()


def resolve_write_policy(db: Session, gym: Gym, sub=_UNSET) -> tuple[str | None, bool]:
    """Returns (subscription_status, write_allowed) according to platform suspension policy."""
    from app.services.saas_service import effective_saas_status, get_platform_setting

    if sub is _UNSET:
        sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == gym.id))
    status = effective_saas_status(sub) if sub else None
    if gym.status == "suspended":
        return status, False
    if status in ("suspended", "expired", "cancelled", "incomplete"):
        policy = get_platform_setting(db, "suspension_policy")
        return status, policy == "full_access"
    return status, True


def get_tenant(auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> TenantContext:
    if not auth.workspace_id:
        raise Forbidden("Select a workspace to continue", code="workspace_required")
    # One round trip for workspace + gym + Fitnest subscription + plan.
    row = db.execute(select(GymUser, Gym, GymSubscription, SaasPlan)
                     .join(Gym, Gym.id == GymUser.gym_id)
                     .outerjoin(GymSubscription, GymSubscription.gym_id == Gym.id)
                     .outerjoin(SaasPlan, SaasPlan.id == GymSubscription.plan_id)
                     .where(GymUser.id == auth.workspace_id)).first()
    gu, gym, sub, plan = row if row else (None, None, None, None)
    if not gu or gu.user_id != auth.user.id or gu.status != "active":
        raise Forbidden("You no longer have access to this workspace", code="workspace_revoked")
    if gu.role == "owner":
        perms = all_permission_codes()
    elif gu.role == "staff":
        perms = set(db.scalars(select(StaffPermission.permission_code)
                               .where(StaffPermission.gym_user_id == gu.id)))
    else:
        perms = set()
    if gym.status == "suspended" and gu.role != "owner":
        raise Forbidden("This gym's account is suspended", code="gym_suspended")
    sub_status, write_allowed = resolve_write_policy(db, gym, sub)
    return TenantContext(user=auth.user, gym_user=gu, gym=gym, role=gu.role, permissions=perms,
                         subscription_status=sub_status, write_allowed=write_allowed,
                         plan_code=plan.code if plan else None, plan_name=plan.name if plan else None,
                         features=frozenset(plan.feature_flags or []) if plan else frozenset(),
                         quotas=dict(plan.quotas or {}) if plan else {})


def require_roles(*roles: str):
    def dep(ctx: TenantContext = Depends(get_tenant)) -> TenantContext:
        if ctx.role not in roles:
            raise Forbidden("You do not have access to this area")
        return ctx
    return dep


def require_perm(perm: str, *, write: bool = False):
    """Owner always passes; staff need the explicit grant; members never pass."""
    def dep(ctx: TenantContext = Depends(get_tenant)) -> TenantContext:
        if ctx.role == "member" or not ctx.has(perm):
            raise Forbidden("You do not have permission to perform this action", code="permission_denied",
                            details={"permission": perm})
        if write and not ctx.write_allowed:
            raise ReadOnlyWorkspace("Your Fitnest subscription is inactive. The workspace is read-only.")
        return ctx
    return dep


def require_owner(*, write: bool = False):
    def dep(ctx: TenantContext = Depends(get_tenant)) -> TenantContext:
        if ctx.role != "owner":
            raise Forbidden("Only the gym owner can perform this action")
        if write and not ctx.write_allowed:
            raise ReadOnlyWorkspace("Your Fitnest subscription is inactive. The workspace is read-only.")
        return ctx
    return dep


def require_member():
    def dep(ctx: TenantContext = Depends(get_tenant)) -> TenantContext:
        if ctx.role != "member":
            raise Forbidden("This area is only available to members")
        return ctx
    return dep


def client_ip(request: Request) -> str:
    fwd = request.headers.get("x-forwarded-for")
    return (fwd.split(",")[0].strip() if fwd else (request.client.host if request.client else "unknown"))
