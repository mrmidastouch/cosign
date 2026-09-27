"use client";

import Link from "next/link";
import { useMemo, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  loadAppearance, saveAppearance, type Appearance,
} from "@/lib/supabase/appearance";

type Services = {
  load: () => Promise<Appearance | null>;
  save: (appearance: Appearance) => Promise<Appearance>;
};

const choices: { value: Appearance; label: string }[] = [
  { value: "light", label: "Light" },
  { value: "dark", label: "Dark" },
  { value: "system", label: "Device" },
];

export function ConnectedAppearanceSettings({
  initialAppearance,
  initialLoadError,
  backHref,
}: {
  initialAppearance: Appearance | null;
  initialLoadError: boolean;
  backHref: string;
}) {
  const services = useMemo<Services>(() => {
    const client = createBrowserSupabaseClient();
    return {
      load: () => loadAppearance(client),
      save: (appearance) => saveAppearance(client, appearance),
    };
  }, []);
  return <AppearanceSettings services={services} initialAppearance={initialAppearance}
    initialLoadError={initialLoadError} backHref={backHref}/>;
}

export function AppearanceSettings({ services, initialAppearance, initialLoadError, backHref }: {
  services: Services;
  initialAppearance: Appearance | null;
  initialLoadError: boolean;
  backHref: string;
}) {
  const [saved, setSaved] = useState<Appearance | null>(initialAppearance);
  const [selected, setSelected] = useState<Appearance>(initialAppearance ?? "system");
  const [state, setState] = useState<"loading" | "ready" | "error" | "saving">(
    initialLoadError ? "error" : "ready",
  );
  const [message, setMessage] = useState<string | null>(null);
  const appliedAppearance = saved ?? "system";
  const hasUnsavedChoice = selected !== appliedAppearance;

  async function retryLoad() {
    if (state === "loading" || state === "saving") return;
    setState("loading");
    setMessage(null);
    try {
      const value = await services.load();
      setSaved(value);
      setSelected(value ?? "system");
      setState("ready");
    } catch {
      setState("error");
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (state !== "ready" || !hasUnsavedChoice) return;
    setState("saving");
    setMessage(null);
    let confirmed: Appearance | null;
    try {
      confirmed = await services.save(selected);
      if (confirmed !== selected) throw new Error("Appearance was not confirmed.");
    } catch {
      try {
        // A timed-out write may still have reached the server. Read it back
        // before presenting either a successful save or a retry.
        confirmed = await services.load();
      } catch {
        setState("error");
        return;
      }
    }
    setSaved(confirmed);
    setMessage(confirmed === selected
      ? "Appearance saved."
      : "Couldn’t save your appearance. Try again.");
    setState("ready");
  }

  return <main className={`appearance-settings appearance-settings--${appliedAppearance}`}>
    <div className="appearance-settings__inner">
      <header>
        <img src="/cosign-wordmark.png" alt="Cosign" />
        <Link href={backHref}>Back</Link>
      </header>
      <h1>Appearance</h1>
      <p>Choose how Cosign looks across your account.</p>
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
