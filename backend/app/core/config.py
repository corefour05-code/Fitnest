"""Application configuration loaded exclusively from environment variables.

No secret has a usable default in production: `Settings.validate_for_production`
refuses to start when required secrets are missing.
"""
from functools import lru_cache

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    # Branding — product name is configurable so the platform can be rebranded.
    app_name: str = "Fitnest"
    environment: str = Field(default="development", description="development | test | production")
    debug: bool = False
    api_v1_prefix: str = "/api/v1"

    # Database (Neon PostgreSQL in production; use the *pooled* connection string for app traffic)
    database_url: str = "sqlite:///./fitnest_dev.db"
    db_pool_size: int = 5
    db_max_overflow: int = 5

    # Auth
    jwt_secret: str = "dev-only-insecure-secret-change-me"
    jwt_algorithm: str = "HS256"
    access_token_ttl_minutes: int = 15
    refresh_token_ttl_days: int = 30
    password_reset_code_ttl_minutes: int = 15
    max_failed_logins: int = 5
    lockout_minutes: int = 15

    # Rate limiting (per process; use a shared store such as Redis when running >1 instance)
    login_rate_limit_per_minute: int = 10
    otp_rate_limit_per_hour: int = 5

    # CORS — comma separated list of allowed origins
    cors_origins: str = "http://localhost:3000"

    # Payments — gym member payments are recorded manually. Fitnest SaaS billing uses
    # simulation mode only while PAYMENT_PROVIDER=none (automatically disabled once a gateway is set).
    payment_provider: str = "none"  # none | razorpay | cashfree
    simulated_payments_enabled: bool | None = None
    razorpay_key_id: str = ""
    razorpay_key_secret: str = ""
    razorpay_webhook_secret: str = ""
    cashfree_app_id: str = ""
    cashfree_secret_key: str = ""
    cashfree_webhook_secret: str = ""

    # Notifications
    fcm_enabled: bool = False
    fcm_service_account_json: str = ""  # JSON string of a Firebase service account
    email_provider: str = "none"  # none | smtp
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from: str = ""

    # Object storage (customer uploads must not live on ephemeral disk)
    storage_provider: str = "none"  # none | s3
    s3_bucket: str = ""
    s3_region: str = ""
    s3_endpoint_url: str = ""
    s3_access_key_id: str = ""
    s3_secret_access_key: str = ""
    max_upload_bytes: int = 5 * 1024 * 1024

    # Scheduled jobs are triggered by an external scheduler (Render cron) using this token.
    cron_token: str = ""

    # AI assistant for gym owners (Sarvam AI). Disabled until SARVAM_API_KEY is set.
    sarvam_api_key: str = ""
    sarvam_base_url: str = "https://api.sarvam.ai"
    sarvam_chat_model: str = "sarvam-105b"
    sarvam_reasoning_effort: str = "low"           # none | low | medium | high: lower is faster
    sarvam_stt_model: str = "saaras:v4"
    sarvam_tts_model: str = "bulbul:v3"
    sarvam_tts_speaker: str = "shubh"               # pick one with: python -m app.tasks.run voice-samples
    sarvam_tts_speakers: dict[str, str] = {}        # optional per-language override, JSON: {"ta-IN": "..."}
    sarvam_tts_pace: float = 1.0
    assistant_daily_limit: int = 200                # questions per gym per day

    @property
    def assistant_enabled(self) -> bool:
        return bool(self.sarvam_api_key)

    @property
    def allow_simulated_payments(self) -> bool:
        if self.simulated_payments_enabled is not None:
            return self.simulated_payments_enabled
        return self.payment_provider == "none"

    @field_validator("database_url")
    @classmethod
    def normalize_db_url(cls, v: str) -> str:
        # Neon/Render hand out postgres:// or postgresql:// URLs; pin the psycopg2 driver.
        if v.startswith("postgres://"):
            v = "postgresql://" + v[len("postgres://"):]
        if v.startswith("postgresql://"):
            v = "postgresql+psycopg2://" + v[len("postgresql://"):]
        return v

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]

    @property
    def is_production(self) -> bool:
        return self.environment == "production"

    def validate_for_production(self) -> None:
        if not self.is_production:
            return
        problems = []
        if self.jwt_secret.startswith("dev-only") or len(self.jwt_secret) < 32:
            problems.append("JWT_SECRET must be set to a random value of at least 32 characters")
        if self.database_url.startswith("sqlite"):
            problems.append("DATABASE_URL must point to PostgreSQL in production")
        if self.debug:
            problems.append("DEBUG must be false in production")
        if problems:
            raise RuntimeError("Invalid production configuration: " + "; ".join(problems))


@lru_cache
def get_settings() -> Settings:
    return Settings()
