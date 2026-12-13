import re
import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Annotated, Generic, TypeVar

from pydantic import AfterValidator, BaseModel, ConfigDict, EmailStr, Field

T = TypeVar("T")

_PHONE = re.compile(r"^\+?[0-9]{7,15}$")


def normalize_phone(v: str) -> str:
    v = re.sub(r"[\s\-()]", "", v or "")
    if not _PHONE.match(v):
        raise ValueError("Enter a valid phone number")
    return v


def _password_ok(v: str) -> str:
    if len(v) < 8 or not re.search(r"[A-Za-z]", v) or not re.search(r"[0-9]", v):
        raise ValueError("Password must be at least 8 characters and include letters and numbers")
    return v


Phone = Annotated[str, AfterValidator(normalize_phone)]
Password = Annotated[str, Field(max_length=128), AfterValidator(_password_ok)]
Name = Annotated[str, Field(min_length=1, max_length=120)]
PositiveMoney = Annotated[Decimal, Field(gt=0, max_digits=12, decimal_places=2)]
NonNegMoney = Annotated[Decimal, Field(ge=0, max_digits=12, decimal_places=2)]


class ORM(BaseModel):
    model_config = ConfigDict(from_attributes=True)


class Page(BaseModel, Generic[T]):
    items: list[T]
    page: int
    page_size: int
    total: int
    pages: int


class Message(BaseModel):
    message: str


__all__ = ["ORM", "Page", "Message", "Phone", "Password", "Name", "PositiveMoney", "NonNegMoney", "EmailStr",
           "uuid", "date", "datetime", "Decimal", "Field", "BaseModel", "normalize_phone"]
