from datetime import date
from decimal import Decimal
from typing import Literal

from fastapi import APIRouter, Depends
from fastapi.responses import PlainTextResponse
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_perm
from app.core.entitlements import BASIC_REPORTS, EXPENSE_REPORTS, check_feature
from app.core.errors import NotFound
from app.database.session import get_db
from app.services import report_service as rs

router = APIRouter(prefix="/reports", tags=["reports"])


def _check_report_access(ctx: TenantContext, name: str) -> None:
    if name in EXPENSE_REPORTS:
        check_feature(ctx, "expenses")
    elif name not in BASIC_REPORTS:
        check_feature(ctx, "advanced_reports")


Preset = Literal["today", "week", "month", "year", "custom"] | None


@router.get("/dashboard")
def dashboard(preset: Preset = None, start: date | None = None, end: date | None = None,
              ctx: TenantContext = Depends(require_perm("reports.view")), db: Session = Depends(get_db)):
    s, e = rs.resolve_range(ctx, preset, start, end)
    return rs.dashboard(db, ctx, s, e)


@router.get("/outstanding")
def outstanding(ctx: TenantContext = Depends(require_perm("reports.view")), db: Session = Depends(get_db)):
    rows = rs.outstanding_rows(db, ctx)
    return {"summary": {"total": sum((r["balance_due"] for r in rows), Decimal("0.00")), "count": len(rows)}, "rows": rows}


@router.get("/{name}")
def report(name: str, preset: Preset = None, start: date | None = None, end: date | None = None,
           ctx: TenantContext = Depends(require_perm("reports.view")), db: Session = Depends(get_db)):
    fn = rs.REPORTS.get(name)
    if not fn:
        raise NotFound("Unknown report")
    _check_report_access(ctx, name)
    s, e = rs.resolve_range(ctx, preset, start, end)
    return {"range": {"start": s, "end": e}, **fn(db, ctx, s, e)}


@router.get("/{name}/export.csv", response_class=PlainTextResponse)
def export(name: str, preset: Preset = None, start: date | None = None, end: date | None = None,
           ctx: TenantContext = Depends(require_perm("reports.view")), db: Session = Depends(get_db)):
    check_feature(ctx, "advanced_reports")  # CSV export
    if name != "outstanding":
        _check_report_access(ctx, name)
    if name == "outstanding":
        data = {"rows": rs.outstanding_rows(db, ctx)}
        s = e = None
    else:
        fn = rs.REPORTS.get(name)
        if not fn:
            raise NotFound("Unknown report")
        s, e = rs.resolve_range(ctx, preset, start, end)
        data = fn(db, ctx, s, e)
    fname = f"{name}-{s or 'current'}-{e or ''}.csv".replace("--", "-")
    return PlainTextResponse(rs.to_csv(name, data), media_type="text/csv",
                             headers={"Content-Disposition": f'attachment; filename="{fname}"'})
