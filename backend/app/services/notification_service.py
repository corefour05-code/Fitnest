"""In-app notifications with optional push. Dedupe keys make scheduled jobs idempotent."""
import logging
import uuid
from datetime import timedelta

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.integrations.notifications.messaging import push_sender
from app.models import (Announcement, DeviceToken, Gym, GymMember, GymSubscription, GymUser, MemberSubscription,
                        Notification, NotificationPreference)
from app.services.common import gym_today
from app.services.membership_service import balance_due, financials

log = logging.getLogger(__name__)

CATEGORIES = ("membership", "payment", "attendance", "workout", "announcement", "reminder", "system")


def notify_gym_user(db: Session, gym_id: uuid.UUID, gym_user_id: uuid.UUID, category: str, title: str, body: str,
                    *, data: dict | None = None, dedupe_key: str | None = None) -> Notification | None:
    """Adds an in-app notification (caller commits). Returns None if suppressed or a duplicate."""
    pref = db.scalar(select(NotificationPreference).where(NotificationPreference.gym_user_id == gym_user_id,
                                                          NotificationPreference.category == category))
    if pref and not pref.in_app_enabled and not pref.push_enabled:
        return None
    if dedupe_key and db.scalar(select(Notification.id).where(Notification.recipient_id == gym_user_id,
                                                              Notification.dedupe_key == dedupe_key)):
        return None
    n = Notification(gym_id=gym_id, recipient_id=gym_user_id, category=category, title=title[:140],
                     body=body[:500], data=data or {}, dedupe_key=dedupe_key)
    try:
        with db.begin_nested():
            db.add(n)
            db.flush()
    except IntegrityError:
        return None  # concurrent duplicate
    if not pref or pref.push_enabled:
        gu = db.get(GymUser, gym_user_id)
        tokens = list(db.scalars(select(DeviceToken.token).where(DeviceToken.user_id == gu.user_id)))
        n.push_status = push_sender().send(tokens, title, body, {"category": category, **(data or {})})
    else:
        n.push_status = "disabled"
    return n


def publish_announcement(db: Session, ctx, data, background=None) -> Announcement:
    """Creates everyone's in-app notification in a few queries, then sends phone pushes after the response
    (when `background` is given), so a gym with hundreds of members doesn't time out."""
    a = Announcement(gym_id=ctx.gym_id, title=data.title, body=data.body, audience=data.audience,
                     created_by=ctx.gym_user.id)
    db.add(a)
    db.flush()
    roles = {"members": ["member"], "staff": ["staff"], "all": ["member", "staff"]}[data.audience]
    recipients = select(GymUser.id).where(GymUser.gym_id == ctx.gym_id, GymUser.role.in_(roles),
                                          GymUser.status == "active")
    rows = db.execute(select(GymUser.id, GymUser.user_id).where(GymUser.id.in_(recipients))).all()
    prefs = {p.gym_user_id: p for p in db.scalars(select(NotificationPreference).where(
        NotificationPreference.gym_user_id.in_(recipients), NotificationPreference.category == "announcement"))}
    can_push = push_sender().enabled
    key = f"announcement:{a.id}"
    push_users: list[uuid.UUID] = []
    for gu_id, user_id in rows:
        p = prefs.get(gu_id)
        if p and not p.in_app_enabled and not p.push_enabled:
            continue
        wants_push = p is None or p.push_enabled
        db.add(Notification(gym_id=ctx.gym_id, recipient_id=gu_id, category="announcement", title=data.title[:140],
                            body=data.body[:500], data={"announcement_id": str(a.id)}, dedupe_key=key,
                            push_status="queued" if wants_push and can_push else "disabled"))
        if wants_push and can_push:
            push_users.append(user_id)
    db.commit()
    if push_users:
        if background is not None:
            background.add_task(send_announcement_push, a.id, push_users, data.title, data.body)
        else:
            send_announcement_push(a.id, push_users, data.title, data.body)
    return a


def send_announcement_push(announcement_id: uuid.UUID, user_ids: list[uuid.UUID], title: str, body: str) -> None:
    """Runs after the response: pushes to every device, records per-person status, removes dead tokens."""
    from sqlalchemy import delete, update

    from app.database.session import SessionLocal
    db = SessionLocal()
    try:
        owners: dict[str, uuid.UUID] = {}
        for i in range(0, len(user_ids), 1000):
            for tok, uid in db.execute(select(DeviceToken.token, DeviceToken.user_id)
                                       .where(DeviceToken.user_id.in_(user_ids[i:i + 1000]))):
                owners[tok] = uid
        ok, dead = push_sender().send_many(list(owners), title, body,
                                           {"category": "announcement", "announcement_id": str(announcement_id)})
        reached = {owners[t] for t in ok}
        key = f"announcement:{announcement_id}"
        rows = db.execute(select(Notification.recipient_id, GymUser.user_id)
                          .join(GymUser, GymUser.id == Notification.recipient_id)
                          .where(Notification.dedupe_key == key)).all()
        has_device = set(owners.values())
        for status, ids in (("sent", [g for g, u in rows if u in reached]),
                            ("failed", [g for g, u in rows if u in has_device and u not in reached])):
            for i in range(0, len(ids), 1000):
                db.execute(update(Notification).where(Notification.dedupe_key == key,
                                                      Notification.recipient_id.in_(ids[i:i + 1000]))
                           .values(push_status=status))
        db.execute(update(Notification).where(Notification.dedupe_key == key, Notification.push_status == "queued")
                   .values(push_status="not_sent"))  # no app installed / never signed in on a phone
        if dead:
            db.execute(delete(DeviceToken).where(DeviceToken.token.in_(list(dead))))
        db.commit()
    except Exception:
        log.exception("announcement push failed")
        db.rollback()
    finally:
        db.close()


def owner_ids(db: Session, gym_id: uuid.UUID) -> list[uuid.UUID]:
    return list(db.scalars(select(GymUser.id).where(GymUser.gym_id == gym_id, GymUser.role == "owner",
                                                    GymUser.status == "active")))


def run_daily_reminders(db: Session) -> dict:
    """Expiry & pending-payment reminders for every active gym. Safe to run repeatedly."""
    from app.services.membership_service import refresh_all_statuses
    sent = 0
    status_changes = 0
    for gym in db.scalars(select(Gym).where(Gym.status == "active")):
        today = gym_today(gym)
        status_changes += refresh_all_statuses(db, gym)
        days_list = (gym.settings or {}).get("expiry_reminder_days") or [7, 3, 1, 0]
        for days in days_list:
            target = today + timedelta(days=int(days))
            subs = list(db.scalars(select(MemberSubscription).where(
                MemberSubscription.gym_id == gym.id, MemberSubscription.status == "active",
                MemberSubscription.end_date == target)))
            m_map = {m.id: m for m in db.scalars(select(GymMember).where(
                GymMember.id.in_({s.member_id for s in subs})))} if subs else {}
            for sub in subs:
                m = m_map.get(sub.member_id)
                if m and m.gym_user_id and not m.is_archived:
                    when = "today" if days == 0 else f"in {days} day{'s' if days != 1 else ''}"
                    if notify_gym_user(db, gym.id, m.gym_user_id, "reminder", "Membership expiring",
                                       f"Your {sub.plan_name} membership ends {when} ({sub.end_date:%d %b %Y}).",
                                       dedupe_key=f"expiry:{sub.id}:{days}"):
                        sent += 1
        if (gym.settings or {}).get("payment_reminders_enabled", True):
            subs = list(db.scalars(select(MemberSubscription).where(
                MemberSubscription.gym_id == gym.id, MemberSubscription.status.in_(("active", "frozen")))))
            fin = financials(db, [s.id for s in subs])
            owing = [(sub, balance_due(sub, fin[sub.id][0])) for sub in subs]
            owing = [(sub, due) for sub, due in owing if due > 0]
            m_map = {m.id: m for m in db.scalars(select(GymMember).where(
                GymMember.id.in_({s.member_id for s, _ in owing})))} if owing else {}
            for sub, due in owing:
                m = m_map.get(sub.member_id)
                if m and m.gym_user_id and not m.is_archived:
                    # At most one pending-balance reminder per membership per week.
                    week = today.isocalendar()
                    if notify_gym_user(db, gym.id, m.gym_user_id, "reminder", "Pending membership balance",
                                       f"You have {due} {gym.currency} pending for {sub.plan_name}.",
                                       dedupe_key=f"due:{sub.id}:{week[0]}-{week[1]}"):
                        sent += 1
        # Trial ending soon -> owners
        sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == gym.id))
        if sub and sub.status == "trial" and sub.trial_ends_at:
            left = (sub.trial_ends_at.date() - today).days
            if left in (7, 3, 1):
                for oid in owner_ids(db, gym.id):
                    notify_gym_user(db, gym.id, oid, "system", "Trial ending soon",
                                    f"Your Fitnest trial ends in {left} day(s). Choose a plan to keep full access.",
                                    dedupe_key=f"trial:{gym.id}:{left}")
    db.commit()
    return {"reminders_sent": sent, "member_status_changes": status_changes}
