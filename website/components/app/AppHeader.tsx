"use client";

import Link from "next/link";
import { LogOut } from "lucide-react";
import { Logo } from "@/components/Logo";
import { logout } from "@/lib/api";

export function AppHeader({ context, name }: { context: string; name: string }) {
  return (
    <header className="border-b border-line bg-white">
      <div className="container flex h-14 items-center justify-between gap-4">
        <div className="flex min-w-0 items-center gap-4">
          <Link href="/"><Logo /></Link>
          <span className="hidden h-5 w-px bg-line sm:block" />
          <span className="hidden truncate text-sm font-medium text-muted sm:block">{context}</span>
        </div>
        <div className="flex items-center gap-3">
          <span className="hidden text-sm text-muted md:block">{name}</span>
          <button onClick={() => logout().finally(() => (window.location.href = "/login"))}
            className="inline-flex h-8 items-center gap-1.5 rounded border border-line px-3 text-sm font-medium hover:bg-paper">
            <LogOut className="h-3.5 w-3.5" /> Sign out
          </button>
        </div>
      </div>
    </header>
  );
}
