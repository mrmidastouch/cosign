"use client";

import Image from "next/image";
import { useState, type FormEvent } from "react";
import type { Appearance } from "@/lib/supabase/appearance";

export type OnboardingAppearance = "light" | "dark";

type Props = {
  // Resolve the server preference before mounting this screen to avoid a theme flash.
  initialAppearance: OnboardingAppearance | null;
  onSave: (appearance: OnboardingAppearance) => Promise<Appearance>;
  onContinue: () => void;
};

const options: { value: OnboardingAppearance; title: string }[] = [
  { value: "light", title: "Light" },
  { value: "dark", title: "Dark" },
];

function MiniDesk({ appearance }: { appearance: OnboardingAppearance }) {
  return (
    <span className={`appearance-choice__mini appearance-choice__mini--${appearance}`} aria-hidden="true">
      <span className="appearance-choice__mini-top">
        <span>cosign.</span>
        <span className="appearance-choice__mini-avatar" />
      </span>
      <span className="appearance-choice__mini-title">Your Desk</span>
      <span className="appearance-choice__mini-hero">
        <span className="appearance-choice__mini-line" />
        <span className="appearance-choice__mini-line appearance-choice__mini-line--short" />
      </span>
      <span className="appearance-choice__mini-small" />
      <span className="appearance-choice__mini-nav">
        <span className="appearance-choice__mini-nav-item appearance-choice__mini-nav-item--selected" />
        <span className="appearance-choice__mini-nav-item" />
        <span className="appearance-choice__mini-nav-item" />
      </span>
    </span>
  );
}

export function AppearanceChoice({ initialAppearance, onSave, onContinue }: Props) {
  const [selected, setSelected] = useState<OnboardingAppearance>(initialAppearance ?? "light");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      const confirmed = await onSave(selected);
      if (confirmed !== selected) throw new Error("Appearance was not confirmed.");
      onContinue();
    } catch {
      setError("Couldn’t save your appearance. Try again.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className={`appearance-choice appearance-choice--${selected}`} aria-labelledby="appearance-title">
      <div className="appearance-choice__inner">
        <div className="appearance-choice__logo-tile">
          <Image src="/cosign-icon.png" alt="Cosign" width={1024} height={1024} priority />
        </div>
        <p className="appearance-choice__step">Getting started · Appearance</p>
        <h1 id="appearance-title">Light or dark?</h1>
        <p className="appearance-choice__intro">Choose the look that feels right for your space.</p>

        <form onSubmit={handleSubmit}>
          <fieldset className="appearance-choice__fieldset" disabled={busy}>
            <legend className="visually-hidden">Choose an appearance</legend>
            <div className="appearance-choice__options">
              {options.map(({ value, title }) => (
                <label
                  key={value}
                  className={`appearance-choice__option${selected === value ? " appearance-choice__option--selected" : ""}`}
                >
                  <input
                    className="appearance-choice__radio"
                    type="radio"
                    name="onboarding-appearance"
                    value={value}
                    checked={selected === value}
                    onChange={() => { setSelected(value); setError(null); }}
                  />
                  <MiniDesk appearance={value} />
                  <span className="appearance-choice__option-footer">
                    <strong>{title}</strong>
                    <span className="appearance-choice__indicator" aria-hidden="true" />
                  </span>
                </label>
              ))}
            </div>
          </fieldset>
          {error && <p className="appearance-choice__error" role="alert">{error}</p>}
          <button className="appearance-choice__continue" type="submit" disabled={busy}>
            {busy ? "Saving…" : "Continue"}
          </button>
        </form>
        <p className="appearance-choice__note">You can change this later in Settings.</p>
      </div>
    </main>
  );
}
