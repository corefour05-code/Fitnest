"""Allow-listed business operations for a FUTURE voice/LLM assistant. NOT OPERATIONAL.

Design rules:
  * An LLM never receives database credentials or executes SQL. It may only request one of the
    tools below by name with validated arguments.
  * Every tool runs with the *caller's* TenantContext, so tenant isolation and permission checks
    are identical to the REST API.
  * Tools are read-only. Any future write tool must require explicit user confirmation.
No endpoint exposes this module yet; wire it up only once a provider (e.g. Sarvam AI, configured
via VOICE_PROVIDER) is integrated and end-to-end tested.
"""
from dataclasses import dataclass
from datetime import timedelta
from typing import Callable

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import Forbidden, NotFound
from app.models import GymMember
from app.services import report_service as rs
from app.services.common import gym_today


@dataclass(frozen=True)
class Tool:
    name: str
    description: str
    permission: str
    run: Callable[[Session, TenantContext], dict]


def _today_collection(db, ctx):
    d = rs.dashboard(db, ctx, gym_today(ctx.gym), gym_today(ctx.gym))
    return {"today_collections": str(d["collections"]["today"]), "currency": ctx.gym.currency}


def _today_attendance(db, ctx):
    d = rs.dashboard(db, ctx, gym_today(ctx.gym), gym_today(ctx.gym))
    return {"check_ins_today": d["attendance"]["today"], "inside_now": d["attendance"]["inside_now"]}


def _expiring_this_week(db, ctx):
    today = gym_today(ctx.gym)
    rows = db.scalars(select(GymMember).where(GymMember.gym_id == ctx.gym_id, GymMember.is_archived.is_(False),
                                              GymMember.membership_status == "active",
                                              GymMember.membership_end_date >= today,
                                              GymMember.membership_end_date <= today + timedelta(days=7))
                      .order_by(GymMember.membership_end_date))
    return {"members": [{"name": m.full_name, "ends": m.membership_end_date.isoformat()} for m in rows]}


def _pending_payments(db, ctx):
    rows = rs.outstanding_rows(db, ctx)[:20]
    return {"count": len(rows), "items": [{"name": r["member_name"], "due": str(r["balance_due"])} for r in rows]}


def _new_registrations_month(db, ctx):
    today = gym_today(ctx.gym)
    return {"new_registrations": rs.dashboard(db, ctx, today.replace(day=1), today)["members"]["new_registrations"]}


TOOLS: dict[str, Tool] = {t.name: t for t in (
    Tool("today_collection", "Total money collected today", "reports.view", _today_collection),
    Tool("today_attendance", "How many members checked in today", "attendance.view", _today_attendance),
    Tool("memberships_expiring_this_week", "Members whose membership ends in the next 7 days", "members.view",
         _expiring_this_week),
    Tool("pending_payments", "Members with outstanding balances", "payments.view", _pending_payments),
    Tool("new_registrations_this_month", "New members registered this month", "reports.view",
         _new_registrations_month),
)}


def run_tool(db: Session, ctx: TenantContext, name: str) -> dict:
    tool = TOOLS.get(name)
    if not tool:
        raise NotFound("Unknown assistant tool")
    if ctx.role == "member" or not ctx.has(tool.permission):
        raise Forbidden("You do not have permission for this request")
    return tool.run(db, ctx)
