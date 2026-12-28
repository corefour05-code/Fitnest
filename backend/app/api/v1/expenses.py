import uuid
from datetime import date

from fastapi import APIRouter, Depends, File, UploadFile
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.entitlements import require_feature
from app.core.deps import TenantContext, require_perm
from app.database.session import get_db
from app.integrations.storage.storage import upload
from app.models import Expense
from app.repositories.base import get_scoped, paginate, scoped
from app.schemas.common import Page
from app.schemas.gym import ExpenseIn, ExpenseOut, ReasonIn
from app.services.common import audit

router = APIRouter(prefix="/expenses", tags=["expenses"], dependencies=[Depends(require_feature("expenses"))])


@router.get("", response_model=Page[ExpenseOut])
def list_expenses(category: str | None = None, start: date | None = None, end: date | None = None,
                  include_voided: bool = False, page: int = 1, page_size: int = 25,
                  ctx: TenantContext = Depends(require_perm("expenses.view")), db: Session = Depends(get_db)):
    stmt = scoped(Expense, ctx.gym_id)
    if not include_voided:
        stmt = stmt.where(Expense.is_voided.is_(False))
    if category:
        stmt = stmt.where(Expense.category == category)
    if start:
        stmt = stmt.where(Expense.expense_date >= start)
    if end:
        stmt = stmt.where(Expense.expense_date <= end)
    return paginate(db, stmt.order_by(Expense.expense_date.desc(), Expense.created_at.desc()), page, page_size)


@router.post("", response_model=ExpenseOut, status_code=201)
def create(body: ExpenseIn, ctx: TenantContext = Depends(require_perm("expenses.manage", write=True)),
           db: Session = Depends(get_db)):
    e = Expense(gym_id=ctx.gym_id, recorded_by=ctx.gym_user.id, **body.model_dump())
    db.add(e)
    db.flush()
    audit(db, action="expense.created", entity_type="expense", entity_id=e.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes=body.model_dump())
    db.commit()
    return e


@router.post("/{expense_id}/void", response_model=ExpenseOut)
def void(expense_id: uuid.UUID, body: ReasonIn,
         ctx: TenantContext = Depends(require_perm("expenses.manage", write=True)), db: Session = Depends(get_db)):
    e = get_scoped(db, Expense, expense_id, ctx.gym_id, label="Expense")
    e.is_voided, e.void_reason = True, body.reason
    audit(db, action="expense.voided", entity_type="expense", entity_id=e.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"reason": body.reason})
    db.commit()
    return e


@router.post("/{expense_id}/attachment", response_model=ExpenseOut)
async def attach(expense_id: uuid.UUID, file: UploadFile = File(...),
                 ctx: TenantContext = Depends(require_perm("expenses.manage", write=True)),
                 db: Session = Depends(get_db)):
    e = get_scoped(db, Expense, expense_id, ctx.gym_id, label="Expense")
    data = await file.read(get_settings().max_upload_bytes + 1)
    e.attachment_url = upload(data, prefix=f"gyms/{ctx.gym_id}/expenses")
    db.commit()
    return e
