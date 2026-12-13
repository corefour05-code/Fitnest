import uuid
from datetime import datetime

from sqlalchemy import Boolean, CheckConstraint, ForeignKey, Integer, String, UniqueConstraint, Uuid
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.models.base import Base, IdMixin, JSONType, TimestampMixin, UTCDateTime


class User(IdMixin, TimestampMixin, Base):
    """A person. A user may hold several workspaces (gym_users) across gyms and roles."""
    __tablename__ = "users"
    __table_args__ = (CheckConstraint("email IS NOT NULL OR phone IS NOT NULL", name="email_or_phone"),)

    full_name: Mapped[str] = mapped_column(String(120))
    email: Mapped[str | None] = mapped_column(String(254), unique=True, index=True)
    phone: Mapped[str | None] = mapped_column(String(20), unique=True, index=True)
    password_hash: Mapped[str | None] = mapped_column(String(255))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    is_platform_admin: Mapped[bool] = mapped_column(Boolean, default=False)
    must_change_password: Mapped[bool] = mapped_column(Boolean, default=False)
    failed_login_count: Mapped[int] = mapped_column(Integer, default=0)
    locked_until: Mapped[datetime | None] = mapped_column(UTCDateTime)
    last_login_at: Mapped[datetime | None] = mapped_column(UTCDateTime)

    workspaces: Mapped[list["GymUser"]] = relationship(back_populates="user", foreign_keys="GymUser.user_id")


class UserSession(IdMixin, TimestampMixin, Base):
    __tablename__ = "user_sessions"

    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("users.id", ondelete="CASCADE"), index=True)
    workspace_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id", ondelete="SET NULL"))
    user_agent: Mapped[str | None] = mapped_column(String(255))
    ip_address: Mapped[str | None] = mapped_column(String(64))
    revoked_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class RefreshToken(IdMixin, TimestampMixin, Base):
    """Opaque rotating refresh tokens. Reuse of a consumed token revokes the whole session."""
    __tablename__ = "refresh_tokens"

    session_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("user_sessions.id", ondelete="CASCADE"),
                                                  index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    used_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class PasswordResetCode(IdMixin, TimestampMixin, Base):
    __tablename__ = "password_reset_codes"

    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("users.id", ondelete="CASCADE"), index=True)
    code_hash: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    used_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class Gym(IdMixin, TimestampMixin, Base):
    __tablename__ = "gyms"

    name: Mapped[str] = mapped_column(String(120))
    slug: Mapped[str] = mapped_column(String(140), unique=True)
    owner_name: Mapped[str] = mapped_column(String(120))
    email: Mapped[str] = mapped_column(String(254))
    phone: Mapped[str] = mapped_column(String(20))
    address: Mapped[str | None] = mapped_column(String(255))
    city: Mapped[str | None] = mapped_column(String(80))
    state: Mapped[str | None] = mapped_column(String(80))
    country: Mapped[str] = mapped_column(String(80), default="India")
    postal_code: Mapped[str | None] = mapped_column(String(20))
    logo_url: Mapped[str | None] = mapped_column(String(500))
    tax_id: Mapped[str | None] = mapped_column(String(40))  # e.g. GSTIN
    timezone: Mapped[str] = mapped_column(String(64), default="Asia/Kolkata")
    currency: Mapped[str] = mapped_column(String(3), default="INR")
    # active | suspended (suspended by platform admin; distinct from subscription status)
    status: Mapped[str] = mapped_column(String(20), default="active")
    onboarding_completed: Mapped[bool] = mapped_column(Boolean, default=False)
    settings: Mapped[dict] = mapped_column(JSONType, default=dict)


class GymUser(IdMixin, TimestampMixin, Base):
    """A workspace: one user's role inside one gym. Role is never accepted from clients."""
    __tablename__ = "gym_users"
    __table_args__ = (
        UniqueConstraint("gym_id", "user_id", "role", name="gym_user_role"),
        CheckConstraint("role IN ('owner','staff','member')", name="role_valid"),
    )

    gym_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gyms.id", ondelete="RESTRICT"), index=True)
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("users.id", ondelete="RESTRICT"), index=True)
    role: Mapped[str] = mapped_column(String(10))
    status: Mapped[str] = mapped_column(String(12), default="active")  # active | disabled

    user: Mapped[User] = relationship(back_populates="workspaces", foreign_keys=[user_id])
    gym: Mapped[Gym] = relationship()
    permissions: Mapped[list["StaffPermission"]] = relationship(cascade="all, delete-orphan")


class Permission(Base):
    """Catalogue of permission codes (seeded from app.permissions.catalog)."""
    __tablename__ = "permissions"

    code: Mapped[str] = mapped_column(String(60), primary_key=True)
    description: Mapped[str] = mapped_column(String(255))
    category: Mapped[str] = mapped_column(String(40))


class StaffPermission(Base):
    """Permissions granted to a specific staff workspace by the owner."""
    __tablename__ = "staff_permissions"

    gym_user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_users.id", ondelete="CASCADE"),
                                                   primary_key=True)
    permission_code: Mapped[str] = mapped_column(String(60), ForeignKey("permissions.code"), primary_key=True)


class GymCounter(Base):
    """Per-gym sequential counters (receipt numbers, member codes)."""
    __tablename__ = "gym_counters"

    gym_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gyms.id", ondelete="CASCADE"), primary_key=True)
    name: Mapped[str] = mapped_column(String(30), primary_key=True)
    value: Mapped[int] = mapped_column(Integer, default=0)
