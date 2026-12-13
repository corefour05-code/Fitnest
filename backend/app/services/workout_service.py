import uuid

from sqlalchemy import select, update
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, NotFound
from app.models import GymMember, GymUser, MemberWorkoutAssignment, WorkoutExercise, WorkoutPlan
from app.repositories.base import get_scoped
from app.services.common import audit, gym_today
from app.services.notification_service import notify_gym_user


def _set_exercises(plan: WorkoutPlan, gym_id, exercises) -> None:
    plan.exercises.clear()
    counters: dict[int, int] = {}
    for ex in exercises:
        pos = counters.get(ex.day_of_week, 0)
        counters[ex.day_of_week] = pos + 1
        plan.exercises.append(WorkoutExercise(gym_id=gym_id, position=pos, **ex.model_dump()))


def create_plan(db: Session, ctx: TenantContext, data) -> WorkoutPlan:
    plan = WorkoutPlan(gym_id=ctx.gym_id, name=data.name, goal=data.goal, level=data.level,
                       description=data.description, created_by=ctx.gym_user.id)
    _set_exercises(plan, ctx.gym_id, data.exercises)
    db.add(plan)
    db.commit()
    return plan


def update_plan(db: Session, ctx: TenantContext, plan_id: uuid.UUID, data) -> WorkoutPlan:
    plan = get_scoped(db, WorkoutPlan, plan_id, ctx.gym_id, label="Workout plan")
    plan.name, plan.goal, plan.level, plan.description = data.name, data.goal, data.level, data.description
    _set_exercises(plan, ctx.gym_id, data.exercises)
    db.commit()
    return plan


def set_plan_active(db: Session, ctx: TenantContext, plan_id: uuid.UUID, active: bool) -> WorkoutPlan:
    plan = get_scoped(db, WorkoutPlan, plan_id, ctx.gym_id, label="Workout plan")
    plan.is_active = active
    db.commit()
    return plan


def assign(db: Session, ctx: TenantContext, data) -> MemberWorkoutAssignment:
    member = get_scoped(db, GymMember, data.member_id, ctx.gym_id, label="Member")
    plan = get_scoped(db, WorkoutPlan, data.plan_id, ctx.gym_id, label="Workout plan")
    if not plan.is_active:
        raise AppError("This workout plan is inactive", code="plan_inactive")
    start = data.start_date or gym_today(ctx.gym)
    if data.end_date and data.end_date < start:
        raise AppError("End date must be after start date", code="invalid_dates")
    # One active plan per member at a time.
    db.execute(update(MemberWorkoutAssignment).where(MemberWorkoutAssignment.member_id == member.id,
                                                     MemberWorkoutAssignment.is_active.is_(True))
               .values(is_active=False))
    a = MemberWorkoutAssignment(gym_id=ctx.gym_id, member_id=member.id, plan_id=plan.id,
                                trainer_id=ctx.gym_user.id, start_date=start, end_date=data.end_date,
                                trainer_notes=data.trainer_notes)
    db.add(a)
    db.flush()
    audit(db, action="workout.assigned", entity_type="member_workout_assignment", entity_id=a.id,
          gym_id=ctx.gym_id, actor_user_id=ctx.user.id, changes={"member": member.id, "plan": plan.name})
    if member.gym_user_id:
        notify_gym_user(db, ctx.gym_id, member.gym_user_id, "workout", "New workout plan",
                        f"{plan.name} has been assigned to you.", dedupe_key=f"workout:{a.id}")
    db.commit()
    return a


def active_assignment(db: Session, gym_id, member_id) -> MemberWorkoutAssignment | None:
    return db.scalar(select(MemberWorkoutAssignment).where(MemberWorkoutAssignment.gym_id == gym_id,
                                                           MemberWorkoutAssignment.member_id == member_id,
                                                           MemberWorkoutAssignment.is_active.is_(True))
                     .order_by(MemberWorkoutAssignment.created_at.desc()))


def trainer_info(db: Session, trainer_gym_user_id) -> dict | None:
    if not trainer_gym_user_id:
        return None
    gu = db.get(GymUser, trainer_gym_user_id)
    if not gu:
        raise NotFound("Trainer not found")
    return {"name": gu.user.full_name, "phone": gu.user.phone}
