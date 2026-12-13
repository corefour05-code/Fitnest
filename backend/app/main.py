import logging
import time
import uuid
from decimal import Decimal

from fastapi.responses import JSONResponse
from fastapi import FastAPI, Request, encoders
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import text

from app.api.v1.router import api_router
from app.core.config import get_settings
from app.core.errors import register_error_handlers
from app.database.session import engine

settings = get_settings()
settings.validate_for_production()

# Money is always serialised as an exact decimal string ("1400.00"), never a binary float.
encoders.ENCODERS_BY_TYPE[Decimal] = str

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
log = logging.getLogger("fitnest")

app = FastAPI(
    title=f"{settings.app_name} API",
    version="1.0.0",
    description="Multi-tenant gym management platform API. Authenticate with `POST /api/v1/auth/login`, "
                "then send `Authorization: Bearer <access_token>`.",
    docs_url="/docs" if not settings.is_production else None,  # public docs disabled in production
    redoc_url="/redoc" if not settings.is_production else None,
    openapi_url="/openapi.json" if not settings.is_production else None,
)
app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origin_list, allow_credentials=False,
                   allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
                   allow_headers=["Authorization", "Content-Type"])
register_error_handlers(app)


@app.middleware("http")
async def request_context(request: Request, call_next):
    rid = request.headers.get("x-request-id") or uuid.uuid4().hex[:12]
    start = time.perf_counter()
    response = await call_next(request)
    response.headers["X-Request-ID"] = rid
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "no-referrer"
    if settings.is_production:
        response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    log.info("%s %s %s %.0fms rid=%s", request.method, request.url.path, response.status_code,
             (time.perf_counter() - start) * 1000, rid)
    return response


@app.api_route("/ping", methods=["GET", "HEAD"], tags=["health"])
def ping():
    """Keep-alive for uptime monitors. Does not touch the database, so the database can still auto-suspend."""
    return {"status": "ok"}


@app.get("/health", tags=["health"])
def health():
    """Liveness + database check for Render and UptimeRobot. Exposes no configuration."""
    try:
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
        db_ok = True
    except Exception:
        db_ok = False
    body = {"status": "ok" if db_ok else "degraded", "database": "ok" if db_ok else "unavailable"}
    # 503 lets UptimeRobot alert when the database is unreachable.
    return body if db_ok else JSONResponse(body, status_code=503)


app.include_router(api_router, prefix=settings.api_v1_prefix)
