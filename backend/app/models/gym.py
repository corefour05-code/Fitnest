"""Gym-owned operational data. Every table carries gym_id."""
import uuid
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (Boolean, CheckConstraint, Date, ForeignKey, Index, Integer, String, Text,
                        UniqueConstraint, Uuid)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.models.base import Base, IdMixin, JSONType, Money, TenantMixin, TimestampMixin, UTCDateTime


# ---------------------------------------------------------------- members & memberships
class GymMember(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "gym_members"
    __table_args__ = (
        UniqueConstraint("gym_id", "phone", name="gym_member_phone"),
        UniqueConstraint("gym_id", "member_code", name="gym_member_code"),
        Index("ix_gym_members_gym_name", "gym_id", "full_name"),
    )

    gym_user_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"), unique=True)
    member_code: Mapped[str] = mapped_column(String(20))
    full_name: Mapped[str] = mapped_column(String(120))
    phone: Mapped[str] = mapped_column(String(20))
    email: Mapped[str | None] = mapped_column(String(254))
    gender: Mapped[str | None] = mapped_column(String(12))
    date_of_birth: Mapped[date | None] = mapped_column(Date)
    address: Mapped[str | None] = mapped_column(String(255))
    emergency_contact_name: Mapped[str | None] = mapped_column(String(120))
    emergency_contact_phone: Mapped[str | None] = mapped_column(String(20))
    joined_on: Mapped[date] = mapped_column(Date)
    notes: Mapped[str | None] = mapped_column(Text)
    is_archived: Mapped[bool] = mapped_column(Boolean, default=False)
    trainer_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"), index=True)
    # Denormalised from member_subscriptions by membership_service.refresh_member_status (+ nightly job)
    membership_status: Mapped[str] = mapped_column(String(10), default="none", index=True)
    membership_end_date: Mapped[date | None] = mapped_column(Date)


class MembershipPlan(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "membership_plans"
    __table_args__ = (CheckConstraint("duration_days > 0", name="duration_positive"),
                      CheckConstraint("price >= 0", name="price_non_negative"))

    name: Mapped[str] = mapped_column(String(80))
    plan_type: Mapped[str] = mapped_column(String(15))  # monthly|quarterly|half_yearly|annual|custom
    duration_days: Mapped[int] = mapped_column(Integer)
    price: Mapped[Decimal] = mapped_column(Money)
    description: Mapped[str | None] = mapped_column(Text)
    benefits: Mapped[list] = mapped_column(JSONType, default=list)
    access_restrictions: Mapped[str | None] = mapped_column(String(255))
    # Personal training plan: includes gym access plus a dedicated trainer (member.trainer_id).
    is_personal_training: Mapped[bool] = mapped_column(Boolean, default=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)


class MemberSubscription(IdMixin, TenantMixin, TimestampMixin, Base):
    """A purchased membership. Plan terms are snapshotted so later plan edits never alter it."""
    __tablename__ = "member_subscriptions"
    __table_args__ = (
        CheckConstraint("end_date >= start_date", name="dates_ordered"),
        CheckConstraint("discount >= 0 AND discount <= price", name="discount_valid"),
        Index("ix_member_subs_gym_end", "gym_id", "end_date"),
    )

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id", ondelete="RESTRICT"),
                                                 index=True)
    plan_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("membership_plans.id"))
    plan_name: Mapped[str] = mapped_column(String(80))
    duration_days: Mapped[int] = mapped_column(Integer)
    price: Mapped[Decimal] = mapped_column(Money)
    discount: Mapped[Decimal] = mapped_column(Money, default=Decimal("0"))
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date] = mapped_column(Date)
    # active | frozen | cancelled | expired  (expired is also derived when end_date < today)
    status: Mapped[str] = mapped_column(String(10), default="active")
    kind: Mapped[str] = mapped_column(String(10), default="new")  # new | renewal | change
    frozen_on: Mapped[date | None] = mapped_column(Date)
    freeze_reason: Mapped[str | None] = mapped_column(String(255))
    total_frozen_days: Mapped[int] = mapped_column(Integer, default=0)
    extended_days: Mapped[int] = mapped_column(Integer, default=0)
    cancelled_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    cancel_reason: Mapped[str | None] = mapped_column(String(255))
    previous_subscription_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("member_subscriptions.id"))
    created_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))

    member: Mapped[GymMember] = relationship()


# ---------------------------------------------------------------- payments
class Payment(IdMixin, TenantMixin, TimestampMixin, Base):
    """Money received from a member. Completed payments are never deleted — only reversed."""
    __tablename__ = "payments"
    __table_args__ = (
        CheckConstraint("amount > 0", name="amount_positive"),
        CheckConstraint("method IN ('cash','upi','card','bank_transfer','online')", name="method_valid"),
        CheckConstraint("status IN ('pending','completed','failed','reversed')", name="status_valid"),
        UniqueConstraint("gym_id", "receipt_no", name="gym_receipt_no"),
        Index("ix_payments_gym_paid_at", "gym_id", "paid_at"),
    )

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id", ondelete="RESTRICT"),
                                                 index=True)
    subscription_id: Mapped[uuid.UUID | None] = mapped_column(
        Uuid, ForeignKey("member_subscriptions.id", ondelete="RESTRICT"), index=True)
    amount: Mapped[Decimal] = mapped_column(Money)
    method: Mapped[str] = mapped_column(String(15))
    status: Mapped[str] = mapped_column(String(10), default="completed")
    reference: Mapped[str | None] = mapped_column(String(100))
    receipt_no: Mapped[str | None] = mapped_column(String(30))
    paid_at: Mapped[datetime] = mapped_column(UTCDateTime)
    notes: Mapped[str | None] = mapped_column(String(255))
    recorded_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    reversed_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    reversed_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    reversal_reason: Mapped[str | None] = mapped_column(String(255))

    member: Mapped[GymMember] = relationship()


class PaymentTransaction(IdMixin, TenantMixin, TimestampMixin, Base):
    """An online gateway attempt for a member payment. Becomes a Payment only on verified capture."""
    __tablename__ = "payment_transactions"

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id"))
    subscription_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("member_subscriptions.id"))
    payment_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("payments.id"))
    provider: Mapped[str] = mapped_column(String(20))
    provider_order_id: Mapped[str] = mapped_column(String(100), unique=True)
    provider_payment_id: Mapped[str | None] = mapped_column(String(100))
    amount: Mapped[Decimal] = mapped_column(Money)
    currency: Mapped[str] = mapped_column(String(3), default="INR")
    status: Mapped[str] = mapped_column(String(12), default="created")  # created | captured | failed
    failure_reason: Mapped[str | None] = mapped_column(String(255))


class Refund(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "refunds"
    __table_args__ = (CheckConstraint("amount > 0", name="amount_positive"),)

    payment_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("payments.id", ondelete="RESTRICT"), index=True)
    amount: Mapped[Decimal] = mapped_column(Money)
    method: Mapped[str] = mapped_column(String(15))
    reason: Mapped[str] = mapped_column(String(255))
    reference: Mapped[str | None] = mapped_column(String(100))
    refunded_at: Mapped[datetime] = mapped_column(UTCDateTime)
    recorded_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))


# ---------------------------------------------------------------- attendance
class Attendance(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "attendance"
    __table_args__ = (Index("ix_attendance_gym_checkin", "gym_id", "check_in_at"),)

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id", ondelete="RESTRICT"),
                                                 index=True)
    check_in_at: Mapped[datetime] = mapped_column(UTCDateTime)
    check_out_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    source: Mapped[str] = mapped_column(String(10), default="staff")  # staff | manual | qr | self | face
    recorded_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    corrected_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    correction_reason: Mapped[str | None] = mapped_column(String(255))
    is_voided: Mapped[bool] = mapped_column(Boolean, default=False)

    member: Mapped[GymMember] = relationship()


class MemberFaceTemplate(IdMixin, TenantMixin, TimestampMixin, Base):
    """Encrypted numeric face embedding for on-device kiosk check-in.

    Stores only the vector (never raw photos) with explicit consent timestamp for DPDP compliance.
    Deleting this row permanently erases the member's biometric template.
    """
    __tablename__ = "member_face_templates"
    __table_args__ = (UniqueConstraint("gym_id", "member_id", name="gym_member_face_template"),)

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id", ondelete="CASCADE"),
                                                 index=True)
    embedding_encrypted: Mapped[str] = mapped_column(Text)
    model_version: Mapped[str] = mapped_column(String(40), default="mobilefacenet_v1")
    sample_count: Mapped[int] = mapped_column(Integer, default=1)
    consent_at: Mapped[datetime] = mapped_column(UTCDateTime)
    enrolled_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))

    member: Mapped[GymMember] = relationship()


# ---------------------------------------------------------------- staff
class StaffProfile(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "staff_profiles"

    gym_user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_users.id", ondelete="RESTRICT"),
                                                   unique=True)
    job_title: Mapped[str] = mapped_column(String(60))  # trainer, front desk, manager ...
    monthly_salary: Mapped[Decimal] = mapped_column(Money, default=Decimal("0"))
    joined_on: Mapped[date] = mapped_column(Date)
    employment_status: Mapped[str] = mapped_column(String(12), default="active")  # active|on_leave|exited
    address: Mapped[str | None] = mapped_column(String(255))
    emergency_contact: Mapped[str | None] = mapped_column(String(120))
    notes: Mapped[str | None] = mapped_column(Text)

    gym_user: Mapped["GymUser"] = relationship()  # noqa: F821


class StaffAttendance(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "staff_attendance"
    __table_args__ = (UniqueConstraint("staff_id", "work_date", name="staff_day"),)

    staff_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("staff_profiles.id", ondelete="RESTRICT"))
    work_date: Mapped[date] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(10))  # present | absent | half_day | leave
    check_in_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    check_out_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    notes: Mapped[str | None] = mapped_column(String(255))


class StaffLeave(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "staff_leaves"
    __table_args__ = (CheckConstraint("end_date >= start_date", name="dates_ordered"),)

    staff_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("staff_profiles.id", ondelete="RESTRICT"))
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date] = mapped_column(Date)
    leave_type: Mapped[str] = mapped_column(String(20))  # casual | sick | unpaid | other
    reason: Mapped[str | None] = mapped_column(String(255))
    status: Mapped[str] = mapped_column(String(10), default="pending")  # pending | approved | rejected
    decided_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))


class Payroll(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "payroll"
    __table_args__ = (UniqueConstraint("staff_id", "period_month", name="staff_period"),)

    staff_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("staff_profiles.id", ondelete="RESTRICT"))
    period_month: Mapped[str] = mapped_column(String(7))  # YYYY-MM
    base_salary: Mapped[Decimal] = mapped_column(Money)
    incentives: Mapped[Decimal] = mapped_column(Money, default=Decimal("0"))
    deductions: Mapped[Decimal] = mapped_column(Money, default=Decimal("0"))
    net_amount: Mapped[Decimal] = mapped_column(Money)
    status: Mapped[str] = mapped_column(String(10), default="pending")  # pending | paid
    paid_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    payment_method: Mapped[str | None] = mapped_column(String(15))
    notes: Mapped[str | None] = mapped_column(String(255))


# ---------------------------------------------------------------- enquiries
class Enquiry(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "enquiries"
    __table_args__ = (
        CheckConstraint("status IN ('new','contacted','follow_up','converted','not_interested')",
                        name="status_valid"),
        Index("ix_enquiries_gym_followup", "gym_id", "follow_up_date"),
    )

    full_name: Mapped[str] = mapped_column(String(120))
    phone: Mapped[str] = mapped_column(String(20))
    email: Mapped[str | None] = mapped_column(String(254))
    enquiry_date: Mapped[date] = mapped_column(Date)
    source: Mapped[str] = mapped_column(String(20), default="walk_in")
    interested_plan_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("membership_plans.id"))
    assigned_to: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    follow_up_date: Mapped[date | None] = mapped_column(Date)
    notes: Mapped[str | None] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(15), default="new")
    converted_member_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_members.id"))
    converted_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class EnquiryFollowup(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "enquiry_followups"

    enquiry_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("enquiries.id", ondelete="CASCADE"), index=True)
    note: Mapped[str] = mapped_column(Text)
    outcome_status: Mapped[str | None] = mapped_column(String(15))
    next_follow_up_date: Mapped[date | None] = mapped_column(Date)
    created_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))


# ---------------------------------------------------------------- workouts
class WorkoutPlan(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "workout_plans"

    name: Mapped[str] = mapped_column(String(100))
    goal: Mapped[str | None] = mapped_column(String(100))
    level: Mapped[str | None] = mapped_column(String(20))  # beginner | intermediate | advanced
    description: Mapped[str | None] = mapped_column(Text)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))

    exercises: Mapped[list["WorkoutExercise"]] = relationship(
        cascade="all, delete-orphan", order_by="(WorkoutExercise.day_of_week, WorkoutExercise.position)")


class WorkoutExercise(IdMixin, TenantMixin, Base):
    __tablename__ = "workout_exercises"
    __table_args__ = (CheckConstraint("day_of_week BETWEEN 1 AND 7", name="dow_valid"),)

    plan_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("workout_plans.id", ondelete="CASCADE"), index=True)
    day_of_week: Mapped[int] = mapped_column(Integer)  # 1 = Monday
    position: Mapped[int] = mapped_column(Integer, default=0)
    name: Mapped[str] = mapped_column(String(100))
    sets: Mapped[int | None] = mapped_column(Integer)
    reps: Mapped[str | None] = mapped_column(String(20))  # "8-12"
    duration_minutes: Mapped[int | None] = mapped_column(Integer)
    rest_seconds: Mapped[int | None] = mapped_column(Integer)
    instructions: Mapped[str | None] = mapped_column(Text)


class MemberWorkoutAssignment(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "member_workout_assignments"

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id", ondelete="RESTRICT"),
                                                 index=True)
    plan_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("workout_plans.id", ondelete="RESTRICT"))
    trainer_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date | None] = mapped_column(Date)
    trainer_notes: Mapped[str | None] = mapped_column(Text)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)

    plan: Mapped[WorkoutPlan] = relationship()


class PtSession(IdMixin, TenantMixin, TimestampMixin, Base):
    """A trainer's workout for a personal-training client on a given day ("today's workout")."""
    __tablename__ = "pt_sessions"

    member_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_members.id", ondelete="RESTRICT"),
                                                 index=True)
    trainer_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    session_date: Mapped[date] = mapped_column(Date)
    title: Mapped[str] = mapped_column(String(120))
    workout: Mapped[str] = mapped_column(Text)  # exercises, sets, reps: free text written by the trainer
    notes: Mapped[str | None] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(10), default="planned")  # planned | done | missed
    member_feedback: Mapped[str | None] = mapped_column(String(500))


# ---------------------------------------------------------------- expenses
class Expense(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "expenses"
    __table_args__ = (CheckConstraint("amount > 0", name="amount_positive"),
                      Index("ix_expenses_gym_date", "gym_id", "expense_date"))

    category: Mapped[str] = mapped_column(String(40))  # rent, salaries, utilities, equipment, ...
    amount: Mapped[Decimal] = mapped_column(Money)
    expense_date: Mapped[date] = mapped_column(Date)
    description: Mapped[str | None] = mapped_column(String(255))
    payment_method: Mapped[str] = mapped_column(String(15))
    attachment_url: Mapped[str | None] = mapped_column(String(500))
    recorded_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))
    is_voided: Mapped[bool] = mapped_column(Boolean, default=False)
    void_reason: Mapped[str | None] = mapped_column(String(255))


# ---------------------------------------------------------------- notifications
class Notification(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "notifications"
    __table_args__ = (
        # Dedupe key makes scheduled reminders idempotent: the same reminder is never stored twice.
        UniqueConstraint("recipient_id", "dedupe_key", name="recipient_dedupe"),
        Index("ix_notifications_recipient_created", "recipient_id", "created_at"),
    )

    recipient_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_users.id", ondelete="CASCADE"))
    category: Mapped[str] = mapped_column(String(30))
    title: Mapped[str] = mapped_column(String(140))
    body: Mapped[str] = mapped_column(String(500))
    data: Mapped[dict] = mapped_column(JSONType, default=dict)
    dedupe_key: Mapped[str | None] = mapped_column(String(150))
    read_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    push_status: Mapped[str] = mapped_column(String(15), default="not_sent")  # not_sent|sent|failed|disabled


class NotificationPreference(IdMixin, TenantMixin, Base):
    __tablename__ = "notification_preferences"
    __table_args__ = (UniqueConstraint("gym_user_id", "category", name="user_category"),)

    gym_user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gym_users.id", ondelete="CASCADE"))
    category: Mapped[str] = mapped_column(String(30))
    push_enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    in_app_enabled: Mapped[bool] = mapped_column(Boolean, default=True)


class DeviceToken(IdMixin, TimestampMixin, Base):
    __tablename__ = "device_tokens"

    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token: Mapped[str] = mapped_column(String(300), unique=True)
    platform: Mapped[str] = mapped_column(String(10))  # android | ios | web


class Announcement(IdMixin, TenantMixin, TimestampMixin, Base):
    __tablename__ = "announcements"

    title: Mapped[str] = mapped_column(String(140))
    body: Mapped[str] = mapped_column(Text)
    audience: Mapped[str] = mapped_column(String(10), default="members")  # members | staff | all
    created_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gym_users.id"))


# ---------------------------------------------------------------- audit & support
class AuditLog(IdMixin, Base):
    __tablename__ = "audit_logs"
    __table_args__ = (Index("ix_audit_logs_gym_created", "gym_id", "created_at"),)

    gym_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gyms.id"), index=True)
    actor_user_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("users.id"))
    action: Mapped[str] = mapped_column(String(60))
    entity_type: Mapped[str] = mapped_column(String(40))
    entity_id: Mapped[str | None] = mapped_column(String(40))
    changes: Mapped[dict] = mapped_column(JSONType, default=dict)
    ip_address: Mapped[str | None] = mapped_column(String(64))
    created_at: Mapped[datetime] = mapped_column(UTCDateTime)


class SupportRequest(IdMixin, TimestampMixin, Base):
    __tablename__ = "support_requests"

    gym_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("gyms.id"), index=True)
    created_by: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("users.id"))
    subject: Mapped[str] = mapped_column(String(160))
    message: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(12), default="open")  # open | in_progress | resolved
    admin_response: Mapped[str | None] = mapped_column(Text)


class ContactMessage(IdMixin, TimestampMixin, Base):
    """Messages from the public website contact form."""
    __tablename__ = "contact_messages"

    full_name: Mapped[str] = mapped_column(String(120))
    email: Mapped[str] = mapped_column(String(254))
    phone: Mapped[str | None] = mapped_column(String(20))
    gym_name: Mapped[str | None] = mapped_column(String(120))
    message: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(12), default="new")


class PlatformAnnouncement(IdMixin, TimestampMixin, Base):
    """Announcements from the Fitnest team to gym owners."""
    __tablename__ = "platform_announcements"

    title: Mapped[str] = mapped_column(String(140))
    body: Mapped[str] = mapped_column(Text)
    is_published: Mapped[bool] = mapped_column(Boolean, default=True)
