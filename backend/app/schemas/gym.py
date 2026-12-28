"""Request/response schemas for gym-scoped modules. gym_id is never accepted as input."""
from typing import Literal

from pydantic import model_validator

from app.schemas.common import *  # noqa: F403

PayMethod = Literal["cash", "upi", "card", "bank_transfer"]
PayMethodAny = Literal["cash", "upi", "card", "bank_transfer", "online"]


# ---------------------------------------------------------------- gym profile
class GymOut(ORM):
    id: uuid.UUID
    name: str
    owner_name: str
    email: str
    phone: str
    address: str | None
    city: str | None
    state: str | None
    country: str
    postal_code: str | None
    logo_url: str | None
    tax_id: str | None
    timezone: str
    currency: str
    status: str
    onboarding_completed: bool
    settings: dict


class GymUpdate(BaseModel):
    name: Name | None = None
    email: EmailStr | None = None
    phone: Phone | None = None
    address: str | None = Field(None, max_length=255)
    city: str | None = Field(None, max_length=80)
    state: str | None = Field(None, max_length=80)
    country: str | None = Field(None, max_length=80)
    postal_code: str | None = Field(None, max_length=20)
    tax_id: str | None = Field(None, max_length=40)
    timezone: str | None = Field(None, max_length=64)


class GymSettingsUpdate(BaseModel):
    allow_checkin_without_active_membership: bool | None = None
    expiry_reminder_days: list[int] | None = Field(None, max_length=5)
    payment_reminders_enabled: bool | None = None
    receipt_footer: str | None = Field(None, max_length=200)


# ---------------------------------------------------------------- membership plans
class PlanIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    plan_type: Literal["monthly", "quarterly", "half_yearly", "annual", "custom"]
    duration_days: int = Field(gt=0, le=3660)
    price: NonNegMoney
    description: str | None = Field(None, max_length=2000)
    benefits: list[str] = Field(default_factory=list, max_length=30)
    access_restrictions: str | None = Field(None, max_length=255)
    is_personal_training: bool = False
    is_active: bool = True


class PlanUpdate(BaseModel):
    name: str | None = Field(None, min_length=1, max_length=80)
    duration_days: int | None = Field(None, gt=0, le=3660)
    price: NonNegMoney | None = None
    description: str | None = Field(None, max_length=2000)
    benefits: list[str] | None = Field(None, max_length=30)
    access_restrictions: str | None = Field(None, max_length=255)
    is_personal_training: bool | None = None
    is_active: bool | None = None


class PlanOut(ORM):
    id: uuid.UUID
    name: str
    plan_type: str
    duration_days: int
    price: Decimal
    description: str | None
    benefits: list
    access_restrictions: str | None
    is_personal_training: bool = False
    is_active: bool
    active_subscriptions: int = 0


# ---------------------------------------------------------------- members
class MemberIn(BaseModel):
    full_name: Name
    phone: Phone
    email: EmailStr | None = None
    gender: Literal["male", "female", "other"] | None = None
    date_of_birth: date | None = None
    address: str | None = Field(None, max_length=255)
    emergency_contact_name: str | None = Field(None, max_length=120)
    emergency_contact_phone: Phone | None = None
    joined_on: date | None = None
    notes: str | None = Field(None, max_length=2000)
    trainer_id: uuid.UUID | None = None
    create_login: bool = True
    # Optional first membership in the same step
    plan_id: uuid.UUID | None = None
    start_date: date | None = None
    discount: NonNegMoney = Decimal("0")
    initial_payment: NonNegMoney | None = None
    payment_method: PayMethod | None = None
    payment_reference: str | None = Field(None, max_length=100)

    @model_validator(mode="after")
    def _payment_ref(self):
        if self.initial_payment and self.initial_payment > 0 and self.payment_method in ("upi", "bank_transfer", "card") \
                and not self.payment_reference:
            raise ValueError("A transaction reference is required for UPI, card and bank transfers")
        return self


class MemberUpdate(BaseModel):
    full_name: Name | None = None
    phone: Phone | None = None
    email: EmailStr | None = None
    gender: Literal["male", "female", "other"] | None = None
    date_of_birth: date | None = None
    address: str | None = Field(None, max_length=255)
    emergency_contact_name: str | None = Field(None, max_length=120)
    emergency_contact_phone: Phone | None = None
    notes: str | None = Field(None, max_length=2000)
    trainer_id: uuid.UUID | None = None


class MemberOut(ORM):
    id: uuid.UUID
    member_code: str
    full_name: str
    phone: str
    email: str | None
    gender: str | None
    date_of_birth: date | None
    address: str | None
    emergency_contact_name: str | None
    emergency_contact_phone: str | None
    joined_on: date
    notes: str | None
    is_archived: bool
    trainer_id: uuid.UUID | None
    membership_status: str
    membership_end_date: date | None
    has_login: bool = False
    created_at: datetime


class MemberCreatedOut(BaseModel):
    member: MemberOut
    subscription_id: uuid.UUID | None = None
    payment_id: uuid.UUID | None = None
    # Shown once to staff so it can be shared with the member; never stored in plaintext.
    temporary_password: str | None = None
    login_linked_existing_account: bool = False


# ---------------------------------------------------------------- subscriptions
class SubscriptionIn(BaseModel):
    plan_id: uuid.UUID
    start_date: date | None = None  # default: today, or the day after the current membership ends
    discount: NonNegMoney = Decimal("0")
    # Optional payment collected in the same step (renewal / plan change at the desk)
    payment_amount: NonNegMoney | None = None
    payment_method: PayMethod | None = None
    payment_reference: str | None = Field(None, max_length=100)

    @model_validator(mode="after")
    def _payment(self):
        if self.payment_amount and self.payment_amount > 0:
            if not self.payment_method:
                raise ValueError("Choose how the member paid")
            if self.payment_method in ("upi", "bank_transfer", "card") and not self.payment_reference:
                raise ValueError("A transaction reference is required for UPI, card and bank transfers")
        return self


class ChangePlanIn(SubscriptionIn):
    reason: str = Field("Plan change", max_length=255)


class ReasonIn(BaseModel):
    reason: str = Field(min_length=2, max_length=255)


class ExtendIn(BaseModel):
    days: int = Field(gt=0, le=365)
    reason: str = Field(min_length=2, max_length=255)


class SubscriptionOut(ORM):
    id: uuid.UUID
    member_id: uuid.UUID
    plan_id: uuid.UUID | None
    plan_name: str
    duration_days: int
    price: Decimal
    discount: Decimal
    start_date: date
    end_date: date
    status: str
    effective_status: str = ""
    kind: str
    frozen_on: date | None
    freeze_reason: str | None
    total_frozen_days: int
    extended_days: int
    cancel_reason: str | None
    amount_paid: Decimal = Decimal("0")
    balance_due: Decimal = Decimal("0")
    created_at: datetime


# ---------------------------------------------------------------- payments
class PaymentIn(BaseModel):
    member_id: uuid.UUID
    subscription_id: uuid.UUID | None = None
    amount: PositiveMoney
    method: PayMethod
    reference: str | None = Field(None, max_length=100)
    paid_at: datetime | None = None
    notes: str | None = Field(None, max_length=255)

    @model_validator(mode="after")
    def _ref(self):
        if self.method in ("upi", "bank_transfer", "card") and not self.reference:
            raise ValueError("A transaction reference is required for UPI, card and bank transfers")
        return self


class RefundIn(BaseModel):
    amount: PositiveMoney
    method: PayMethodAny
    reason: str = Field(min_length=2, max_length=255)
    reference: str | None = Field(None, max_length=100)


class RefundOut(ORM):
    id: uuid.UUID
    payment_id: uuid.UUID
    amount: Decimal
    method: str
    reason: str
    reference: str | None
    refunded_at: datetime


class PaymentOut(ORM):
    id: uuid.UUID
    member_id: uuid.UUID
    member_name: str = ""
    member_code: str = ""
    member_phone: str = ""
    subscription_id: uuid.UUID | None
    amount: Decimal
    method: str
    status: str
    reference: str | None
    receipt_no: str | None
    paid_at: datetime
    notes: str | None
    reversal_reason: str | None
    reversed_at: datetime | None
    refunded_amount: Decimal = Decimal("0")


class OnlinePaymentIn(BaseModel):
    subscription_id: uuid.UUID
    amount: PositiveMoney | None = None  # default: full balance


class OutstandingOut(BaseModel):
    subscription_id: uuid.UUID
    member_id: uuid.UUID
    member_name: str
    member_code: str = ""
    member_phone: str
    plan_name: str
    end_date: date
    net_price: Decimal
    amount_paid: Decimal
    balance_due: Decimal


# ---------------------------------------------------------------- attendance
class CheckInIn(BaseModel):
    member_id: uuid.UUID
    override_inactive_membership: bool = False


class ManualAttendanceIn(BaseModel):
    member_id: uuid.UUID
    check_in_at: datetime
    check_out_at: datetime | None = None
    reason: str = Field(min_length=2, max_length=255)

    @model_validator(mode="after")
    def _order(self):
        if self.check_out_at and self.check_out_at <= self.check_in_at:
            raise ValueError("Check-out must be after check-in")
        return self


class AttendanceCorrectionIn(BaseModel):
    check_in_at: datetime | None = None
    check_out_at: datetime | None = None
    void: bool = False
    reason: str = Field(min_length=2, max_length=255)


class AttendanceOut(ORM):
    id: uuid.UUID
    member_id: uuid.UUID
    member_name: str = ""
    member_code: str = ""
    check_in_at: datetime
    check_out_at: datetime | None
    updated_at: datetime | None = None
    duration_minutes: int | None = None
    source: str
    is_voided: bool
    correction_reason: str | None


# ---------------------------------------------------------------- staff
class StaffIn(BaseModel):
    full_name: Name
    phone: Phone
    email: EmailStr | None = None
    job_title: str = Field(min_length=2, max_length=60)
    monthly_salary: NonNegMoney = Decimal("0")
    joined_on: date | None = None
    address: str | None = Field(None, max_length=255)
    emergency_contact: str | None = Field(None, max_length=120)
    permissions: list[str] | None = None  # default set applied when omitted


class StaffUpdate(BaseModel):
    full_name: Name | None = None
    job_title: str | None = Field(None, min_length=2, max_length=60)
    monthly_salary: NonNegMoney | None = None
    employment_status: Literal["active", "on_leave", "exited"] | None = None
    address: str | None = Field(None, max_length=255)
    emergency_contact: str | None = Field(None, max_length=120)
    notes: str | None = Field(None, max_length=2000)


class PermissionsIn(BaseModel):
    permissions: list[str] = Field(max_length=50)


class StaffOut(BaseModel):
    id: uuid.UUID
    gym_user_id: uuid.UUID
    full_name: str
    phone: str | None
    email: str | None
    job_title: str
    monthly_salary: Decimal | None  # hidden from staff without owner rights
    joined_on: date
    employment_status: str
    account_status: str
    address: str | None
    emergency_contact: str | None
    permissions: list[str]


class StaffCreatedOut(BaseModel):
    staff: StaffOut
    temporary_password: str | None = None
    login_linked_existing_account: bool = False


class StaffAttendanceIn(BaseModel):
    staff_id: uuid.UUID
    work_date: date
    status: Literal["present", "absent", "half_day", "leave"]
    notes: str | None = Field(None, max_length=255)


class StaffAttendanceOut(ORM):
    id: uuid.UUID
    staff_id: uuid.UUID
    work_date: date
    status: str
    check_in_at: datetime | None
    check_out_at: datetime | None
    notes: str | None


class LeaveIn(BaseModel):
    staff_id: uuid.UUID | None = None  # staff applying for themselves omit this
    start_date: date
    end_date: date
    leave_type: Literal["casual", "sick", "unpaid", "other"]
    reason: str | None = Field(None, max_length=255)

    @model_validator(mode="after")
    def _order(self):
        if self.end_date < self.start_date:
            raise ValueError("End date must be on or after start date")
        return self


class LeaveDecisionIn(BaseModel):
    status: Literal["approved", "rejected"]


class LeaveOut(ORM):
    id: uuid.UUID
    staff_id: uuid.UUID
    start_date: date
    end_date: date
    leave_type: str
    reason: str | None
    status: str


class PayrollIn(BaseModel):
    staff_id: uuid.UUID
    period_month: str = Field(pattern=r"^\d{4}-(0[1-9]|1[0-2])$")
    base_salary: NonNegMoney | None = None
    incentives: NonNegMoney = Decimal("0")
    deductions: NonNegMoney = Decimal("0")
    notes: str | None = Field(None, max_length=255)


class PayrollPayIn(BaseModel):
    payment_method: PayMethod


class PayrollOut(ORM):
    id: uuid.UUID
    staff_id: uuid.UUID
    period_month: str
    base_salary: Decimal
    incentives: Decimal
    deductions: Decimal
    net_amount: Decimal
    status: str
    paid_at: datetime | None
    payment_method: str | None
    notes: str | None


# ---------------------------------------------------------------- enquiries
EnquiryStatus = Literal["new", "contacted", "follow_up", "converted", "not_interested"]


class EnquiryIn(BaseModel):
    full_name: Name
    phone: Phone
    email: EmailStr | None = None
    enquiry_date: date | None = None
    source: Literal["walk_in", "phone", "website", "social", "referral", "other"] = "walk_in"
    interested_plan_id: uuid.UUID | None = None
    assigned_to: uuid.UUID | None = None
    follow_up_date: date | None = None
    notes: str | None = Field(None, max_length=2000)


class EnquiryUpdate(BaseModel):
    full_name: Name | None = None
    phone: Phone | None = None
    email: EmailStr | None = None
    source: Literal["walk_in", "phone", "website", "social", "referral", "other"] | None = None
    interested_plan_id: uuid.UUID | None = None
    assigned_to: uuid.UUID | None = None
    follow_up_date: date | None = None
    notes: str | None = Field(None, max_length=2000)
    status: Literal["new", "contacted", "follow_up", "not_interested"] | None = None


class FollowupIn(BaseModel):
    note: str = Field(min_length=1, max_length=2000)
    outcome_status: Literal["contacted", "follow_up", "not_interested"] | None = None
    next_follow_up_date: date | None = None


class FollowupOut(ORM):
    id: uuid.UUID
    note: str
    outcome_status: str | None
    next_follow_up_date: date | None
    created_at: datetime


class EnquiryOut(ORM):
    id: uuid.UUID
    full_name: str
    phone: str
    email: str | None
    enquiry_date: date
    source: str
    interested_plan_id: uuid.UUID | None
    assigned_to: uuid.UUID | None
    follow_up_date: date | None
    notes: str | None
    status: str
    converted_member_id: uuid.UUID | None
    created_at: datetime


# ---------------------------------------------------------------- workouts
class ExerciseIn(BaseModel):
    day_of_week: int = Field(ge=1, le=7)
    name: str = Field(min_length=1, max_length=100)
    sets: int | None = Field(None, ge=1, le=50)
    reps: str | None = Field(None, max_length=20)
    duration_minutes: int | None = Field(None, ge=1, le=600)
    rest_seconds: int | None = Field(None, ge=0, le=900)
    instructions: str | None = Field(None, max_length=1000)


class WorkoutPlanIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    goal: str | None = Field(None, max_length=100)
    level: Literal["beginner", "intermediate", "advanced"] | None = None
    description: str | None = Field(None, max_length=2000)
    exercises: list[ExerciseIn] = Field(default_factory=list, max_length=200)


class ExerciseOut(ORM):
    id: uuid.UUID
    day_of_week: int
    position: int
    name: str
    sets: int | None
    reps: str | None
    duration_minutes: int | None
    rest_seconds: int | None
    instructions: str | None


class WorkoutPlanOut(ORM):
    id: uuid.UUID
    name: str
    goal: str | None
    level: str | None
    description: str | None
    is_active: bool
    exercises: list[ExerciseOut]


class AssignmentIn(BaseModel):
    member_id: uuid.UUID
    plan_id: uuid.UUID
    start_date: date | None = None
    end_date: date | None = None
    trainer_notes: str | None = Field(None, max_length=2000)


class AssignmentOut(ORM):
    id: uuid.UUID
    member_id: uuid.UUID
    plan_id: uuid.UUID
    trainer_id: uuid.UUID | None
    start_date: date
    end_date: date | None
    trainer_notes: str | None
    is_active: bool
    plan: WorkoutPlanOut


# ---------------------------------------------------------------- expenses
class ExpenseIn(BaseModel):
    category: Literal["rent", "salaries", "utilities", "equipment", "maintenance", "marketing", "supplies",
                      "taxes", "other"]
    amount: PositiveMoney
    expense_date: date
    description: str | None = Field(None, max_length=255)
    payment_method: PayMethod


class ExpenseOut(ORM):
    id: uuid.UUID
    category: str
    amount: Decimal
    expense_date: date
    description: str | None
    payment_method: str
    attachment_url: str | None
    is_voided: bool
    void_reason: str | None
    created_at: datetime


# ---------------------------------------------------------------- notifications
class NotificationOut(ORM):
    id: uuid.UUID
    category: str
    title: str
    body: str
    data: dict
    read_at: datetime | None
    created_at: datetime


class AnnouncementIn(BaseModel):
    title: str = Field(min_length=2, max_length=140)
    body: str = Field(min_length=2, max_length=2000)
    audience: Literal["members", "staff", "all"] = "all"


class AnnouncementOut(ORM):
    id: uuid.UUID
    title: str
    body: str
    audience: str
    created_at: datetime


class PreferenceIn(BaseModel):
    category: str = Field(max_length=30)
    push_enabled: bool = True
    in_app_enabled: bool = True


class DeviceTokenIn(BaseModel):
    token: str = Field(min_length=10, max_length=300)
    platform: Literal["android", "ios", "web"]


class SupportRequestIn(BaseModel):
    subject: str = Field(min_length=3, max_length=160)
    message: str = Field(min_length=5, max_length=5000)


# ---------------------------------------------------------------- personal training
class PtSessionIn(BaseModel):
    session_date: date | None = None  # default: today
    title: str = Field(min_length=2, max_length=120)
    workout: str = Field(min_length=2, max_length=5000)
    notes: str | None = Field(None, max_length=2000)


class PtSessionUpdate(BaseModel):
    session_date: date | None = None
    title: str | None = Field(None, min_length=2, max_length=120)
    workout: str | None = Field(None, min_length=2, max_length=5000)
    notes: str | None = Field(None, max_length=2000)
    status: Literal["planned", "done", "missed"] | None = None


class PtFeedbackIn(BaseModel):
    status: Literal["done", "missed"]
    feedback: str | None = Field(None, max_length=500)
