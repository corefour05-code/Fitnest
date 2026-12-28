from fastapi import APIRouter, BackgroundTasks, Depends, Request
from sqlalchemy.orm import Session

from app.core.deps import AuthContext, client_ip, get_auth
from app.database.session import get_db
from app.schemas.auth import (ChangePasswordIn, ForgotPasswordIn, LoginIn, MeOut, RefreshIn, ResetPasswordIn,
                              SelectWorkspaceIn, TokenOut)
from app.schemas.common import Message
from app.services import auth_service

router = APIRouter(prefix="/auth", tags=["auth"])


@router.post("/login", response_model=TokenOut, summary="Sign in with email or mobile number")
def login(body: LoginIn, request: Request, db: Session = Depends(get_db)):
    """One login for owners, staff and members. The server decides the role and landing area (`me.home`)."""
    return auth_service.login(db, body.identifier, body.password, ip=client_ip(request),
                              user_agent=request.headers.get("user-agent"))


@router.post("/refresh", response_model=TokenOut)
def refresh(body: RefreshIn, db: Session = Depends(get_db)):
    return auth_service.refresh_tokens(db, body.refresh_token)


@router.get("/me", response_model=MeOut)
def me(auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    return auth_service.build_me(db, auth.user, auth.session)


@router.post("/workspace", response_model=TokenOut, summary="Switch to another authorised workspace")
def select_workspace(body: SelectWorkspaceIn, auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    return auth_service.select_workspace(db, auth, body.workspace_id)


@router.post("/logout", response_model=Message)
def logout(auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    auth_service.logout(db, auth)
    return {"message": "Signed out"}


@router.post("/logout-all", response_model=Message)
def logout_all(auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    auth_service.logout(db, auth, all_sessions=True)
    return {"message": "Signed out of all devices"}


@router.post("/password/forgot", response_model=Message, status_code=202)
def forgot(body: ForgotPasswordIn, request: Request, background: BackgroundTasks, db: Session = Depends(get_db)):
    auth_service.request_password_reset(db, body.identifier, ip=client_ip(request), background=background)
    return {"message": "If an account exists for these details, a reset code has been sent."}


@router.post("/password/reset", response_model=Message)
def reset(body: ResetPasswordIn, request: Request, db: Session = Depends(get_db)):
    auth_service.reset_password(db, body.identifier, body.code, body.new_password, ip=client_ip(request))
    return {"message": "Password updated. Please sign in."}


@router.post("/password/change", response_model=Message)
def change(body: ChangePasswordIn, auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    auth_service.change_password(db, auth, body.current_password, body.new_password)
    return {"message": "Password changed"}
