from fastapi import APIRouter

from app.api.v1 import (admin, assistant, trainer, attendance, auth, enquiries, expenses, gym, member_portal, members, notifications,
                        payments, plans, public, reports, staff, subscription, tasks, webhooks, workouts)

api_router = APIRouter()
for module in (auth, public, gym, plans, members, payments, attendance, staff, enquiries, workouts, expenses,
               notifications, reports, member_portal, subscription, admin, webhooks, tasks, assistant, trainer):
    api_router.include_router(module.router)
api_router.include_router(members.sub_router)
api_router.include_router(notifications.ann_router)
