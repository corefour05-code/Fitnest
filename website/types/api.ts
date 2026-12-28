export type Money = string; // decimals are serialised as exact strings by the API

export interface ApiErrorBody {
  error: { code: string; message: string; details?: { fields?: { field: string; message: string }[] } & Record<string, unknown> };
}

export interface SaasPlan {
  code: string;
  name: string;
  description: string | null;
  price_monthly: Money;
  price_annual: Money;
  currency: string;
  trial_days: number;
  max_members: number | null;
  max_staff: number | null;
  features: string[];
  feature_flags?: string[];
  quotas?: Record<string, number>;
}

export interface Workspace {
  id: string;
  gym_id: string;
  gym_name: string;
  gym_logo_url: string | null;
  role: "owner" | "staff" | "member";
}

export interface Me {
  user: { id: string; full_name: string; email: string | null; phone: string | null; is_platform_admin: boolean; must_change_password: boolean };
  workspaces: Workspace[];
  active_workspace: (Workspace & { permissions: string[]; subscription_status: string | null; write_allowed: boolean; onboarding_completed: boolean; currency: string }) | null;
  home: "owner" | "staff" | "member" | "admin" | "select_workspace" | "no_access";
}

export interface TokenResponse {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  me: Me;
}

export interface Paged<T> {
  items: T[];
  page: number;
  page_size: number;
  total: number;
  pages: number;
}
