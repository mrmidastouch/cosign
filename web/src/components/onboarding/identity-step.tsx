"use client";

import Image from "next/image";
import { useRef, useState, type FormEvent } from "react";
import {
  OnboardingValidationError,
  validateIdentity,
  type IdentityInput,
} from "@/lib/onboarding-validation";
import type {
  BrandSignupIdentity,
  CreatorSignupIdentity,
} from "@/lib/supabase/onboarding";
import { SignupIdentityMismatchError, SignupRoleConflictError } from "@/lib/supabase/onboarding";
import type { OnboardingAppearance } from "./appearance-mode";
import styles from "./onboarding-entry.module.css";

type IdentityResult = { profileId: string };
type IdentityStepProps<T extends IdentityResult> = {
  appearance: OnboardingAppearance;
  initialInput?: IdentityInput;
  onCreate: (input: IdentityInput) => Promise<T>;
  onCreated: (identity: T) => void;
};

function IdentityStep<T extends IdentityResult>({
  role,
  appearance,
  initialInput,
  onCreate,
  onCreated,
}: IdentityStepProps<T> & { role: "creator" | "brand" }) {
  const [displayName, setDisplayName] = useState(initialInput?.displayName ?? "");
  const [handle, setHandle] = useState(initialInput?.handle ?? "");
  const [issues, setIssues] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const createInFlight = useRef(false);
  const brand = role === "brand";

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (createInFlight.current) return;
    const input = { displayName: displayName.trim(), handle: handle.trim() };
    const validation = validateIdentity(input);
    setIssues(Object.fromEntries(validation.map(({ field, message }) => [field, message])));
    setError(null);
    if (validation.length) return;

    createInFlight.current = true;
    setBusy(true);
    try {
      const identity = await onCreate(input);
      if (!identity?.profileId) throw new Error("Signup did not confirm an identity.");
      onCreated(identity);
    } catch (cause) {
      if (cause instanceof OnboardingValidationError) {
        setIssues(Object.fromEntries(cause.issues.map(({ field, message }) => [field, message])));
      } else if (cause instanceof SignupIdentityMismatchError) {
        setError(cause.message);
      } else if (cause instanceof SignupRoleConflictError) {
        setError(cause.message);
      } else if (typeof cause === "object" && cause !== null && "code" in cause && cause.code === "23505") {
        setIssues({ handle: "That handle is unavailable. Choose another." });
      } else {
        setError("Couldn’t save your identity. Try again.");
      }
    } finally {
      createInFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <main className={`identity-step identity-step--${appearance} ${styles.identity}`} aria-labelledby="identity-title">
      <div className="identity-step__inner">
        <Image className="identity-step__wordmark" src="/cosign-wordmark-aligned.png" alt="Cosign" width={2100} height={540} priority />
        <p className="identity-step__step">Getting started · {brand ? "Brand" : "Creator"}</p>
        <h1 id="identity-title">{brand ? "Tell us about your brand" : "Tell us about you"}</h1>
        <form onSubmit={handleSubmit} noValidate>
          <div className="identity-step__field">
            <label htmlFor="identity-name">{brand ? "Brand or company name" : "Display name"}</label>
            <input
              id="identity-name"
              name="displayName"
              type="text"
              autoComplete={brand ? "organization" : "name"}
              maxLength={120}
              value={displayName}
              disabled={busy}
              aria-invalid={Boolean(issues.displayName)}
              aria-describedby={issues.displayName ? "identity-name-error" : undefined}
              onChange={(event) => { setDisplayName(event.target.value); setIssues((old) => ({ ...old, displayName: "" })); }}
            />
            {issues.displayName && <p id="identity-name-error" className="identity-step__field-error">{issues.displayName}</p>}
          </div>
          <div className="identity-step__field">
            <label htmlFor="identity-handle">Cosign handle</label>
            <input
              id="identity-handle"
              name="handle"
              type="text"
              autoCapitalize="none"
              autoCorrect="off"
              spellCheck={false}
              maxLength={80}
              value={handle}
              disabled={busy}
              aria-invalid={Boolean(issues.handle)}
              aria-describedby={issues.handle ? "identity-handle-error" : "identity-handle-help"}
              onChange={(event) => { setHandle(event.target.value); setIssues((old) => ({ ...old, handle: "" })); }}
            />
            {issues.handle
              ? <p id="identity-handle-error" className="identity-step__field-error">{issues.handle}</p>
              : <p id="identity-handle-help" className="identity-step__hint">Your handle is unique across Cosign.</p>}
          </div>
          {error && <p className="identity-step__error" role="alert">{error}</p>}
          <button className="identity-step__continue" type="submit" disabled={busy}>
            {busy ? "Saving…" : "Continue"}
          </button>
        </form>
      </div>
    </main>
  );
}

export function CreatorIdentityStep(props: IdentityStepProps<CreatorSignupIdentity>) {
  return <IdentityStep role="creator" {...props} />;
}

export function BrandIdentityStep(props: IdentityStepProps<BrandSignupIdentity>) {
  return <IdentityStep role="brand" {...props} />;
}
