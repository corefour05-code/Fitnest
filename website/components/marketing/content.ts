import {
  Bell, CalendarCheck, ClipboardList, CreditCard, Dumbbell, LineChart, ScanFace, ShieldCheck, Sparkles, UserCog, Users, Wallet,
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
    points: ["Renewals that start where the last membership ends", "Freeze, extend, cancel and change plans", "Suggested credit for unused days", "Overlap protection"],
  },
  {
    icon: CreditCard, title: "Manual payments & receipts",
    summary: "Record cash, UPI, card and bank transfers manually with partial payments and outstanding balances.",
    points: ["Sequential receipt numbers", "Refunds and reversals with an audit trail", "Free tap-to-WhatsApp receipt & dues sharing (Standard+)", "Members see their own payment history"],
  },
  {
    icon: CalendarCheck, title: "Manual & QR attendance",
    summary: "Check members in fast by search or rotating QR membership card (Standard+).",
    points: ["Blocks check-in for lapsed memberships", "Short-lived signed QR prevents screenshot sharing", "Daily list and member history", "Authorised corrections with audit reason"],
  },
  {
    icon: ScanFace, title: "Face recognition kiosk",
    summary: "Turn any phone or tablet into a touchless attendance kiosk on the Premium plan — no extra hardware.",
    points: ["Runs on-device with fast offline matching", "Explicit member consent & instant data deletion", "Granular staff permissions for enrollment & kiosk", "Duplicate scan cooldown & manual fallback"],
  },
  {
    icon: UserCog, title: "Staff & permissions",
    summary: "Give each staff member exactly the access they need — enforced on the server.",
    points: ["Granular permissions per staff member", "Include face enrollment & kiosk permissions", "Staff attendance and leave", "Payroll with incentives and deductions (Premium)"],
  },
  {
    icon: Wallet, title: "Enquiries & follow-ups",
    summary: "Capture walk-ins and calls, assign them, schedule follow-ups and track conversions.",
    points: ["Source tracking", "Follow-ups due today", "Tap-to-WhatsApp follow-ups (Standard+)", "Conversion reports"],
  },
  {
    icon: Dumbbell, title: "Workouts & personal training",
    summary: "Build weekly plans, assign trainers, and send dated PT workouts directly to clients.",
    points: ["Dedicated trainer 'My clients' workspace", "Member marks sessions done or missed with feedback", "Visible inside the member app", "Reusable plan templates"],
  },
  {
    icon: Sparkles, title: "Multilingual AI assistant",
    summary: "Ask about today's collections, check-ins, pending dues or inactive members in your own language.",
    points: ["Tamil, Hindi, Telugu, English & more", "Chat included in Standard (300/mo)", "Voice questions & spoken replies in Premium (1,000/mo)", "Read-only & scoped strictly to your gym"],
  },
  {
    icon: Bell, title: "Reminders & announcements",
    summary: "Automatic in-app reminders for expiring memberships and pending dues, plus instant WhatsApp sharing.",
    points: ["Expiry and balance alerts", "One-tap WhatsApp message templates (Standard+)", "Gym announcements to members and staff", "Per-user notification preferences"],
  },
  {
    icon: LineChart, title: "Reports & profit",
    summary: "Collections, recognised revenue, outstanding balances, renewals, attendance, leads and expenses.",
    points: ["Date ranges and filters", "Collections kept separate from revenue", "CSV export (Standard+)", "Staff performance"],
  },
  {
    icon: ShieldCheck, title: "Security & isolation",
    summary: "Every gym's data is isolated. Roles and permissions are checked on every request.",
    points: ["Argon2id password hashing", "Rotating sessions with reuse detection", "Complete audit log", "Encrypted face templates & read-only grace mode"],
  },
];
