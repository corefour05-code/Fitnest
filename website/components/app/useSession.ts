"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { api, currentMe, saveSession } from "@/lib/api";
import type { Me } from "@/types/api";

/** Guards an authenticated page: re-validates the session with the server and redirects if the role doesn't fit. */
export function useSession(allowed: Me["home"][]) {
  const router = useRouter();
  const [me, setMe] = useState<Me | null>(null);

  useEffect(() => {
    if (!currentMe()) {
      router.replace("/login");
      return;
    }
    api<Me>("/auth/me")
      .then((fresh) => {
        if (!allowed.includes(fresh.home)) {
          router.replace("/login");
          return;
        }
        const raw = sessionStorage.getItem("fitnest.session");
        if (raw) {
          const s = JSON.parse(raw);
          saveSession({ access_token: s.access, refresh_token: s.refresh, expires_in: 0, me: fresh });
        }
        setMe(fresh);
      })
      .catch(() => router.replace("/login"));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return me;
}
