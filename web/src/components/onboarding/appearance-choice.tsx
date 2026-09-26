"use client";

import Image from "next/image";
import { useState, type FormEvent } from "react";
import type { Appearance } from "@/lib/supabase/appearance";

export type OnboardingAppearance = "light" | "dark";

type Props = {
  // Resolve the server preference before mounting this screen to avoid a theme flash.
  initialAppearance: Appearance | null;
  deviceAppearance: OnboardingAppearance;
  onSave: (appearance: Appearance) => Promise<Appearance>;
  onContinue: () => void;
};

const options: { value: Appearance; title: string }[] = [
  { value: "light", title: "Light" },
  { value: "dark", title: "Dark" },
  { value: "system", title: "Device" },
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

export function AppearanceChoice({ initialAppearance, deviceAppearance, onSave, onContinue }: Props) {
  const [selected, setSelected] = useState<Appearance>(initialAppearance ?? "system");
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
    <main className={`appearance-choice appearance-choice--${selected === "system" ? deviceAppearance : selected}`} aria-labelledby="appearance-title">
      <div className="appearance-choice__inner">
        <div className="appearance-choice__logo-tile">
          <Image src="/cosign-icon.png" alt="Cosign" width={1024} height={1024} priority />
        </div>
        <p className="appearance-choice__step">Getting started · Appearance</p>
        <h1 id="appearance-title">Choose your appearance.</h1>
        <p className="appearance-choice__intro">
          {initialAppearance
            ? "Cosign uses your saved appearance. You can change it now, or later in account Settings."
            : "Cosign follows this device’s appearance by default. Choose Light or Dark here, and change it later in account Settings."}
        </p>

        <form onSubmit={handleSubmit}>
          <fieldset className="appearance-choice__fieldset" disabled={busy}>
            <legend className="visually-hidden">Choose an appearance</legend>
            <div className="appearance-choice__options">
              {options.map(({ value, title }) => (
                <label key={value} className={`appearance-choice__option${selected === value ? " appearance-choice__option--selected" : ""}${value === "system" ? " appearance-choice__option--device" : ""}`}>
                  <input
                    className="appearance-choice__radio"
                    type="radio"
                    name="onboarding-appearance"
                    value={value}
                    checked={selected === value}
                    onChange={() => { setSelected(value); setError(null); }}
                  />
                  {value === "system" ? <>
                    <span className="appearance-choice__device-icon" aria-hidden="true">◐</span>
                    <span className="appearance-choice__device-copy">
                      <strong>{title}</strong>
                      <span>Follow this device’s appearance</span>
                    </span>
                    <span className="appearance-choice__indicator" aria-hidden="true" />
                  </> : <>
                    <MiniDesk appearance={value} />
                    <span className="appearance-choice__option-footer">
                      <strong>{title}</strong>
                      <span className="appearance-choice__indicator" aria-hidden="true" />
                    </span>
                  </>}
                </label>
              ))}
            </div>
          </fieldset>
          {error && <p className="appearance-choice__error" role="alert">{error}</p>}
          <button className="appearance-choice__continue" type="submit" disabled={busy}>
            {busy ? "Saving…" : "Continue"}
          </button>
        </form>
        <p className="appearance-choice__note">You can change this later in account Settings.</p>
      </div>
    </main>
  );
}
