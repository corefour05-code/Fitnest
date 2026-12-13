"""Allow-listed, read-only business tools for the owner AI assistant.

Design rules:
  * The language model never receives database credentials and never runs SQL. It may only request
    one of the tools below by name, with arguments that are validated here.
  * Every tool runs with the caller's TenantContext: the gym comes from the signed-in session, never
    from the model. Tenant isolation and permission checks match the REST API.
  * Tools are read-only. Any future write tool must require explicit user confirmation in the app.
  * Results contain only what is needed to answer (names, dates, amounts); no phone numbers or emails.
"""
from dataclasses import dataclass, field
from datetime import date, timedelta
from typing import Any, Callable

from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, Forbidden, NotFound
from app.models import Attendance, Enquiry, GymMember, MemberSubscription, StaffAttendance, StaffProfile
from app.services import report_service as rs
from app.services.common import gym_day_bounds, gym_today


class ToolArgumentError(AppError):
    code = "invalid_tool_arguments"


@dataclass(frozen=True)
class Tool:
    name: str
    description: str
    permission: str
    run: Callable[..., dict]
    parameters: dict = field(default_factory=lambda: {"type": "object", "properties": {}})


# ------------------------------------------------------------------ argument helpers
def _date(ctx: TenantContext, value: Any, default: date | None = None) -> date:
    if value in (None, ""):
        return default or gym_today(ctx.gym)
    try:
        d = date.fromisoformat(str(value)[:10])
    except ValueError as e:
        raise ToolArgumentError(f"Invalid date {value!r}; use YYYY-MM-DD") from e
    if d > gym_today(ctx.gym) + timedelta(days=366) or d.year < 2000:
        raise ToolArgumentError("Date out of range")
    return d


def _range(ctx: TenantContext, args: dict) -> tuple[date, date]:
    today = gym_today(ctx.gym)
    start = _date(ctx, args.get("start_date"), today.replace(day=1))
    end = _date(ctx, args.get("end_date"), today)
    if end < start:
        start, end = end, start
    if (end - start).days > 366:
        raise ToolArgumentError("Date range is limited to one year")
    return start, end


def _int(value: Any, default: int, lo: int, hi: int) -> int:
    try:
        n = int(value)
    except (TypeError, ValueError):
        return default
    return max(lo, min(hi, n))


def _local_time(ctx: TenantContext, dt) -> str | None:
    if dt is None:
        return None
    from zoneinfo import ZoneInfo
    return dt.astimezone(ZoneInfo(ctx.gym.timezone or "Asia/Kolkata")).strftime("%I:%M %p").lstrip("0")


def _money(v) -> str:
    return f"{v:.2f}" if v is not None else "0.00"


def _find_members(db: Session, ctx: TenantContext, name: str) -> list[GymMember]:
    q = (name or "").strip()
    if len(q) < 2:
        raise ToolArgumentError("Please give the member's name")
    stmt = select(GymMember).where(GymMember.gym_id == ctx.gym_id, GymMember.is_archived.is_(False))
    exact_code = db.scalars(stmt.where(func.upper(GymMember.member_code) == q.upper())).all()
    if exact_code:
        return list(exact_code)
    tokens = [t for t in q.replace(".", " ").split() if len(t) >= 2][:4]
    for t in tokens:
        stmt = stmt.where(GymMember.full_name.ilike(f"%{t}%"))
    return list(db.scalars(stmt.order_by(GymMember.full_name).limit(6)))


def _ambiguous(kind: str, items: list[str]) -> dict:
    return {"status": "multiple_matches", "kind": kind, "candidates": items,
            "instruction": "Ask the owner which one they mean."}


# ------------------------------------------------------------------ tools
def _gym_overview(db, ctx, args):
    d = _date(ctx, args.get("date"))
    dash = rs.dashboard(db, ctx, d, d)
    return {"date": d.isoformat(), "check_ins": dash["attendance"]["today"] if d == gym_today(ctx.gym) else None,
            "inside_gym_now": dash["attendance"]["inside_now"],
            "collections_today": _money(dash["collections"]["today"]),
            "collections_this_month": _money(dash["collections"]["this_month"]),
            "active_members": dash["members"]["active"], "total_members": dash["members"]["total"],
            "expired_members": dash["members"]["expired"],
            "outstanding_total": _money(dash["outstanding"]["total"]),
            "memberships_ending_next_7_days": dash["upcoming_renewals_7d"],
            "enquiry_follow_ups_due": dash["enquiries"]["follow_ups_due"], "currency": ctx.gym.currency}


def _member_attendance(db, ctx, args):
    members = _find_members(db, ctx, args.get("name"))
    if not members:
        return {"status": "not_found", "searched_name": args.get("name")}
    if len(members) > 1:
        return _ambiguous("member", [f"{m.full_name} ({m.member_code})" for m in members])
    m = members[0]
    d = _date(ctx, args.get("date"))
    start, end = gym_day_bounds(ctx.gym, d)
    visits = db.scalars(select(Attendance).where(Attendance.gym_id == ctx.gym_id, Attendance.member_id == m.id,
                                                 Attendance.is_voided.is_(False), Attendance.check_in_at >= start,
                                                 Attendance.check_in_at < end).order_by(Attendance.check_in_at)).all()
    last = db.scalar(select(func.max(Attendance.check_in_at)).where(
        Attendance.gym_id == ctx.gym_id, Attendance.member_id == m.id, Attendance.is_voided.is_(False)))
    return {"member": m.full_name, "member_code": m.member_code, "date": d.isoformat(),
            "came": bool(visits),
            "visits": [{"check_in": _local_time(ctx, v.check_in_at), "check_out": _local_time(ctx, v.check_out_at)}
                       for v in visits],
            "last_visit": last.date().isoformat() if last else None}


def _member_details(db, ctx, args):
    members = _find_members(db, ctx, args.get("name"))
    if not members:
        return {"status": "not_found", "searched_name": args.get("name")}
    if len(members) > 1:
        return _ambiguous("member", [f"{m.full_name} ({m.member_code})" for m in members])
    m = members[0]
    from app.services import membership_service as ms
    today = gym_today(ctx.gym)
    subs = ms.subscription_out(db, list(db.scalars(select(MemberSubscription).where(
        MemberSubscription.gym_id == ctx.gym_id, MemberSubscription.member_id == m.id)
        .order_by(MemberSubscription.start_date.desc()).limit(3))), today)
    month_start = gym_day_bounds(ctx.gym, today.replace(day=1))[0]
    visits = db.scalar(select(func.count()).select_from(Attendance).where(
        Attendance.member_id == m.id, Attendance.is_voided.is_(False), Attendance.check_in_at >= month_start))
    return {"member": m.full_name, "member_code": m.member_code, "joined_on": m.joined_on.isoformat(),
            "membership_status": m.membership_status,
            "membership_end_date": m.membership_end_date.isoformat() if m.membership_end_date else None,
            "current_plan": subs[0]["plan_name"] if subs else None,
            "balance_due": _money(sum((s["balance_due"] for s in subs), 0)),
            "visits_this_month": visits, "currency": ctx.gym.currency}


def _attendance_on_date(db, ctx, args):
    d = _date(ctx, args.get("date"))
    start, end = gym_day_bounds(ctx.gym, d)
    rows = db.scalars(select(Attendance).where(Attendance.gym_id == ctx.gym_id, Attendance.is_voided.is_(False),
                                               Attendance.check_in_at >= start, Attendance.check_in_at < end)
                      .order_by(Attendance.check_in_at)).all()
    return {"date": d.isoformat(), "total_check_ins": len(rows),
            "members": [{"name": a.member.full_name, "check_in": _local_time(ctx, a.check_in_at)} for a in rows[:40]],
            "truncated": len(rows) > 40}


def _staff_attendance(db, ctx, args):
    d = _date(ctx, args.get("date"))
    staff = db.scalars(select(StaffProfile).where(StaffProfile.gym_id == ctx.gym_id,
                                                  StaffProfile.employment_status != "exited")).all()
    name = (args.get("name") or "").strip().lower()
    if name:
        staff = [s for s in staff if all(t in s.gym_user.user.full_name.lower() for t in name.split())]
        if not staff:
            return {"status": "not_found", "searched_name": args.get("name")}
    recs = {r.staff_id: r for r in db.scalars(select(StaffAttendance).where(
        StaffAttendance.gym_id == ctx.gym_id, StaffAttendance.work_date == d))}
    out = []
    for s in staff:
        r = recs.get(s.id)
        out.append({"name": s.gym_user.user.full_name, "role": s.job_title,
                    "status": r.status if r else "not_marked",
                    "clock_in": _local_time(ctx, r.check_in_at) if r else None,
                    "clock_out": _local_time(ctx, r.check_out_at) if r else None})
    return {"date": d.isoformat(), "staff": out}


def _collections(db, ctx, args):
    start, end = _range(ctx, args)
    rep = rs.collection_report(db, ctx, start, end)
    s = rep["summary"]
    return {"start_date": start.isoformat(), "end_date": end.isoformat(),
            "gross_collections": _money(s["gross_collections"]), "refunds": _money(s["refunds"]),
            "net_collections": _money(s["net_collections"]), "number_of_payments": s["payments"],
            "by_method": [{"method": b["method"], "amount": _money(b["amount"])} for b in rep["by_method"]],
            "note": "Collections are money received, not profit.", "currency": ctx.gym.currency}


def _pending_payments(db, ctx, args):
    rows = rs.outstanding_rows(db, ctx)
    return {"members_with_balance": len(rows),
            "total_due": _money(sum((r["balance_due"] for r in rows), 0)),
            "top": [{"name": r["member_name"], "plan": r["plan_name"], "due": _money(r["balance_due"])}
                    for r in rows[:15]], "currency": ctx.gym.currency}


def _memberships_expiring(db, ctx, args):
    days = _int(args.get("days"), 7, 0, 60)
    today = gym_today(ctx.gym)
    rows = db.scalars(select(GymMember).where(GymMember.gym_id == ctx.gym_id, GymMember.is_archived.is_(False),
                                              GymMember.membership_status == "active",
                                              GymMember.membership_end_date >= today,
                                              GymMember.membership_end_date <= today + timedelta(days=days))
                      .order_by(GymMember.membership_end_date)).all()
    return {"within_days": days, "count": len(rows),
            "members": [{"name": m.full_name, "ends": m.membership_end_date.isoformat()} for m in rows[:30]]}


def _inactive_members(db, ctx, args):
    days = _int(args.get("days"), 10, 3, 90)
    since = gym_day_bounds(ctx.gym, gym_today(ctx.gym) - timedelta(days=days))[0]
    last = (select(Attendance.member_id, func.max(Attendance.check_in_at).label("last"))
            .where(Attendance.gym_id == ctx.gym_id, Attendance.is_voided.is_(False))
            .group_by(Attendance.member_id).subquery())
    rows = db.execute(select(GymMember, last.c.last).outerjoin(last, last.c.member_id == GymMember.id)
                      .where(GymMember.gym_id == ctx.gym_id, GymMember.is_archived.is_(False),
                             GymMember.membership_status == "active",
                             or_(last.c.last.is_(None), last.c.last < since))
                      .order_by(last.c.last.asc().nullsfirst())).all()
    return {"no_visit_in_days": days, "count": len(rows),
            "members": [{"name": m.full_name, "last_visit": lv.date().isoformat() if lv else "never"}
                        for m, lv in rows[:30]]}


def _new_members(db, ctx, args):
    start, end = _range(ctx, args)
    rows = db.scalars(select(GymMember).where(GymMember.gym_id == ctx.gym_id, GymMember.joined_on >= start,
                                              GymMember.joined_on <= end).order_by(GymMember.joined_on)).all()
    return {"start_date": start.isoformat(), "end_date": end.isoformat(), "count": len(rows),
            "members": [{"name": m.full_name, "joined_on": m.joined_on.isoformat()} for m in rows[:30]]}


def _enquiry_follow_ups(db, ctx, args):
    today = gym_today(ctx.gym)
    rows = db.scalars(select(Enquiry).where(Enquiry.gym_id == ctx.gym_id,
                                            Enquiry.status.in_(("new", "contacted", "follow_up")),
                                            Enquiry.follow_up_date <= today)
                      .order_by(Enquiry.follow_up_date)).all()
    return {"due_count": len(rows), "enquiries": [
        {"name": e.full_name, "follow_up_date": e.follow_up_date.isoformat(), "status": e.status} for e in rows[:20]]}


def _expenses(db, ctx, args):
    start, end = _range(ctx, args)
    rep = rs.expense_report(db, ctx, start, end)
    return {"start_date": start.isoformat(), "end_date": end.isoformat(),
            "total": _money(rep["summary"]["total"]), "count": rep["summary"]["count"],
            "by_category": [{"category": r.get("category"), "amount": _money(r.get("amount"))}
                            for r in rep.get("by_category", [])], "currency": ctx.gym.currency}


_DATE = {"type": "string", "description": "Date as YYYY-MM-DD. Omit for today."}
_NAME = {"type": "string", "description": "Name in English letters as saved in the app (transliterate if needed)."}
_RANGE = {"start_date": {"type": "string", "description": "YYYY-MM-DD. Default: first day of this month."},
          "end_date": {"type": "string", "description": "YYYY-MM-DD. Default: today."}}


def _obj(props: dict, required: list[str] | None = None) -> dict:
    return {"type": "object", "properties": props, "required": required or []}


TOOLS: dict[str, Tool] = {t.name: t for t in (
    Tool("gym_overview", "Key numbers for a day: check-ins, members inside now, today's and this month's "
         "collections, active/expired members, outstanding dues, renewals due, follow-ups due.",
         "reports.view", _gym_overview, _obj({"date": _DATE})),
    Tool("member_attendance", "Whether a specific member came to the gym on a date, with check-in times and "
         "their last visit.", "attendance.view", _member_attendance, _obj({"name": _NAME, "date": _DATE}, ["name"])),
    Tool("member_details", "A member's membership status, plan, end date, balance due and visits this month.",
         "members.view", _member_details, _obj({"name": _NAME}, ["name"])),
    Tool("attendance_on_date", "List of members who checked in on a date.", "attendance.view",
         _attendance_on_date, _obj({"date": _DATE})),
    Tool("staff_attendance", "Staff attendance for a date (present/absent/leave, clock-in times). Optionally "
         "for one staff member by name.", "staff.view", _staff_attendance, _obj({"date": _DATE, "name": _NAME})),
    Tool("collections", "Money collected in a date range: gross, refunds, net and by payment method.",
         "reports.view", _collections, _obj(_RANGE)),
    Tool("pending_payments", "Members who still owe money, and the total outstanding.", "payments.view",
         _pending_payments),
    Tool("memberships_expiring", "Active memberships ending within the next N days.", "members.view",
         _memberships_expiring, _obj({"days": {"type": "integer", "description": "Default 7"}})),
    Tool("inactive_members", "Active members who have not visited in the last N days (churn risk).",
         "attendance.view", _inactive_members, _obj({"days": {"type": "integer", "description": "Default 10"}})),
    Tool("new_members", "Members who joined in a date range.", "members.view", _new_members, _obj(_RANGE)),
    Tool("enquiry_follow_ups", "Enquiries (leads) whose follow-up is due today or overdue.", "enquiries.manage",
         _enquiry_follow_ups),
    Tool("expenses", "Expenses in a date range, total and by category.", "expenses.view", _expenses, _obj(_RANGE)),
)}


def tool_specs() -> list[dict]:
    """OpenAI-style function definitions sent to the language model."""
    return [{"type": "function", "function": {"name": t.name, "description": t.description,
                                              "parameters": t.parameters}} for t in TOOLS.values()]


def run_tool(db: Session, ctx: TenantContext, name: str, args: dict | None = None) -> dict:
    tool = TOOLS.get(name)
    if not tool:
        raise NotFound("Unknown assistant tool")
    if ctx.role == "member" or not ctx.has(tool.permission):
        raise Forbidden("You do not have permission for this request")
    return tool.run(db, ctx, args or {})
