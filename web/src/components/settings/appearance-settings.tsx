"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { AuthenticatedOwnerFence } from "@/lib/authenticated-owner-fence";
import { captureAppearanceAccessToken, loadAppearanceForOwner, saveAppearanceForOwner } from "@/lib/supabase/appearance";
import { createOwnerAccessClient } from "@/lib/supabase/owner-access";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import styles from "./appearance-settings.module.css";
import type { Appearance } from "@/lib/supabase/appearance";

type Services = {
  load: () => Promise<Appearance | null>;
  save: (appearance: Appearance) => Promise<Appearance>;
};

type AuthSource = {
  subscribe: (callback: (event: string, userId: string | null) => void) => () => void;
};

const choices: { value: Appearance; label: string }[] = [
  { value: "light", label: "Light" },
  { value: "dark", label: "Dark" },
  { value: "system", label: "Device" },
];

export function ConnectedAppearanceSettings({
  initialAppearance,
  expectedUserId,
  backHref,
}: {
  initialAppearance: Appearance | null;
  expectedUserId: string;
  backHref: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const services = useMemo<Services>(() => {
    const ownerClient = async () => createOwnerAccessClient(
      await captureAppearanceAccessToken(client, expectedUserId),
    );
    return {
      load: async () => loadAppearanceForOwner(await ownerClient(), expectedUserId),
      save: async (appearance) => saveAppearanceForOwner(
        await ownerClient(), appearance, expectedUserId,
      ),
    };
  }, [client, expectedUserId]);
  const authSource = useMemo<AuthSource>(() => ({
    subscribe(callback) {
      const { data: listener } = client.auth.onAuthStateChange((event, session) => {
        callback(event, session?.user.id ?? null);
      });
      return () => listener.subscription.unsubscribe();
    },
  }), [client]);
  return <AppearanceSettings key={expectedUserId} services={services} authSource={authSource}
    expectedUserId={expectedUserId} initialAppearance={initialAppearance} backHref={backHref}/>;
}

export function AppearanceSettings({ services, authSource, expectedUserId, initialAppearance, backHref }: {
  services: Services;
  authSource: AuthSource;
  expectedUserId: string;
  initialAppearance: Appearance | null;
  backHref: string;
}) {
  const [saved, setSaved] = useState<Appearance | null>(initialAppearance);
  const [selected, setSelected] = useState<Appearance>(initialAppearance ?? "system");
  const [state, setState] = useState<"checking" | "loading" | "ready" | "error" | "saving">("checking");
  const [message, setMessage] = useState<string | null>(null);
  const ownerFence = useMemo(() => new AuthenticatedOwnerFence(), []);
  const authMatchesRef = useRef(false);
  const redirectingRef = useRef(false);
  const appliedAppearance = saved ?? "system";
  const hasUnsavedChoice = selected !== appliedAppearance;

  const load = useCallback(async () => {
    const read = ownerFence.begin(expectedUserId);
    if (!read || !authMatchesRef.current) return;
    setState("loading");
    setMessage(null);
    try {
      const value = await services.load();
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      setSaved(value);
      setSelected(value ?? "system");
      setState("ready");
    } catch {
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      setState("error");
    }
  }, [expectedUserId, ownerFence, services]);

  useEffect(() => {
    const unsubscribe = authSource.subscribe((_event, userId) => {
    const matchesOwner = userId?.toLowerCase() === expectedUserId.toLowerCase();
    if (!matchesOwner) {
      authMatchesRef.current = false;
      ownerFence.setOwner(null);
      setSaved(null);
      setSelected("system");
      setMessage(null);
      setState("checking");
      if (!redirectingRef.current) {
        redirectingRef.current = true;
        const next = `${window.location.pathname}${window.location.search}`;
        window.location.replace(`/auth?mode=signin&next=${encodeURIComponent(next)}`);
      }
      return;
    }

    if (!authMatchesRef.current) {
      ownerFence.setOwner(userId);
      authMatchesRef.current = true;
      queueMicrotask(() => { void load(); });
    }
    });
    return () => {
      authMatchesRef.current = false;
      ownerFence.setOwner(null);
      unsubscribe();
    };
  }, [authSource, expectedUserId, load, ownerFence]);

  const retryLoad = useCallback(async () => {
    if (state === "loading" || state === "saving" || !authMatchesRef.current) return;
    await load();
  }, [load, state]);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const read = ownerFence.begin(expectedUserId);
    if (!authMatchesRef.current || !read || state !== "ready" || !hasUnsavedChoice) return;
    setState("saving");
    setMessage(null);
    let confirmed: Appearance | null;
    try {
      confirmed = await services.save(selected);
      if (confirmed !== selected) throw new Error("Appearance was not confirmed.");
    } catch {
      if (!ownerFence.isCurrent(read, expectedUserId)) return;
      try {
        // A timed-out write may still have reached the server. Read it back
        // before presenting either a successful save or a retry.
        confirmed = await services.load();
      } catch {
        if (!ownerFence.isCurrent(read, expectedUserId)) return;
        setState("error");
        return;
      }
    }
    if (!ownerFence.isCurrent(read, expectedUserId)) return;
    setSaved(confirmed);
    setMessage(confirmed === selected
      ? "Appearance saved."
      : "Couldn’t save your appearance. Try again.");
    setState("ready");
  }

  return <main className={`appearance-settings appearance-settings--${appliedAppearance} ${styles.theme}`}>
    <div className="appearance-settings__inner">
      <header>
        <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
        <Link href={backHref}>Back</Link>
      </header>
      <WorkspacePageHeading eyebrow="Account settings" title="Appearance"
        description="Choose how Cosign looks across your account."/>
      {state === "checking" && <p role="status">Checking your sign-in…</p>}
      {state === "loading" && <p role="status">Loading your preference…</p>}
      {state === "error" && <div role="alert">
        <p>Your preference couldn’t load.</p>
        <button type="button" onClick={() => { void retryLoad(); }}>
          Try again
        </button>
      </div>}
      {(state === "ready" || state === "saving") &&
        <form onSubmit={submit}>
          <fieldset disabled={state === "saving"}>
            <legend>Appearance</legend>
            <div className="appearance-settings__segments">
              {choices.map(({ value, label }) =>
                <label key={value} className={selected === value ? "is-selected" : ""}>
                  <input type="radio" name="appearance" value={value}
                    checked={selected === value}
                    onChange={() => { setSelected(value); setMessage(null); }} />
                  {label}
                </label>)}
            </div>
          </fieldset>
          <p className="appearance-settings__hint">{hasUnsavedChoice
            ? `Save to use ${selected === "system" ? "your device appearance" : `${selected} mode`} across your account. This page shows your last confirmed setting until then.`
            : selected === "system"
              ? "Cosign follows the appearance set on your device."
              : `Cosign is set to ${selected} across your account.`}</p>
          {message && <p className={message === "Appearance saved." ? "appearance-settings__saved" : "appearance-settings__error"}
            role={message === "Appearance saved." ? "status" : "alert"}>{message}</p>}
          <button className="appearance-settings__save" type="submit"
            disabled={state === "saving" || !hasUnsavedChoice}>
            {state === "saving" ? "Saving…" : "Save appearance"}
          </button>
        </form>}
    </div>
  </main>;
}
