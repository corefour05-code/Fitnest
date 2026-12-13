"use client";

import { apiBase } from "./config";
import type { ApiErrorBody, Me, TokenResponse } from "@/types/api";

/**
 * Client-side API access for authenticated web areas (owner account, super-admin).
 * Tokens live in sessionStorage (cleared when the tab closes) and are rotated on refresh.
 * Authorisation is always enforced by the backend — the UI only reflects it.
 */
const KEY = "fitnest.session";

interface Stored {
  access: string;
  refresh: string;
  me: Me;
}

export class ApiError extends Error {
  constructor(public status: number, public code: string, message: string, public fields: Record<string, string> = {}) {
    super(message);
  }
}

function read(): Stored | null {
  if (typeof window === "undefined") return null;
  try {
    const raw = sessionStorage.getItem(KEY);
    return raw ? (JSON.parse(raw) as Stored) : null;
  } catch {
    return null;
  }
}

export function saveSession(t: TokenResponse) {
  sessionStorage.setItem(KEY, JSON.stringify({ access: t.access_token, refresh: t.refresh_token, me: t.me }));
}

export function currentMe(): Me | null {
  return read()?.me ?? null;
}

export function clearSession() {
  sessionStorage.removeItem(KEY);
}

async function toError(res: Response): Promise<ApiError> {
  try {
    const body = (await res.json()) as ApiErrorBody;
    const fields: Record<string, string> = {};
    body.error.details?.fields?.forEach((f) => (fields[f.field] = f.message.replace(/^Value error, /, "")));
    return new ApiError(res.status, body.error.code, body.error.message, fields);
  } catch {
    return new ApiError(res.status, "network_error", "Something went wrong. Please try again.");
  }
}

let refreshing: Promise<boolean> | null = null;

async function refresh(): Promise<boolean> {
  const s = read();
  if (!s) return false;
  refreshing ??= (async () => {
    const res = await fetch(`${apiBase}/auth/refresh`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ refresh_token: s.refresh }),
    });
    if (!res.ok) {
      clearSession();
      return false;
    }
    saveSession((await res.json()) as TokenResponse);
    return true;
  })().finally(() => (refreshing = null));
  return refreshing;
}

export async function api<T>(path: string, init: RequestInit & { json?: unknown; auth?: boolean } = {}): Promise<T> {
  const { json, auth = true, ...rest } = init;
  const doFetch = () => {
    const headers: Record<string, string> = { ...(rest.headers as Record<string, string>) };
    if (json !== undefined) headers["Content-Type"] = "application/json";
    const s = read();
    if (auth && s) headers.Authorization = `Bearer ${s.access}`;
    return fetch(`${apiBase}${path}`, { ...rest, headers, body: json !== undefined ? JSON.stringify(json) : rest.body });
  };
  let res: Response;
  try {
    res = await doFetch();
    if (res.status === 401 && auth && read() && (await refresh())) res = await doFetch();
  } catch {
    throw new ApiError(0, "network_error", "Unable to reach the server. Check your connection and try again.");
  }
  if (!res.ok) throw await toError(res);
  if (res.status === 204) return undefined as T;
  return (await res.json()) as T;
}

export async function login(identifier: string, password: string): Promise<Me> {
  const t = await api<TokenResponse>("/auth/login", { method: "POST", json: { identifier, password }, auth: false });
  saveSession(t);
  return t.me;
}

export async function selectWorkspace(id: string): Promise<Me> {
  const t = await api<TokenResponse>("/auth/workspace", { method: "POST", json: { workspace_id: id } });
  saveSession(t);
  return t.me;
}

export async function logout() {
  try {
    await api("/auth/logout", { method: "POST" });
  } finally {
    clearSession();
  }
}
