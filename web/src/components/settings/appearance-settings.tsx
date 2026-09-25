"use client";

import Link from "next/link";
import { useEffect, useMemo, useState, type FormEvent } from "react";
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

export function ConnectedAppearanceSettings() {
  const services = useMemo<Services>(() => {
    const client = createBrowserSupabaseClient();
    return {
      load: () => loadAppearance(client),
      save: (appearance) => saveAppearance(client, appearance),
    };
  }, []);
  return <AppearanceSettings services={services} />;
}

export function AppearanceSettings({ services }: { services: Services }) {
  const [saved, setSaved] = useState<Appearance | null>(null);
  const [selected, setSelected] = useState<Appearance>("system");
  const [state, setState] = useState<"loading" | "ready" | "error" | "saving">("loading");
  const [message, setMessage] = useState<string | null>(null);
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    let active = true;
    services.load().then((value) => {
      if (!active) return;
      setSaved(value);
      setSelected(value ?? "system");
      setMessage(null);
      setState("ready");
    }, () => {
      if (active) setState("error");
    });
    return () => { active = false; };
  }, [services, retry]);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (state !== "ready" || selected === saved) return;
    setState("saving");
    setMessage(null);
    try {
      const confirmed = await services.save(selected);
      if (confirmed !== selected) throw new Error("Appearance was not confirmed.");
      setSaved(confirmed);
      setMessage("Appearance saved.");
    } catch {
      setMessage("Couldn’t save your appearance. Try again.");
    } finally {
      setState("ready");
    }
  }

  return <main className={`appearance-settings appearance-settings--${selected}`}>
    <div className="appearance-settings__inner">
      <header>
        <img src="/cosign-wordmark.png" alt="Cosign" />
        <Link href="/onboarding">Back</Link>
      </header>
      <h1>Appearance</h1>
      <p>Choose how Cosign looks on this device.</p>
      {state === "loading" && <p role="status">Loading your preference…</p>}
      {state === "error" && <div role="alert">
        <p>Your preference couldn’t load.</p>
        <button type="button" onClick={() => { setState("loading"); setRetry((value) => value + 1); }}>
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
          <p className="appearance-settings__hint">Device follows your system setting.</p>
          {message && <p className={message === "Appearance saved." ? "appearance-settings__saved" : "appearance-settings__error"}
            role={message === "Appearance saved." ? "status" : "alert"}>{message}</p>}
          <button className="appearance-settings__save" type="submit"
            disabled={state === "saving" || selected === saved}>
            {state === "saving" ? "Saving…" : "Save appearance"}
          </button>
        </form>}
    </div>
  </main>;
}
