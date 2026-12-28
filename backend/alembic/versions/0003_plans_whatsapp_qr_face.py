"""Add member_face_templates and update SaaS plans for WhatsApp share, QR, and Face attendance.

Revision ID: 0003
Revises: 0002
Create Date: 2026-12-28 21:50:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql
import app.models.base

JSON_T = sa.JSON().with_variant(postgresql.JSONB(astext_type=sa.Text()), "postgresql")

PLAN_UPDATES = {
    "basic": dict(
        price_monthly=599,
        price_annual=5999,
        description="Everything a small gym needs to run day to day.",
        features=[
            "Unlimited members and staff",
            "Member app for your clients",
            "Memberships, manual payments & receipts",
            "Manual check-in & attendance tracking",
            "Enquiries and follow-ups",
            "Trainer assignment",
            "In-app announcements & push alerts",
            "Collection and attendance reports",
        ],
        feature_flags=[],
        quotas={"ai_questions": 0},
    ),
    "standard": dict(
        price_monthly=1299,
        price_annual=12999,
        description="For growing gyms with trainers, QR check-in, WhatsApp reminders & AI.",
        features=[
            "Everything in Basic",
            "QR code check-in (member card + scanner)",
            "Free tap-to-WhatsApp reminders & receipts",
            "Workout plans & personal training (PT)",
            "Expenses and profit overview",
            "Advanced reports and CSV export",
            "AI assistant (chat), 300 questions/month",
        ],
        feature_flags=[
            "workouts",
            "expenses",
            "advanced_reports",
            "whatsapp_share",
            "qr_attendance",
            "ai_assistant",
        ],
        quotas={"ai_questions": 300},
    ),
    "premium": dict(
        price_monthly=2499,
        price_annual=24999,
        description="For professional gyms with mobile face recognition kiosk, payroll & voice AI.",
        features=[
            "Everything in Standard",
            "Face recognition attendance kiosk (mobile)",
            "Staff permissions for face enrollment & kiosk",
            "AI assistant with voice, 1,000 questions/month",
            "Staff payroll (salaries, incentives & deductions)",
            "Priority support",
        ],
        feature_flags=[
            "workouts",
            "expenses",
            "advanced_reports",
            "whatsapp_share",
            "qr_attendance",
            "face_attendance",
            "payroll",
            "ai_assistant",
            "ai_voice",
        ],
        quotas={"ai_questions": 1000},
    ),
}

revision: str = "0003"
down_revision: Union[str, None] = "0002"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "member_face_templates",
        sa.Column("member_id", sa.Uuid(), nullable=False),
        sa.Column("embedding_encrypted", sa.Text(), nullable=False),
        sa.Column("model_version", sa.String(length=40), nullable=False),
        sa.Column("sample_count", sa.Integer(), nullable=False),
        sa.Column("consent_at", app.models.base.UTCDateTime(timezone=True), nullable=False),
        sa.Column("enrolled_by", sa.Uuid(), nullable=True),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("gym_id", sa.Uuid(), nullable=False),
        sa.Column("created_at", app.models.base.UTCDateTime(timezone=True), nullable=False),
        sa.Column("updated_at", app.models.base.UTCDateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["enrolled_by"], ["gym_users.id"], name=op.f("fk_member_face_templates_enrolled_by_gym_users")),
        sa.ForeignKeyConstraint(["gym_id"], ["gyms.id"], name=op.f("fk_member_face_templates_gym_id_gyms"), ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["member_id"], ["gym_members.id"], name=op.f("fk_member_face_templates_member_id_gym_members"), ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_member_face_templates")),
        sa.UniqueConstraint("gym_id", "member_id", name="gym_member_face_template"),
    )
    with op.batch_alter_table("member_face_templates", schema=None) as batch_op:
        batch_op.create_index(batch_op.f("ix_member_face_templates_gym_id"), ["gym_id"], unique=False)
        batch_op.create_index(batch_op.f("ix_member_face_templates_member_id"), ["member_id"], unique=False)

    plans = sa.table(
        "saas_plans",
        sa.column("code", sa.String),
        sa.column("price_monthly", sa.Numeric),
        sa.column("price_annual", sa.Numeric),
        sa.column("max_members", sa.Integer),
        sa.column("max_staff", sa.Integer),
        sa.column("features", JSON_T),
        sa.column("feature_flags", JSON_T),
        sa.column("quotas", JSON_T),
        sa.column("description", sa.Text),
    )
    for code, values in PLAN_UPDATES.items():
        op.execute(plans.update().where(plans.c.code == code).values(max_members=None, max_staff=None, **values))


def downgrade() -> None:
    with op.batch_alter_table("member_face_templates", schema=None) as batch_op:
        batch_op.drop_index(batch_op.f("ix_member_face_templates_member_id"))
        batch_op.drop_index(batch_op.f("ix_member_face_templates_gym_id"))
    op.drop_table("member_face_templates")
