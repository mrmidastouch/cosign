"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { AppearanceChoice, type OnboardingAppearance } from "./appearance-choice";
import { BrandIdentityStep, CreatorIdentityStep } from "./identity-step";
import { RoleChoice, type SignupRole } from "./role-choice";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { loadAppearance, saveAppearance, type Appearance } from "@/lib/supabase/appearance";
import {
  beginBrandSignup,
  beginCreatorSignup,
  type BrandSignupIdentity,
  type CreatorSignupIdentity,
} from "@/lib/supabase/onboarding";
import {
  loadBrandOnboardingResume,
  loadCreatorOnboardingResume,
  type BrandOnboardingResume,
  type CreatorOnboardingResume,
} from "@/lib/supabase/onboarding-resume";
import type { IdentityInput } from "@/lib/onboarding-validation";
import { ensureBrandDraft, ensureCreatorDraft } from "@/lib/supabase/onboarding-drafts";

export type OnboardingStartServices = {
  loadAppearance: () => Promise<Appearance | null>;
  saveAppearance: (appearance: OnboardingAppearance) => Promise<Appearance>;
  loadCreatorResume: () => Promise<CreatorOnboardingResume>;
  loadBrandResume: () => Promise<BrandOnboardingResume>;
  beginCreator: (input: IdentityInput) => Promise<CreatorSignupIdentity>;
  beginBrand: (input: IdentityInput) => Promise<BrandSignupIdentity>;
};

type Stage =
  | { kind: "loading" }
  | { kind: "load_error" }
  | { kind: "role" }
  | { kind: "checking"; role: SignupRole }
  | { kind: "check_error"; role: SignupRole }
  | { kind: "appearance"; role: SignupRole }
  | { kind: "identity"; role: SignupRole }
  | { kind: "saved"; role: SignupRole; state: "in_progress" | "complete" | "choose_workspace" };

export function ConnectedOnboardingStart() {
  const services = useMemo<OnboardingStartServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      loadAppearance: () => loadAppearance(client),
      saveAppearance: (appearance) => saveAppearance(client, appearance),
      loadCreatorResume: () => loadCreatorOnboardingResume(client),
      loadBrandResume: () => loadBrandOnboardingResume(client),
      beginCreator: async (input) => {
        const identity = await beginCreatorSignup(client, input);
        await ensureCreatorDraft(client, identity.profileId);
        return identity;
      },
      beginBrand: async (input) => {
        const identity = await beginBrandSignup(client, input);
        await ensureBrandDraft(client, identity.profileId);
        return identity;
      },
    };
  }, []);
  return <OnboardingStart services={services} />;
}

export function OnboardingStart({ services }: { services: OnboardingStartServices }) {
  const [stage, setStage] = useState<Stage>({ kind: "loading" });
  const [appearance, setAppearance] = useState<OnboardingAppearance | null>(null);
  const [loadAttempt, setLoadAttempt] = useState(0);
  const checkToken = useRef(0);

  useEffect(() => {
    let active = true;
    services.loadAppearance().then(
      (stored) => {
        if (!active) return;
        setAppearance(stored === "dark" ? "dark" : stored === "light" ? "light" : null);
        setStage({ kind: "role" });
      },
      () => { if (active) setStage({ kind: "load_error" }); },
    );
    return () => { active = false; };
  }, [services, loadAttempt]);

  async function chooseRole(role: SignupRole) {
    const token = ++checkToken.current;
    setStage({ kind: "checking", role });
    try {
      if (role === "creator") {
        const resume = await services.loadCreatorResume();
        if (token !== checkToken.current) return;
        setStage(resume.kind === "identity_required"
          ? { kind: "appearance", role }
          : { kind: "saved", role, state: resume.kind === "creator_ready" ? "complete" : "in_progress" });
      } else {
        const resume = await services.loadBrandResume();
        if (token !== checkToken.current) return;
        setStage(resume.kind === "identity_required"
          ? { kind: "appearance", role }
          : { kind: "saved", role, state: resume.kind === "brand_ready" ? "complete" : resume.kind === "choose_brand_workspace" ? "choose_workspace" : "in_progress" });
      }
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", role });
    }
  }

  if (stage.kind === "loading") {
    return <main className="onboarding-start__status" role="status">Loading your setup…</main>;
  }
  if (stage.kind === "checking") {
    return (
      <main className="onboarding-start__status">
        <p role="status">Loading your setup…</p>
        <button className="onboarding-start__secondary" onClick={() => { checkToken.current++; setStage({ kind: "role" }); }}>Back</button>
      </main>
    );
  }
  if (stage.kind === "load_error" || stage.kind === "check_error") {
    return (
      <main className="onboarding-start__status">
        <h1>We couldn’t load your setup.</h1>
        <p>Your saved information is still on your account.</p>
        <button onClick={() => {
          if (stage.kind === "check_error") void chooseRole(stage.role);
          else { setStage({ kind: "loading" }); setLoadAttempt((attempt) => attempt + 1); }
        }}>Retry</button>
        {stage.kind === "check_error" && <button className="onboarding-start__secondary" onClick={() => setStage({ kind: "role" })}>Back</button>}
      </main>
    );
  }
  if (stage.kind === "role") return <RoleChoice onContinue={(role) => { void chooseRole(role); }} />;

  if (stage.kind === "appearance") {
    return (
      <div className="onboarding-start__frame">
        <button className="onboarding-start__back" onClick={() => setStage({ kind: "role" })}>← Back</button>
        <AppearanceChoice
          initialAppearance={appearance}
          onSave={async (selected) => {
            const confirmed = await services.saveAppearance(selected);
            if (confirmed === selected) setAppearance(selected);
            return confirmed;
          }}
          onContinue={() => setStage({ kind: "identity", role: stage.role })}
        />
      </div>
    );
  }

  if (stage.kind === "identity") {
    const props = {
      appearance: appearance ?? "light",
      onCreated: () => setStage({ kind: "saved", role: stage.role, state: "in_progress" }),
    };
    return (
      <div className="onboarding-start__frame">
        <button className="onboarding-start__back" onClick={() => setStage({ kind: "appearance", role: stage.role })}>← Back</button>
        {stage.role === "creator"
          ? <CreatorIdentityStep {...props} onCreate={services.beginCreator} />
          : <BrandIdentityStep {...props} onCreate={services.beginBrand} />}
      </div>
    );
  }

  const message = stage.state === "complete"
    ? "Your profile is ready. The Desk is being prepared."
    : stage.state === "choose_workspace"
      ? "You have more than one Brand workspace. Workspace selection is being prepared."
      : "Your identity is saved. The remaining setup steps are being prepared.";
  return (
    <main className="onboarding-start__status">
      <h1>{stage.role === "creator" ? "Creator setup" : "Brand setup"}</h1>
      <p>{message}</p>
      <button className="onboarding-start__secondary" onClick={() => setStage({ kind: "role" })}>Choose another path</button>
    </main>
  );
}
