"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Building2, ChevronRight, Smartphone } from "lucide-react";
import { AuthShell } from "@/components/app/AuthShell";
import { Alert, Button, Field, Input, LinkButton } from "@/components/ui";
import { ApiError, api, login, logout, selectWorkspace } from "@/lib/api";
import { config } from "@/lib/config";
import type { Me } from "@/types/api";

type Mode = "login" | "forgot" | "reset";

export default function LoginPage() {
  const router = useRouter();
  const [mode, setMode] = useState<Mode>("login");
  const [identifier, setIdentifier] = useState("");
  const [password, setPassword] = useState("");
  const [code, setCode] = useState("");
  const [error, setError] = useState("");
  const [info, setInfo] = useState("");
  const [loading, setLoading] = useState(false);
  const [me, setMe] = useState<Me | null>(null);

  // The server decides where each person lands — the client never chooses a role.
  function route(m: Me) {
    if (m.home === "admin") return router.push("/admin");
    if (m.home === "owner") return router.push("/dashboard");
    setMe(m);
  }

  async function run(fn: () => Promise<void>) {
    setError("");
    setLoading(true);
    try { await fn(); } catch (e) { setError((e as ApiError).message); } finally { setLoading(false); }
  }

  const submitLogin = (e: React.FormEvent) => {
    e.preventDefault();
    if (!identifier.trim() || !password) return setError("Enter your email or mobile number and password.");
    run(async () => route(await login(identifier.trim(), password)));
  };

  const submitForgot = (e: React.FormEvent) => {
    e.preventDefault();
    if (!identifier.trim()) return setError("Enter your registered email or mobile number.");
    run(async () => {
      const r = await api<{ message: string }>("/auth/password/forgot", { method: "POST", json: { identifier }, auth: false });
      setInfo(r.message);
      setMode("reset");
    });
  };

  const submitReset = (e: React.FormEvent) => {
    e.preventDefault();
    run(async () => {
      const r = await api<{ message: string }>("/auth/password/reset", { method: "POST", auth: false, json: { identifier, code, new_password: password } });
      setInfo(r.message);
      setPassword("");
      setMode("login");
    });
  };

  if (me) return <WorkspaceChooser me={me} onPick={(id) => run(async () => route(await selectWorkspace(id)))} loading={loading} error={error} />;

  return (
    <AuthShell
      title={mode === "login" ? "Sign in" : mode === "forgot" ? "Reset your password" : "Enter your reset code"}
      subtitle={mode === "login" ? `Use the email or mobile number registered with ${config.appName}.` : undefined}>
      {error && <div className="mb-4"><Alert tone="error">{error}</Alert></div>}
      {info && <div className="mb-4"><Alert tone="success">{info}</Alert></div>}

      {mode === "login" && (
        <form onSubmit={submitLogin} noValidate className="space-y-4">
          <Field label="Email or mobile number" htmlFor="identifier">
            <Input id="identifier" value={identifier} onChange={(e) => setIdentifier(e.target.value)} autoComplete="username" autoFocus />
          </Field>
          <Field label="Password" htmlFor="password">
            <Input id="password" type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" />
          </Field>
          <div className="flex justify-end">
            <button type="button" className="text-sm font-medium text-muted hover:text-ink" onClick={() => { setMode("forgot"); setError(""); setInfo(""); }}>Forgot password?</button>
          </div>
          <Button type="submit" variant="dark" size="lg" loading={loading} className="w-full">Continue</Button>
          <p className="pt-2 text-center text-sm text-muted">New to {config.appName}? <Link href="/register" className="font-semibold text-ink underline underline-offset-4">Register your gym</Link></p>
        </form>
      )}

      {mode === "forgot" && (
        <form onSubmit={submitForgot} noValidate className="space-y-4">
          <p className="text-sm text-muted">We&apos;ll send a 6-digit code to the email or phone on your account.</p>
          <Field label="Email or mobile number" htmlFor="fid">
            <Input id="fid" value={identifier} onChange={(e) => setIdentifier(e.target.value)} autoFocus />
          </Field>
          <Button type="submit" variant="dark" size="lg" loading={loading} className="w-full">Send code</Button>
          <button type="button" className="w-full text-sm text-muted hover:text-ink" onClick={() => setMode("login")}>Back to sign in</button>
        </form>
      )}

      {mode === "reset" && (
        <form onSubmit={submitReset} noValidate className="space-y-4">
          <Field label="6-digit code" htmlFor="code">
            <Input id="code" inputMode="numeric" maxLength={6} value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ""))} autoFocus />
          </Field>
          <Field label="New password" htmlFor="newpw" hint="At least 8 characters, with letters and numbers.">
            <Input id="newpw" type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="new-password" />
          </Field>
          <Button type="submit" variant="dark" size="lg" loading={loading} className="w-full">Update password</Button>
          <button type="button" className="w-full text-sm text-muted hover:text-ink" onClick={() => setMode("login")}>Back to sign in</button>
        </form>
      )}
    </AuthShell>
  );
}

function WorkspaceChooser({ me, onPick, loading, error }: { me: Me; onPick: (id: string) => void; loading: boolean; error: string }) {
  const appOnly = me.home === "staff" || me.home === "member" || me.home === "no_access";
  if (appOnly) {
    return (
      <AuthShell title={me.home === "no_access" ? "No active workspace" : "Continue in the app"}>
        <div className="space-y-4">
          <Alert>
            {me.home === "no_access"
              ? "Your account is not linked to an active gym. Contact your gym if you think this is a mistake."
              : `Staff and member accounts use the ${config.appName} mobile app. Sign in there with the same details.`}
          </Alert>
          <div className="flex gap-3">
            {config.androidAppUrl && <LinkButton href={config.androidAppUrl} variant="dark"><Smartphone className="h-4 w-4" /> Android app</LinkButton>}
            {config.iosAppUrl && <LinkButton href={config.iosAppUrl} variant="dark"><Smartphone className="h-4 w-4" /> iOS app</LinkButton>}
            <Button variant="outline" onClick={() => logout().then(() => location.reload())}>Sign out</Button>
          </div>
        </div>
      </AuthShell>
    );
  }
  return (
    <AuthShell title="Choose a workspace" subtitle={`Signed in as ${me.user.full_name}. You can switch at any time.`}>
      {error && <div className="mb-4"><Alert tone="error">{error}</Alert></div>}
      <ul className="divide-y divide-line overflow-hidden rounded-md border border-line">
        {me.workspaces.map((w) => (
          <li key={w.id}>
            <button disabled={loading} onClick={() => onPick(w.id)} className="flex w-full items-center gap-4 px-4 py-4 text-left hover:bg-paper disabled:opacity-60">
              <span className="flex h-10 w-10 items-center justify-center rounded bg-ink"><Building2 className="h-4 w-4 text-lime" /></span>
              <span className="flex-1">
                <span className="block font-semibold">{w.gym_name}</span>
                <span className="block text-xs capitalize text-muted">{w.role}</span>
              </span>
              <ChevronRight className="h-4 w-4 text-muted" />
            </button>
          </li>
        ))}
      </ul>
    </AuthShell>
  );
}
