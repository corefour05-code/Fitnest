"""Simple sliding-window rate limiter.

This is per-process. On Render with a single instance it is effective; when scaling
horizontally replace `_store` with a shared backend (e.g. Redis) behind the same interface.
"""
import threading
import time
from collections import defaultdict, deque

from app.core.errors import RateLimited


class RateLimiter:
    def __init__(self) -> None:
        self._store: dict[str, deque[float]] = defaultdict(deque)
        self._lock = threading.Lock()

    def hit(self, key: str, limit: int, window_seconds: int) -> None:
        now = time.monotonic()
        with self._lock:
            q = self._store[key]
            while q and q[0] <= now - window_seconds:
                q.popleft()
            if len(q) >= limit:
                raise RateLimited("Too many attempts. Please try again later.")
            q.append(now)

    def reset(self) -> None:
        with self._lock:
            self._store.clear()


limiter = RateLimiter()
