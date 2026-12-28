"""Trainer workspace: "My clients" and personal-training workouts.

Any staff member or the owner can be a trainer. Access is limited to members assigned to the caller
(member.trainer_id), so a trainer never needs the general "members.view" permission for their clients.
Assigning trainers works on every plan; sending PT workouts needs the "workouts" feature (Standard+).
"""
import uuid

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_roles
from app.core.entitlements import require_feature
from app.core.errors import ReadOnlyWorkspace
from app.database.session import get_db
from app.schemas.gym import PtSessionIn, PtSessionUpdate
from app.services import trainer_service as ts

router = APIRouter(prefix="/trainer", tags=["trainer"])

team = require_roles("owner", "staff")


def _writable(ctx: TenantContext) -> TenantContext:
    if not ctx.write_allowed:
        raise ReadOnlyWorkspace("Your Fitnest subscription is inactive. The workspace is read-only.")
    return ctx


@router.get("/clients")
def clients(q: str | None = Query(None, max_length=100), ctx: TenantContext = Depends(team),
            db: Session = Depends(get_db)):
    """Members assigned to me. PT clients first."""
    return ts.my_clients(db, ctx, q)


@router.get("/clients/{member_id}")
def client(member_id: uuid.UUID, ctx: TenantContext = Depends(team), db: Session = Depends(get_db)):
    return ts.client_detail(db, ctx, member_id)


@router.post("/clients/{member_id}/sessions", status_code=201, dependencies=[Depends(require_feature("workouts"))])
def send_workout(member_id: uuid.UUID, body: PtSessionIn, ctx: TenantContext = Depends(team),
                 db: Session = Depends(get_db)):
    """Send a workout to a client for a day. The member is notified."""
    return ts.pt_session_out(db, ts.create_session(db, _writable(ctx), member_id, body))


@router.patch("/sessions/{session_id}", dependencies=[Depends(require_feature("workouts"))])
def edit_workout(session_id: uuid.UUID, body: PtSessionUpdate, ctx: TenantContext = Depends(team),
                 db: Session = Depends(get_db)):
    return ts.pt_session_out(db, ts.update_session(db, _writable(ctx), session_id, body))


@router.delete("/sessions/{session_id}", status_code=204, dependencies=[Depends(require_feature("workouts"))])
def delete_workout(session_id: uuid.UUID, ctx: TenantContext = Depends(team), db: Session = Depends(get_db)):
    ts.delete_session(db, _writable(ctx), session_id)
