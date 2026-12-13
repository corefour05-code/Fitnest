import {
  Bell, CalendarCheck, ClipboardList, CreditCard, Dumbbell, LineChart, ShieldCheck, UserCog, Users, Wallet,
} from "lucide-react";

export const features = [
  {
    icon: Users, title: "Member management",
    summary: "Profiles, contact and emergency details, notes, and a complete history for every member.",
    points: ["Fast search by name, phone or member ID", "Active, expired, frozen and cancelled status", "Archive without losing history", "Optional member app login"],
  },
  {
    icon: ClipboardList, title: "Membership plans",
    summary: "Monthly, quarterly, half-yearly, annual or custom plans that you define and price.",
    points: ["Renewals that start where the last membership ends", "Freeze, extend, cancel and change plans", "Plan edits never alter existing memberships", "Overlap protection"],
  },
  {
    icon: CreditCard, title: "Payments & receipts",
    summary: "Record cash, UPI, card and bank transfers with partial payments and outstanding balances.",
    points: ["Sequential receipt numbers", "Refunds and reversals with an audit trail", "Online payments via Razorpay or Cashfree (when configured)", "Members see their own payment history"],
  },
  {
    icon: CalendarCheck, title: "Attendance",
    summary: "Check members in and out in seconds and see who is in the gym right now.",
    points: ["Blocks check-in for lapsed memberships", "Authorised corrections only", "Daily list and member history", "Ready for QR-based check-in"],
  },
  {
    icon: UserCog, title: "Staff & permissions",
    summary: "Give each staff member exactly the access they need — enforced on the server.",
    points: ["Granular permissions per staff member", "Staff attendance and leave", "Payroll with incentives and deductions", "Instant access revocation"],
  },
  {
    icon: Wallet, title: "Enquiries & follow-ups",
    summary: "Capture walk-ins and calls, assign them, schedule follow-ups and track conversions.",
    points: ["Source tracking", "Follow-ups due today", "Conversion reports", "Assign to staff"],
  },
  {
    icon: Dumbbell, title: "Workout plans",
    summary: "Build weekly plans with sets, reps and instructions, and assign them to members.",
    points: ["Day-by-day schedules", "Trainer notes", "Visible in the member app", "Reusable templates"],
  },
  {
    icon: Bell, title: "Notifications",
    summary: "Automatic reminders for expiring memberships and pending balances, plus announcements.",
    points: ["Expiry and balance reminders", "Gym announcements", "Per-user preferences", "Push notifications (Firebase, when configured)"],
  },
  {
    icon: LineChart, title: "Reports",
    summary: "Collections, recognised revenue, outstanding balances, renewals, attendance, leads and expenses.",
    points: ["Date ranges and filters", "Collections kept separate from revenue", "CSV export", "Staff performance"],
  },
  {
    icon: ShieldCheck, title: "Security & isolation",
    summary: "Every gym's data is isolated. Roles and permissions are checked on every request.",
    points: ["Argon2id password hashing", "Rotating sessions with reuse detection", "Complete audit log", "Read-only mode instead of data deletion"],
  },
];
