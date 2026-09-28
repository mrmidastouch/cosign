"use client";

import { useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { requestCurrentUserPasswordRecovery } from "@/lib/supabase/email-auth";

export function PasswordRecoveryControl({ ready, siteOrigin }: {
  ready: boolean;
  siteOrigin: string | null;
}) {
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);

  async function sendResetLink() {
    if (!ready || !siteOrigin || busy) return;
    setBusy(true);
    setMessage(null);
    setFailed(false);
    try {
      const client = createBrowserSupabaseClient();
      const redirectTo = new URL("/auth/callback?flow=recovery", siteOrigin).toString();
      await requestCurrentUserPasswordRecovery(client, redirectTo, siteOrigin);
      setMessage("If your sign-in email can receive a reset link, it’s on the way.");
    } catch {
      setFailed(true);
      setMessage("We couldn’t send a reset link. Check your connection and try again.");
    } finally {
      setBusy(false);
    }
  }

  return <div className="profile-editor__password-action">
    <p className="profile-editor__hint">
      Send a secure password reset link to the email on your Cosign sign-in.
    </p>
    <button type="button" className="profile-editor__secondary"
      disabled={!ready || busy} onClick={() => { void sendResetLink(); }}>
      {busy ? "Sending reset link…" : "Send password reset link"}
    </button>
    {!ready && <p className="profile-editor__hint">
      Password recovery will be available after email callbacks are configured.
    </p>}
    {message && <p className={failed ? "profile-editor__error" : "profile-editor__saved"}
      role={failed ? "alert" : "status"} aria-live="polite">{message}</p>}
  </div>;
}
