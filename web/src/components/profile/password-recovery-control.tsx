"use client";

import { useEffect, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { requestPasswordRecovery } from "@/lib/supabase/email-auth";
import { passwordRecoveryCallbackUrl } from "@/lib/supabase/email-auth-routing.mjs";
import { resolveSocialAuthOrigin } from "@/lib/supabase/social-auth";

export function PasswordRecoveryControl({ ready, siteOrigin }: {
  ready: boolean;
  siteOrigin: string | null;
}) {
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const requestGeneration = useRef(0);

  useEffect(() => () => {
    requestGeneration.current += 1;
  }, []);

  async function sendResetLink() {
    if (!ready || !siteOrigin || busy) return;
    const generation = ++requestGeneration.current;
    setBusy(true);
    setMessage(null);
    setFailed(false);
    let unsubscribeAuthListener: (() => void) | null = null;
    try {
      const client = createBrowserSupabaseClient();
      const callbackOrigin = resolveSocialAuthOrigin(siteOrigin, window.location.origin,
        process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV);
      const redirectTo = passwordRecoveryCallbackUrl(callbackOrigin, window.location.pathname + window.location.search);
      const { data, error } = await client.auth.getUser();
      const user = data.user;
      if (error || !user?.id || !user.email) {
        throw new Error("A signed-in email account is required.");
      }

      const { data: authListener } = client.auth.onAuthStateChange((_event, session) => {
        if (session?.user?.id !== user.id && requestGeneration.current === generation) {
          requestGeneration.current += 1;
          setBusy(false);
          setFailed(true);
          setMessage("Your signed-in account changed. Sign in to the account that needs a reset, then try again.");
        }
      });
      unsubscribeAuthListener = () => authListener.subscription.unsubscribe();
      if (requestGeneration.current !== generation) return;

      await requestPasswordRecovery(client, user.email, redirectTo, siteOrigin);

      const current = await client.auth.getUser();
      if (requestGeneration.current !== generation) return;
      if (current.error || current.data.user?.id !== user.id) {
        setFailed(true);
        setMessage("Your signed-in account changed. Sign in to the account that needs a reset, then try again.");
        return;
      }
      setMessage("If your sign-in email can receive a reset link, it’s on the way.");
    } catch {
      if (requestGeneration.current !== generation) return;
      setFailed(true);
      setMessage("We couldn’t send a reset link. Check your connection and try again.");
    } finally {
      unsubscribeAuthListener?.();
      if (requestGeneration.current === generation) setBusy(false);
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
      Need help signing in? <a href="mailto:support@join-cosign.com">Email support</a>.
    </p>}
    {message && <p className={failed ? "profile-editor__error" : "profile-editor__saved"}
      role={failed ? "alert" : "status"} aria-live="polite">{message}</p>}
  </div>;
}
