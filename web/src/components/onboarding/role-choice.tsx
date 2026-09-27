"use client";

import Image from "next/image";
import { useState, type FormEvent } from "react";
import type { OnboardingAppearance } from "./appearance-choice";

export type SignupRole = "creator" | "brand";

type Props = {
  appearance: OnboardingAppearance;
  onContinue: (role: SignupRole) => void;
  busy?: boolean;
};

const choices: { role: SignupRole; title: string; description: string }[] = [
  {
    role: "creator",
    title: "Creator",
    description: "Find the right work and keep your partnerships in one place.",
  },
  {
    role: "brand",
    title: "Brand",
    description: "Build campaigns and work closely with creators.",
  },
];

export function RoleChoice({ appearance, onContinue, busy = false }: Props) {
  const [selected, setSelected] = useState<SignupRole | null>(null);

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (selected && !busy) onContinue(selected);
  }

  return (
    <main className={`role-choice role-choice--${appearance}`} aria-labelledby="role-choice-title">
      <div className="role-choice__inner">
        <Image
          src="/cosign-wordmark.png"
          alt="Cosign"
          width={2100}
          height={540}
          className="role-choice__wordmark"
          priority
        />
        <p className="role-choice__step">Getting started · Choose your path</p>
        <h1 id="role-choice-title">Are you a creator or a brand?</h1>
        <p className="role-choice__intro">Choose the space you want to set up first.</p>

        <form onSubmit={handleSubmit}>
          <fieldset className="role-choice__fieldset" disabled={busy}>
            <legend className="visually-hidden">Choose an account type</legend>
            <div className="role-choice__options">
              {choices.map(({ role, title, description }) => (
                <label
                  className={`role-choice__option${selected === role ? " role-choice__option--selected" : ""}`}
                  key={role}
                >
                  <input
                    className="role-choice__radio"
                    type="radio"
                    name="signup-role"
                    value={role}
                    checked={selected === role}
                    onChange={() => setSelected(role)}
                    required
                  />
                  <span className="role-choice__indicator" aria-hidden="true" />
                  <span className="role-choice__option-copy">
                    <strong>{title}</strong>
                    <span>{description}</span>
                  </span>
                </label>
              ))}
            </div>
          </fieldset>
          <button className="role-choice__continue" type="submit" disabled={!selected || busy}>
            {busy ? "Continuing…" : "Continue"}
          </button>
        </form>
      </div>
    </main>
  );
}
