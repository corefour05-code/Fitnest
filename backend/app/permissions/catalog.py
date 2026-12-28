"""Permission codes. Owners implicitly hold all; members hold none; staff hold what the owner grants."""

PERMISSIONS: dict[str, tuple[str, str]] = {
    # code: (category, description)
    "members.view": ("Members", "View members and their profiles"),
    "members.create": ("Members", "Register new members"),
    "members.edit": ("Members", "Edit member details"),
    "members.reset_password": ("Members", "Reset member app passwords"),
    "memberships.manage": ("Members", "Create renewals, freeze and cancel memberships"),
    "memberships.extend": ("Members", "Extend membership end dates"),
    "plans.manage": ("Members", "Create and edit membership plans"),
    "payments.view": ("Payments", "View payments and outstanding balances"),
    "payments.record": ("Payments", "Record member payments"),
    "payments.refund": ("Payments", "Record refunds and reverse payments"),
    "attendance.view": ("Attendance", "View member attendance"),
    "attendance.record": ("Attendance", "Check members in and out"),
    "attendance.modify": ("Attendance", "Correct or void attendance records"),
    "attendance.face_enroll": ("Attendance", "Register or remove member face data"),
    "attendance.face_kiosk": ("Attendance", "Run the face recognition attendance kiosk"),
    "enquiries.manage": ("Enquiries", "Manage enquiries and follow-ups"),
    "workouts.manage": ("Workouts", "Create and assign workout plans"),
    "notifications.send": ("Notifications", "Send gym announcements"),
    "expenses.view": ("Finance", "View expenses"),
    "expenses.manage": ("Finance", "Record and void expenses"),
    "reports.view": ("Reports", "View reports and business summaries"),
    "staff.view": ("Staff", "View staff directory"),
}

OWNER_ONLY_ACTIONS = {"staff.manage", "gym.settings", "billing.manage"}

DEFAULT_STAFF_PERMISSIONS = ["members.view", "members.create", "attendance.view", "attendance.record",
                             "enquiries.manage"]


def all_permission_codes() -> set[str]:
    return set(PERMISSIONS)
