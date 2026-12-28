import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_perm
from app.core.entitlements import require_feature
from app.database.session import get_db
from app.models import MemberWorkoutAssignment, WorkoutPlan
from app.repositories.base import get_scoped, scoped
from app.schemas.gym import AssignmentIn, AssignmentOut, WorkoutPlanIn, WorkoutPlanOut
from app.services import workout_service as svc

router = APIRouter(prefix="/workouts", tags=["workouts"], dependencies=[Depends(require_feature("workouts"))])
PERM = "workouts.manage"


@router.get("/plans", response_model=list[WorkoutPlanOut])
def plans(include_inactive: bool = False, ctx: TenantContext = Depends(require_perm(PERM)),
          db: Session = Depends(get_db)):
    stmt = scoped(WorkoutPlan, ctx.gym_id).order_by(WorkoutPlan.name)
    if not include_inactive:
        stmt = stmt.where(WorkoutPlan.is_active.is_(True))
    return list(db.scalars(stmt))


@router.post("/plans", response_model=WorkoutPlanOut, status_code=201)
def create(body: WorkoutPlanIn, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
           db: Session = Depends(get_db)):
    return svc.create_plan(db, ctx, body)


@router.get("/plans/{plan_id}", response_model=WorkoutPlanOut)
def get_plan(plan_id: uuid.UUID, ctx: TenantContext = Depends(require_perm(PERM)), db: Session = Depends(get_db)):
    return get_scoped(db, WorkoutPlan, plan_id, ctx.gym_id, label="Workout plan")


@router.put("/plans/{plan_id}", response_model=WorkoutPlanOut)
def update(plan_id: uuid.UUID, body: WorkoutPlanIn, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
           db: Session = Depends(get_db)):
    return svc.update_plan(db, ctx, plan_id, body)


@router.post("/plans/{plan_id}/archive", response_model=WorkoutPlanOut)
def archive(plan_id: uuid.UUID, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
            db: Session = Depends(get_db)):
    return svc.set_plan_active(db, ctx, plan_id, False)


@router.post("/assignments", response_model=AssignmentOut, status_code=201)
def assign(body: AssignmentIn, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
           db: Session = Depends(get_db)):
    return svc.assign(db, ctx, body)


@router.get("/assignments", response_model=list[AssignmentOut])
def assignments(member_id: uuid.UUID | None = None, ctx: TenantContext = Depends(require_perm(PERM)),
                db: Session = Depends(get_db)):
    stmt = select(MemberWorkoutAssignment).where(MemberWorkoutAssignment.gym_id == ctx.gym_id,
                                                 MemberWorkoutAssignment.is_active.is_(True))
    if member_id:
        stmt = stmt.where(MemberWorkoutAssignment.member_id == member_id)
    return list(db.scalars(stmt.order_by(MemberWorkoutAssignment.created_at.desc())))
