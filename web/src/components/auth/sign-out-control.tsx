"use client";

import { useMemo, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { signOut } from "@/lib/supabase/email-auth";

export function SignOutControl({ destination, placement = "overlay" }: {
  destination: "/auth?mode=signin" | "/";
  placement?: "overlay" | "inline";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);

  async function leave() {
    if (busy || !window.confirm("Sign out? Changes not yet saved on this screen may be lost.")) return;
    setBusy(true);
    setError(false);
    try {
      await signOut(client);
      window.location.replace(destination);
    } catch {
      setError(true);
      setBusy(false);
    }
  }

  return <div className={`onboarding-sign-out${placement === "inline" ? " onboarding-sign-out--inline" : ""}`}>
    {error && <p role="alert">Couldn’t sign out. Please try again.</p>}
    <button type="button" onClick={leave} disabled={busy}>
      {busy ? "Signing out…" : "Sign out"}
    </button>
  </div>;
}
