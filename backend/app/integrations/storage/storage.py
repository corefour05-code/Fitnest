"""Object storage abstraction for uploads (logos, expense attachments).

Render's filesystem is ephemeral, so uploads are never written to local disk in production.
Status: S3-compatible backend implemented; AWAITING CREDENTIALS (STORAGE_PROVIDER=s3 + S3_*).
"""
import uuid

from app.core.config import get_settings
from app.core.errors import AppError, IntegrationNotConfigured

ALLOWED_TYPES = {
    b"\x89PNG\r\n\x1a\n": ("image/png", "png"),
    b"\xff\xd8\xff": ("image/jpeg", "jpg"),
    b"%PDF-": ("application/pdf", "pdf"),
}


def sniff(content: bytes) -> tuple[str, str]:
    """Validate by magic bytes, not by client-supplied filename or content type."""
    for magic, info in ALLOWED_TYPES.items():
        if content.startswith(magic):
            return info
    raise AppError("Only PNG, JPEG or PDF files are allowed", code="invalid_file_type")


def upload(content: bytes, *, prefix: str) -> str:
    s = get_settings()
    if len(content) > s.max_upload_bytes:
        raise AppError("File is too large", code="file_too_large")
    content_type, ext = sniff(content)
    if s.storage_provider != "s3" or not s.s3_bucket:
        raise IntegrationNotConfigured("File storage is not configured yet")
    import boto3  # optional dependency, installed in production image
    client = boto3.client("s3", region_name=s.s3_region or None, endpoint_url=s.s3_endpoint_url or None,
                          aws_access_key_id=s.s3_access_key_id, aws_secret_access_key=s.s3_secret_access_key)
    key = f"{prefix}/{uuid.uuid4()}.{ext}"
    client.put_object(Bucket=s.s3_bucket, Key=key, Body=content, ContentType=content_type)
    base = s.s3_endpoint_url.rstrip("/") + f"/{s.s3_bucket}" if s.s3_endpoint_url else \
        f"https://{s.s3_bucket}.s3.{s.s3_region}.amazonaws.com"
    return f"{base}/{key}"
