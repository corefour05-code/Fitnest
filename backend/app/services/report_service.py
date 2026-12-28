"""Reports computed from live data only.

Terminology (kept distinct on purpose):
  * collections         - money received (completed payments) in the period, by payment date
  * refunds             - money returned in the period
  * net collections     - collections - refunds
  * recognized revenue  - membership value earned in the period, pro-rated by membership days (accrual)
  * outstanding         - unpaid balance on live memberships
Collections are never labelled as profit.
"""
import csv
import io
from collections import Counter, defaultdict
from datetime import date, timedelta
from decimal import Decimal
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.orm import Session, joinedload

from app.core.deps import TenantContext
from app.core.errors import AppError
from app.models import (Attendance, Enquiry, Expense, GymMember, GymUser, MemberSubscription, Payment, Payroll,
                        Refund, StaffProfile, User)
from app.services.common import gym_day_bounds, gym_today, money
from app.services.membership_service import balance_due, effective_status, financials

ZERO = Decimal("0.00")


def _tz(gym):
    try:
        return ZoneInfo(gym.timezone)
    except Exception:
        return ZoneInfo("UTC")


def resolve_range(ctx: TenantContext, preset: str | None, start: date | None, end: date | None) -> tuple[date, date]:
    today = gym_today(ctx.gym)
    if preset == "today":
        return today, today
    if preset == "week":
        return today - timedelta(days=today.weekday()), today
    if preset == "month" or (not preset and not start):
        return today.replace(day=1), today
    if preset == "year":
        return today.replace(month=1, day=1), today
    if not start or not end:
        raise AppError("Provide both start and end dates for a custom range", code="invalid_range")
    if end < start or (end - start).days > 366 * 2:
        raise AppError("Invalid date range (maximum two years)", code="invalid_range")
    return start, end


def _bounds(ctx, start: date, end: date):
    return gym_day_bounds(ctx.gym, start)[0], gym_day_bounds(ctx.gym, end)[1]


def _payments(db, ctx, start, end, *, with_member: bool = False):
    lo, hi = _bounds(ctx, start, end)
    stmt = select(Payment).where(Payment.gym_id == ctx.gym_id, Payment.status == "completed",
                                 Payment.paid_at >= lo, Payment.paid_at < hi)
    if with_member:
        stmt = stmt.options(joinedload(Payment.member))
    return list(db.scalars(stmt))


def _refunds(db, ctx, start, end):
    lo, hi = _bounds(ctx, start, end)
    return list(db.scalars(select(Refund).where(Refund.gym_id == ctx.gym_id, Refund.refunded_at >= lo,
                                                Refund.refunded_at < hi)))


def _live_subs(db, ctx):
    return list(db.scalars(select(MemberSubscription).where(MemberSubscription.gym_id == ctx.gym_id,
                                                            MemberSubscription.status.in_(("active", "frozen",
                                                                                           "expired")))))


def outstanding_rows(db, ctx, q: str | None = None) -> list[dict]:
    subs = _live_subs(db, ctx)
    fin = financials(db, [s.id for s in subs])
    owing = [s for s in subs if balance_due(s, fin[s.id][0]) > 0]
    ids = {s.member_id for s in owing}
    # One query for all members instead of one per row.
    members = {m.id: m for m in db.scalars(select(GymMember).where(GymMember.id.in_(ids)))} if ids else {}
    needle = (q or "").strip().lower()
    rows = []
    for s in owing:
        due = balance_due(s, fin[s.id][0])
        m = members[s.member_id]
        if needle and needle not in m.full_name.lower() and needle not in m.phone \
                and needle not in m.member_code.lower():
            continue
        rows.append({"subscription_id": s.id, "member_id": m.id, "member_name": m.full_name,
                     "member_code": m.member_code,
                     "member_phone": m.phone, "plan_name": s.plan_name, "end_date": s.end_date,
                     "net_price": money(s.price - s.discount), "amount_paid": fin[s.id][0], "balance_due": due})
    return sorted(rows, key=lambda r: r["balance_due"], reverse=True)


def recognized_revenue(db, ctx, start: date, end: date) -> Decimal:
    subs = list(db.scalars(select(MemberSubscription).where(
        MemberSubscription.gym_id == ctx.gym_id, MemberSubscription.start_date <= end,
        MemberSubscription.end_date >= start)))
    total = ZERO
    for s in subs:
        last = s.end_date
        if s.status == "cancelled" and s.cancelled_at:
            last = min(last, s.cancelled_at.astimezone(_tz(ctx.gym)).date())
        days_total = max((s.end_date - s.start_date).days + 1, 1)
        overlap = (min(last, end) - max(s.start_date, start)).days + 1
        if overlap > 0:
            total += (s.price - s.discount) * Decimal(overlap) / Decimal(days_total)
    return money(total)


def dashboard(db: Session, ctx: TenantContext, start: date, end: date) -> dict:
    from app.services.attendance_service import auto_close_stale_visits
    auto_close_stale_visits(db, ctx.gym_id)
    today = gym_today(ctx.gym)
    base = select(func.count()).select_from(GymMember).where(GymMember.gym_id == ctx.gym_id,
                                                             GymMember.is_archived.is_(False))
    total = db.scalar(base)
    by_status = dict(db.execute(select(GymMember.membership_status, func.count())
                                .where(GymMember.gym_id == ctx.gym_id, GymMember.is_archived.is_(False))
                                .group_by(GymMember.membership_status)).all())
    active = db.scalar(base.where(GymMember.membership_status == "active", GymMember.membership_end_date >= today))
    expired = by_status.get("expired", 0) + db.scalar(base.where(GymMember.membership_status == "active",
                                                                 GymMember.membership_end_date < today))
    new_regs = db.scalar(base.where(GymMember.joined_on >= start, GymMember.joined_on <= end))
    t_lo, t_hi = gym_day_bounds(ctx.gym, today)
    today_att = db.scalar(select(func.count()).select_from(Attendance).where(
        Attendance.gym_id == ctx.gym_id, Attendance.is_voided.is_(False), Attendance.check_in_at >= t_lo,
        Attendance.check_in_at < t_hi))
    inside_now = db.scalar(select(func.count()).select_from(Attendance).where(
        Attendance.gym_id == ctx.gym_id, Attendance.is_voided.is_(False), Attendance.check_in_at >= t_lo,
        Attendance.check_out_at.is_(None)))
    today_coll = sum((p.amount for p in _payments(db, ctx, today, today)), ZERO)
    month_coll = sum((p.amount for p in _payments(db, ctx, today.replace(day=1), today)), ZERO)
    range_payments = _payments(db, ctx, start, end)
    range_refunds = _refunds(db, ctx, start, end)
    out_rows = outstanding_rows(db, ctx)
    upcoming = db.scalar(select(func.count()).select_from(MemberSubscription).where(
        MemberSubscription.gym_id == ctx.gym_id, MemberSubscription.status == "active",
        MemberSubscription.end_date >= today, MemberSubscription.end_date <= today + timedelta(days=7)))
    enquiries_open = db.scalar(select(func.count()).select_from(Enquiry).where(
        Enquiry.gym_id == ctx.gym_id, Enquiry.status.in_(("new", "contacted", "follow_up"))))
    followups_due = db.scalar(select(func.count()).select_from(Enquiry).where(
        Enquiry.gym_id == ctx.gym_id, Enquiry.status.in_(("new", "contacted", "follow_up")),
        Enquiry.follow_up_date <= today))
    staff_active = db.scalar(select(func.count()).select_from(StaffProfile).where(
        StaffProfile.gym_id == ctx.gym_id, StaffProfile.employment_status != "exited"))

    return {
        "range": {"start": start, "end": end},
        "members": {"total": total, "active": active, "expired": expired,
                    "frozen": by_status.get("frozen", 0), "no_membership": by_status.get("none", 0),
                    "new_registrations": new_regs},
        "attendance": {"today": today_att, "inside_now": inside_now},
        "collections": {"today": money(today_coll), "this_month": money(month_coll),
                        "in_range": money(sum((p.amount for p in range_payments), ZERO)),
                        "refunds_in_range": money(sum((r.amount for r in range_refunds), ZERO))},
        "outstanding": {"total": money(sum((r["balance_due"] for r in out_rows), ZERO)), "count": len(out_rows)},
        "upcoming_renewals_7d": upcoming,
        "enquiries": {"open": enquiries_open, "follow_ups_due": followups_due},
        "staff": {"active": staff_active},
        "charts": {
            "monthly_collections": monthly_collections(db, ctx, months=6),
            "membership_growth": membership_growth(db, ctx, months=6),
            "attendance_trend": attendance_trend(db, ctx, max(start, end - timedelta(days=30)), end),
            "status_distribution": [{"status": k, "count": v} for k, v in sorted(by_status.items())],
        },
    }


def _month_starts(today: date, months: int) -> list[date]:
    out, d = [], today.replace(day=1)
    for _ in range(months):
        out.append(d)
        d = (d - timedelta(days=1)).replace(day=1)
    return list(reversed(out))


def monthly_collections(db, ctx, months=6) -> list[dict]:
    today = gym_today(ctx.gym)
    starts = _month_starts(today, months)
    tz = _tz(ctx.gym)
    buckets = defaultdict(lambda: ZERO)
    for p in _payments(db, ctx, starts[0], today):
        buckets[p.paid_at.astimezone(tz).strftime("%Y-%m")] += p.amount
    refunds = defaultdict(lambda: ZERO)
    for r in _refunds(db, ctx, starts[0], today):
        refunds[r.refunded_at.astimezone(tz).strftime("%Y-%m")] += r.amount
    return [{"month": s.strftime("%Y-%m"), "collections": money(buckets[s.strftime("%Y-%m")]),
             "refunds": money(refunds[s.strftime("%Y-%m")])} for s in starts]


def membership_growth(db, ctx, months=6) -> list[dict]:
    today = gym_today(ctx.gym)
    starts = _month_starts(today, months)
    joined = Counter(d.strftime("%Y-%m") for d in db.scalars(
        select(GymMember.joined_on).where(GymMember.gym_id == ctx.gym_id, GymMember.joined_on >= starts[0])))
    return [{"month": s.strftime("%Y-%m"), "new_members": joined.get(s.strftime("%Y-%m"), 0)} for s in starts]


def attendance_trend(db, ctx, start: date, end: date) -> list[dict]:
    lo, hi = _bounds(ctx, start, end)
    tz = _tz(ctx.gym)
    counts = Counter(t.astimezone(tz).date() for t in db.scalars(
        select(Attendance.check_in_at).where(Attendance.gym_id == ctx.gym_id, Attendance.is_voided.is_(False),
                                             Attendance.check_in_at >= lo, Attendance.check_in_at < hi)))
    days = (end - start).days + 1
    return [{"date": start + timedelta(days=i), "check_ins": counts.get(start + timedelta(days=i), 0)}
            for i in range(days)]


# ------------------------------------------------------------------ detailed reports
def collection_report(db, ctx, start, end) -> dict:
    pays = _payments(db, ctx, start, end, with_member=True)
    refunds = _refunds(db, ctx, start, end)
    tz = _tz(ctx.gym)
    sub_ids = {p.subscription_id for p in pays if p.subscription_id}
    plan_map = {s.id: s.plan_name for s in db.scalars(
        select(MemberSubscription).where(MemberSubscription.id.in_(sub_ids)))} if sub_ids else {}
    by_method = defaultdict(lambda: ZERO)
    for p in pays:
        by_method[p.method] += p.amount
    gross = money(sum((p.amount for p in pays), ZERO))
    ref = money(sum((r.amount for r in refunds), ZERO))
    rows = []
    for p in sorted(pays, key=lambda x: x.paid_at, reverse=True):
        local_dt = p.paid_at.astimezone(tz)
        rows.append({
            "receipt_no": p.receipt_no or "",
            "date": local_dt.date().isoformat(),
            "time": local_dt.strftime("%I:%M %p").lstrip("0"),
            "member_code": p.member.member_code,
            "member": p.member.full_name,
            "phone": p.member.phone,
            "plan": plan_map.get(p.subscription_id, "General") if p.subscription_id else "General",
            "method": p.method,
            "amount": p.amount,
            "reference": p.reference or "",
        })
    return {"summary": {"gross_collections": gross, "refunds": ref, "net_collections": gross - ref,
                        "payments": len(pays)},
            "by_method": [{"method": k, "amount": money(v)} for k, v in sorted(by_method.items())],
            "rows": rows}


def revenue_report(db, ctx, start, end) -> dict:
    coll = collection_report(db, ctx, start, end)["summary"]
    return {"summary": {"recognized_revenue": recognized_revenue(db, ctx, start, end),
                        "gross_collections": coll["gross_collections"], "refunds": coll["refunds"],
                        "net_collections": coll["net_collections"],
                        "outstanding_now": money(sum((r["balance_due"] for r in outstanding_rows(db, ctx)), ZERO))},
            "monthly": monthly_collections(db, ctx, 12),
            "notes": "Recognized revenue is membership value earned in the period, pro-rated by days. "
                     "Collections are cash received and are not profit."}


def membership_report(db, ctx, start, end) -> dict:
    today = gym_today(ctx.gym)
    subs = list(db.scalars(select(MemberSubscription).where(MemberSubscription.gym_id == ctx.gym_id)))
    status = Counter(effective_status(s, today) for s in subs if s.end_date >= today or s.status != "cancelled")
    in_range = [s for s in subs if start <= s.created_at.astimezone(_tz(ctx.gym)).date() <= end]
    by_plan = Counter(s.plan_name for s in in_range)
    by_kind = Counter(s.kind for s in in_range)
    return {"summary": {"sold_in_range": len(in_range), "new": by_kind.get("new", 0),
                        "renewals": by_kind.get("renewal", 0), "plan_changes": by_kind.get("change", 0)},
            "current_status": [{"status": k, "count": v} for k, v in sorted(status.items())],
            "by_plan": [{"plan": k, "count": v} for k, v in by_plan.most_common()]}


def renewal_report(db, ctx, start, end) -> dict:
    subs = list(db.scalars(select(MemberSubscription).where(
        MemberSubscription.gym_id == ctx.gym_id, MemberSubscription.end_date >= start,
        MemberSubscription.end_date <= end, MemberSubscription.status != "cancelled")
        .order_by(MemberSubscription.end_date)))
    if not subs:
        return {"summary": {"due": 0, "renewed": 0, "renewal_rate": None}, "rows": []}
    member_ids = {s.member_id for s in subs}
    members = {m.id: m for m in db.scalars(select(GymMember).where(GymMember.id.in_(member_ids)))}
    # One query to fetch latest start_date per member for non-cancelled subscriptions.
    latest_start = dict(db.execute(
        select(MemberSubscription.member_id, func.max(MemberSubscription.start_date))
        .where(MemberSubscription.gym_id == ctx.gym_id, MemberSubscription.member_id.in_(member_ids),
               MemberSubscription.status != "cancelled")
        .group_by(MemberSubscription.member_id)
    ).all())
    rows, renewed = [], 0
    for s in subs:
        is_renewed = (latest_start.get(s.member_id) or s.start_date) > s.start_date
        renewed += is_renewed
        m = members[s.member_id]
        rows.append({"member": m.full_name, "phone": m.phone, "plan": s.plan_name, "end_date": s.end_date,
                     "renewed": is_renewed})
    return {"summary": {"due": len(subs), "renewed": renewed,
                        "renewal_rate": round(renewed / len(subs) * 100, 1)},
            "rows": rows}


def attendance_report(db, ctx, start, end) -> dict:
    from app.services.attendance_service import auto_close_stale_visits
    auto_close_stale_visits(db, ctx.gym_id)
    lo, hi = _bounds(ctx, start, end)
    tz = _tz(ctx.gym)
    recs = list(db.execute(
        select(Attendance.check_in_at, Attendance.check_out_at, Attendance.updated_at, Attendance.source,
               GymMember.member_code, GymMember.full_name, GymMember.phone)
        .join(GymMember, GymMember.id == Attendance.member_id)
        .where(Attendance.gym_id == ctx.gym_id, Attendance.is_voided.is_(False),
               Attendance.check_in_at >= lo, Attendance.check_in_at < hi)
        .order_by(Attendance.check_in_at.desc())
    ).all())
    hours = Counter(r[0].astimezone(tz).hour for r in recs)
    members = Counter(r[5] for r in recs)
    durations = []
    detail_rows = []
    for cin, cout, upd, src, code, name, phone in recs:
        cin_l = cin.astimezone(tz)
        end_ref = cout or upd or cin
        end_l = end_ref.astimezone(tz)
        mins = max(int((end_ref - cin).total_seconds() // 60), 0)
        if cout or mins > 0:
            durations.append(mins)
        detail_rows.append({
            "date": cin_l.date().isoformat(),
            "member_code": code,
            "member": name,
            "phone": phone,
            "in_time": cin_l.strftime("%I:%M %p").lstrip("0"),
            "out_time": cout.astimezone(tz).strftime("%I:%M %p").lstrip("0") if cout else (
                f"Active (last {end_l.strftime('%I:%M %p').lstrip('0')})" if mins > 0 else "Active"
            ),
            "duration_min": mins,
            "source": src,
            "status": "Closed" if cout else "In gym",
        })
    return {"summary": {"check_ins": len(recs), "unique_members": len(members),
                        "avg_visit_minutes": round(sum(durations) / len(durations)) if durations else None},
            "rows": detail_rows,
            "daily": attendance_trend(db, ctx, start, end),
            "by_hour": [{"hour": h, "check_ins": hours.get(h, 0)} for h in range(24)],
            "top_members": [{"member": k, "visits": v} for k, v in members.most_common(10)]}


def lead_report(db, ctx, start, end) -> dict:
    leads = list(db.scalars(select(Enquiry).where(Enquiry.gym_id == ctx.gym_id, Enquiry.enquiry_date >= start,
                                                  Enquiry.enquiry_date <= end)))
    by_status = Counter(e.status for e in leads)
    by_source = defaultdict(lambda: [0, 0])
    for e in leads:
        by_source[e.source][0] += 1
        by_source[e.source][1] += e.status == "converted"
    conv = by_status.get("converted", 0)
    return {"summary": {"enquiries": len(leads), "converted": conv,
                        "conversion_rate": round(conv / len(leads) * 100, 1) if leads else None},
            "by_status": [{"status": k, "count": v} for k, v in sorted(by_status.items())],
            "by_source": [{"source": k, "enquiries": v[0], "converted": v[1]} for k, v in sorted(by_source.items())]}


def staff_performance(db, ctx, start, end) -> dict:
    lo, hi = _bounds(ctx, start, end)
    staff = list(db.execute(select(GymUser.id, User.full_name).join(User, User.id == GymUser.user_id)
                            .where(GymUser.gym_id == ctx.gym_id, GymUser.role.in_(("owner", "staff")))).all())
    pay_map = {r[0]: (r[1], money(r[2])) for r in db.execute(
        select(Payment.recorded_by, func.count(), func.coalesce(func.sum(Payment.amount), 0))
        .where(Payment.gym_id == ctx.gym_id, Payment.status == "completed",
               Payment.paid_at >= lo, Payment.paid_at < hi)
        .group_by(Payment.recorded_by)
    ).all()}
    sub_map = dict(db.execute(
        select(MemberSubscription.created_by, func.count())
        .where(MemberSubscription.gym_id == ctx.gym_id,
               MemberSubscription.created_at >= lo, MemberSubscription.created_at < hi)
        .group_by(MemberSubscription.created_by)
    ).all())
    att_map = dict(db.execute(
        select(Attendance.recorded_by, func.count())
        .where(Attendance.gym_id == ctx.gym_id, Attendance.check_in_at >= lo, Attendance.check_in_at < hi)
        .group_by(Attendance.recorded_by)
    ).all())
    enq_assigned = dict(db.execute(
        select(Enquiry.assigned_to, func.count())
        .where(Enquiry.gym_id == ctx.gym_id, Enquiry.enquiry_date >= start, Enquiry.enquiry_date <= end)
        .group_by(Enquiry.assigned_to)
    ).all())
    enq_conv = dict(db.execute(
        select(Enquiry.assigned_to, func.count())
        .where(Enquiry.gym_id == ctx.gym_id, Enquiry.status == "converted",
               Enquiry.enquiry_date >= start, Enquiry.enquiry_date <= end)
        .group_by(Enquiry.assigned_to)
    ).all())
    rows = []
    for gu_id, name in staff:
        pc, pa = pay_map.get(gu_id, (0, ZERO))
        rows.append({"staff": name, "payments_recorded": pc, "amount_collected": pa,
                     "memberships_sold": sub_map.get(gu_id, 0), "check_ins_recorded": att_map.get(gu_id, 0),
                     "enquiries_assigned": enq_assigned.get(gu_id, 0), "enquiries_converted": enq_conv.get(gu_id, 0)})
    return {"rows": rows}


def expense_report(db, ctx, start, end) -> dict:
    exps = list(db.scalars(select(Expense).where(Expense.gym_id == ctx.gym_id, Expense.is_voided.is_(False),
                                                 Expense.expense_date >= start, Expense.expense_date <= end)
                           .order_by(Expense.expense_date.desc())))
    by_cat = defaultdict(lambda: ZERO)
    for e in exps:
        by_cat[e.category] += e.amount
    return {"summary": {"total": money(sum((e.amount for e in exps), ZERO)), "count": len(exps)},
            "by_category": [{"category": k, "amount": money(v)} for k, v in sorted(by_cat.items())],
            "rows": [{"date": e.expense_date, "category": e.category, "amount": e.amount,
                      "description": e.description, "method": e.payment_method} for e in exps]}


def profit_overview(db, ctx, start, end) -> dict:
    coll = collection_report(db, ctx, start, end)["summary"]
    expenses = expense_report(db, ctx, start, end)["summary"]["total"]
    payroll_paid = money(db.scalar(select(func.coalesce(func.sum(Payroll.net_amount), 0)).where(
        Payroll.gym_id == ctx.gym_id, Payroll.status == "paid",
        Payroll.paid_at >= _bounds(ctx, start, end)[0], Payroll.paid_at < _bounds(ctx, start, end)[1])))
    recognized = recognized_revenue(db, ctx, start, end)
    return {"summary": {
        "recognized_revenue": recognized, "net_collections": coll["net_collections"], "expenses": expenses,
        "payroll_paid": payroll_paid,
        "operating_result": recognized - expenses - payroll_paid,
        "net_cash_flow": coll["net_collections"] - expenses - payroll_paid},
        "notes": "Operating result = recognized revenue - expenses - payroll paid (simplified, pre-tax). "
                 "Net cash flow = net collections - expenses - payroll paid."}


REPORTS = {
    "collections": collection_report, "revenue": revenue_report, "memberships": membership_report,
    "renewals": renewal_report, "attendance": attendance_report, "leads": lead_report,
    "staff-performance": staff_performance, "expenses": expense_report, "profit": profit_overview,
}


def to_csv(name: str, data: dict) -> str:
    if name == "outstanding":
        rows = data["rows"]
    else:
        rows = data.get("rows") or data.get("by_category") or data.get("by_status") or data.get("monthly") \
            or data.get("daily") or [data.get("summary", {})]
    buf = io.StringIO()
    if rows:
        w = csv.DictWriter(buf, fieldnames=list(rows[0].keys()))
        w.writeheader()
        for r in rows:
            w.writerow({k: (_csv_safe(v)) for k, v in r.items()})
    return buf.getvalue()


def _csv_safe(v):
    s = "" if v is None else str(v)
    # Prevent CSV/formula injection when opened in spreadsheet software.
    return "'" + s if s[:1] in ("=", "+", "-", "@") and not _is_number(s) else s


def _is_number(s: str) -> bool:
    try:
        float(s)
        return True
    except ValueError:
        return False
