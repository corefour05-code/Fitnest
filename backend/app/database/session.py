import time
from collections.abc import Iterator

from sqlalchemy import create_engine, event, exc
from sqlalchemy.orm import Session, sessionmaker

from app.core.config import get_settings

IDLE_PING_SECONDS = 60


def build_engine(url: str):
    if url.startswith("sqlite"):
        engine = create_engine(url, connect_args={"check_same_thread": False})

        @event.listens_for(engine, "connect")
        def _fk_on(dbapi_conn, _):  # enforce foreign keys on SQLite (dev/tests)
            dbapi_conn.execute("PRAGMA foreign_keys=ON")

        return engine
    s = get_settings()
    # No pool_pre_ping: it costs one extra database round trip on *every* request. Instead a connection is
    # pinged only when it has sat idle long enough to have possibly been dropped (Neon suspends idle
    # computes and its pooler closes idle clients). Busy traffic pays nothing.
    engine = create_engine(url, pool_size=s.db_pool_size, max_overflow=s.db_max_overflow, pool_recycle=280)

    @event.listens_for(engine, "checkin")
    def _mark_used(_dbapi_conn, record):
        record.info["last_used"] = time.monotonic()

    @event.listens_for(engine, "checkout")
    def _ping_if_idle(dbapi_conn, record, _proxy):
        last = record.info.get("last_used")
        if last is None or time.monotonic() - last < IDLE_PING_SECONDS:
            return
        try:
            cur = dbapi_conn.cursor()
            cur.execute("SELECT 1")
            cur.close()
        except Exception as e:  # stale: the pool discards it and retries with a fresh connection
            raise exc.DisconnectionError() from e

    return engine


engine = build_engine(get_settings().database_url)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


def get_db() -> Iterator[Session]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
