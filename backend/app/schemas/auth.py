from app.schemas.common import *  # noqa: F403


class LoginIn(BaseModel):
    identifier: str = Field(min_length=3, max_length=254, description="Registered email or mobile number")
    password: str = Field(min_length=1, max_length=128)


class RefreshIn(BaseModel):
    refresh_token: str = Field(min_length=10, max_length=200)


class SelectWorkspaceIn(BaseModel):
    workspace_id: uuid.UUID


class ForgotPasswordIn(BaseModel):
    identifier: str = Field(min_length=3, max_length=254)


class ResetPasswordIn(BaseModel):
    identifier: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=6, max_length=6)
    new_password: Password


class ChangePasswordIn(BaseModel):
    current_password: str
    new_password: Password


class WorkspaceOut(BaseModel):
    id: uuid.UUID
    gym_id: uuid.UUID
    gym_name: str
    gym_logo_url: str | None = None
    role: str


class ActiveWorkspaceOut(WorkspaceOut):
    permissions: list[str]
    subscription_status: str | None
    write_allowed: bool
    onboarding_completed: bool
    currency: str
    member_id: uuid.UUID | None = None
    # Fitnest plan: which features this gym's plan unlocks (the API enforces the same rules)
    plan_code: str | None = None
    plan_name: str | None = None
    features: list[str] = []
    is_trainer: bool = False  # staff/owner with at least one assigned client


class UserOut(ORM):
    id: uuid.UUID
    full_name: str
    email: str | None
    phone: str | None
    is_platform_admin: bool
    must_change_password: bool


class MeOut(BaseModel):
    user: UserOut
    workspaces: list[WorkspaceOut]
    active_workspace: ActiveWorkspaceOut | None
    # Where the client should land. Decided by the server, never by the client.
    home: str  # owner | staff | member | admin | select_workspace | no_access


class TokenOut(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int
    me: MeOut
