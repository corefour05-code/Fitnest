"""Gym profile, settings and onboarding (owner)."""
from fastapi import APIRouter, Depends, File, UploadFile
from sqlalchemy import func, select
from sqlalchemy.orm import Session, joinedload

from app.core.config import get_settings
from app.core.crypto import create_gym_qr_token
from app.core.deps import TenantContext, get_tenant, require_owner, require_perm
from app.core.entitlements import require_feature
from app.database.session import get_db
from app.integrations.storage.storage import upload
from app.models import GymUser, MembershipPlan, StaffProfile
from app.schemas.gym import GymOut, GymSettingsUpdate, GymUpdate
from app.services.common import audit

router = APIRouter(prefix="/gym", tags=["gym"])


@router.get("", response_model=GymOut)
def get_gym(ctx: TenantContext = Depends(get_tenant)):
    return ctx.gym


@router.patch("", response_model=GymOut)
def update_gym(body: GymUpdate, ctx: TenantContext = Depends(require_owner(write=True)),
               db: Session = Depends(get_db)):
    changes = body.model_dump(exclude_unset=True)
    for k, v in changes.items():
        setattr(ctx.gym, k, v.lower() if k == "email" and v else v)
    audit(db, action="gym.updated", entity_type="gym", entity_id=ctx.gym_id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes=changes)
    db.commit()
    return ctx.gym


@router.patch("/settings", response_model=GymOut)
def update_settings(body: GymSettingsUpdate, ctx: TenantContext = Depends(require_owner(write=True)),
                    db: Session = Depends(get_db)):
    settings = dict(ctx.gym.settings or {})
    settings.update(body.model_dump(exclude_unset=True))
    ctx.gym.settings = settings
    db.commit()
    return ctx.gym


@router.post("/logo", response_model=GymOut)
async def upload_logo(file: UploadFile = File(...), ctx: TenantContext = Depends(require_owner(write=True)),
                      db: Session = Depends(get_db)):
    content = await file.read(get_settings().max_upload_bytes + 1)
    ctx.gym.logo_url = upload(content, prefix=f"gyms/{ctx.gym_id}/logo")
    db.commit()
    return ctx.gym


@router.get("/onboarding")
def onboarding(ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    """Guided setup checklist, derived from real data."""
    g = ctx.gym
    plans = db.scalar(select(func.count()).select_from(MembershipPlan).where(MembershipPlan.gym_id == g.id))
    staff = db.scalar(select(func.count()).select_from(StaffProfile).where(StaffProfile.gym_id == g.id))
    settings = g.settings or {}
    steps = [
        {"key": "profile", "label": "Complete gym profile", "done": bool(g.address and g.city and g.phone)},
        {"key": "plans", "label": "Create membership plans", "done": plans > 0},
        {"key": "staff", "label": "Add staff accounts", "done": staff > 0, "optional": True},
        {"key": "payments", "label": "Review payment settings", "done": "receipt_footer" in settings,
         "optional": True},
        {"key": "notifications", "label": "Configure reminders", "done": "expiry_reminder_days" in settings,
         "optional": True},
    ]
    return {"completed": g.onboarding_completed, "steps": steps}


@router.post("/onboarding/complete")
def complete_onboarding(ctx: TenantContext = Depends(require_owner(write=True)), db: Session = Depends(get_db)):
    ctx.gym.onboarding_completed = True
    db.commit()
    return {"completed": True}


@router.get("/team")
def team(ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    """Owner + active staff (for trainer and assignee pickers). Members cannot list the team."""
    if ctx.role == "member":
        from app.core.errors import Forbidden
        raise Forbidden("Not available")
    rows = db.scalars(select(GymUser).where(GymUser.gym_id == ctx.gym_id, GymUser.role.in_(("owner", "staff")),
                                            GymUser.status == "active").options(joinedload(GymUser.user)))
    return [{"gym_user_id": gu.id, "name": gu.user.full_name, "role": gu.role} for gu in rows]


@router.get("/attendance-qr", dependencies=[Depends(require_feature("qr_attendance"))])
def attendance_qr(ctx: TenantContext = Depends(require_perm("attendance.view"))):
    """Permanent gym QR poster code for the owner/reception desk (never expires)."""
    return {
        "token": create_gym_qr_token(ctx.gym_id),
        "gym_name": ctx.gym.name,
        "gym_slug": ctx.gym.slug,
        "city": ctx.gym.city,
        "permanent": True,
    }
