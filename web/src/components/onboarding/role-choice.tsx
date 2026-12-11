"use client";

import Image from "next/image";
import { useState, type FormEvent } from "react";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./role-choice.module.css";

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
    description: "Find campaigns and manage your deals.",
  },
  {
    role: "brand",
    title: "Brand",
    description: "Find creators and run campaigns.",
  },
];

export function RoleChoice({ appearance, onContinue, busy = false }: Props) {
  const [selected, setSelected] = useState<SignupRole | null>(null);

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (selected && !busy) onContinue(selected);
  }

  const appearanceClass = appearance === "dark" ? styles.dark : styles.light;

  return (
    <main className={`${styles.shell} ${appearanceClass}`} aria-labelledby="role-choice-title">
      <div className={styles.frame}>
        <header className={styles.topbar}>
          <Image
            src="/cosign-wordmark-aligned.png"
            alt="Cosign"
            width={2100}
            height={540}
            className={styles.wordmark}
            priority
          />
        </header>

        <div className={styles.content}>
          <h1 className={styles.title} id="role-choice-title">Choose your role</h1>
          <form className={styles.selection} onSubmit={handleSubmit}>
            <fieldset className={styles.fieldset} disabled={busy}>
              <legend className={styles.srOnly}>Choose an account type</legend>
              <div className={styles.options}>
                {choices.map(({ role, title, description }) => {
                  const isSelected = selected === role;

                  return (
                    <label
                      className={`${styles.option}${isSelected ? ` ${styles.optionSelected}` : ""}`}
                      key={role}
                    >
                      <input
                        className={styles.radio}
                        type="radio"
                        name="signup-role"
                        value={role}
                        checked={isSelected}
                        onChange={() => setSelected(role)}
                        required
                      />
                      <span className={styles.optionTop}>
                        <Image
                          src={role === "creator"
                            ? "/images/onboarding/creator-role.png"
                            : "/images/onboarding/brand-role.png"}
                          alt=""
                          aria-hidden="true"
                          width={640}
                          height={585}
                          className={styles.roleArtwork}
                        />
                        <span className={styles.selectionMark} aria-hidden="true" />
                      </span>
                      <span className={styles.optionCopy}>
                        <strong>{title}</strong>
                        <span>{description}</span>
                      </span>
                    </label>
                  );
                })}
              </div>
            </fieldset>
            <button className={styles.continue} type="submit" disabled={!selected || busy}>
              <span>
                {busy
                  ? "Continuing…"
                  : selected
                    ? `Continue as ${selected === "creator" ? "Creator" : "Brand"}`
                    : "Continue"}
              </span>
              <span className={styles.buttonArrow} aria-hidden="true">→</span>
            </button>
          </form>
        </div>
      </div>
    </main>
  );
}
