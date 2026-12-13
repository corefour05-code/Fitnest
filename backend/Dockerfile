FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
RUN useradd --create-home fitnest && chown -R fitnest /app
USER fitnest
# Render injects PORT. Migrations + idempotent seed run before the server starts.
CMD ["sh", "-c", "alembic upgrade head && python -m app.tasks.run seed && uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips='*'"]
