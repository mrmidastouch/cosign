"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { AppearanceChoice, type OnboardingAppearance } from "./appearance-choice";
import { BrandBusinessStep } from "./brand-business-step";
import { BrandIntentStep } from "./brand-intent-step";
import { BrandReviewStep } from "./brand-review-step";
import { BrandWorkspaceChoice } from "./brand-workspace-choice";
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
  type BrandWorkspaceOption,
  type CreatorOnboardingResume,
} from "@/lib/supabase/onboarding-resume";
import type { IdentityInput } from "@/lib/onboarding-validation";
import {
  ensureBrandDraft, ensureCreatorDraft, saveBrandDraft,
  type BrandDraft, type BrandDraftFields,
} from "@/lib/supabase/onboarding-drafts";
import { uploadAndRegisterProfileMedia, type ProfileMediaUploadPlan } from "@/lib/supabase/profile-media";

export type OnboardingStartServices = {
  loadAppearance: () => Promise<Appearance | null>;
  saveAppearance: (appearance: OnboardingAppearance) => Promise<Appearance>;
  loadCreatorResume: () => Promise<CreatorOnboardingResume>;
  loadBrandResume: (workspaceId?: string) => Promise<BrandOnboardingResume>;
  ensureBrandDraft: (profileId: string) => Promise<BrandDraft>;
  saveBrandDraft: (draft: BrandDraft, fields: BrandDraftFields) => Promise<BrandDraft>;
  uploadBrandLogo: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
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
  | { kind: "brand_business"; draft: BrandDraft; brandName: string }
  | { kind: "brand_intent"; draft: BrandDraft; brandName: string }
  | { kind: "brand_review"; draft: BrandDraft; brandName: string }
  | { kind: "choose_workspace"; workspaces: BrandWorkspaceOption[] }
  | { kind: "saved"; role: SignupRole; state: "in_progress" | "complete" };

export function ConnectedOnboardingStart() {
  const services = useMemo<OnboardingStartServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      loadAppearance: () => loadAppearance(client),
      saveAppearance: (appearance) => saveAppearance(client, appearance),
      loadCreatorResume: () => loadCreatorOnboardingResume(client),
      loadBrandResume: (workspaceId) => loadBrandOnboardingResume(client, workspaceId),
      ensureBrandDraft: (profileId) => ensureBrandDraft(client, profileId),
      saveBrandDraft: (draft, fields) => saveBrandDraft(client, draft.profile_id, draft.revision, fields),
      uploadBrandLogo: (plan, file) => uploadAndRegisterProfileMedia(client, plan, file),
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

  async function presentBrandResume(resume: BrandOnboardingResume, token: number) {
    if (token !== checkToken.current) return;
    if (resume.kind === "identity_required") {
      setStage({ kind: "appearance", role: "brand" });
    } else if (resume.kind === "choose_brand_workspace") {
      setStage({ kind: "choose_workspace", workspaces: resume.workspaces });
    } else if (resume.kind === "brand_ready") {
      setStage({ kind: "saved", role: "brand", state: "complete" });
    } else if (resume.screen === "BR-ONB-001" || resume.screen === "BR-ONB-002") {
      const draft = resume.draft ?? await services.ensureBrandDraft(resume.profileId);
      if (token === checkToken.current) setStage(resume.screen === "BR-ONB-001"
        ? { kind: "brand_business", draft, brandName: resume.brandName }
        : { kind: "brand_intent", draft, brandName: resume.brandName });
    } else if (resume.draft) {
      setStage({ kind: "brand_review", draft: resume.draft, brandName: resume.brandName });
    } else {
      throw new Error("Brand review draft is unavailable.");
    }
  }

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
        await presentBrandResume(resume, token);
      }
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", role });
    }
  }

  async function chooseWorkspace(workspaceId: string) {
    const token = ++checkToken.current;
    setStage({ kind: "checking", role: "brand" });
    try {
      const resume = await services.loadBrandResume(workspaceId);
      await presentBrandResume(resume, token);
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", role: "brand" });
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

  if (stage.kind === "choose_workspace") return <BrandWorkspaceChoice
    appearance={appearance ?? "light"}
    workspaces={stage.workspaces}
    onChoose={(workspaceId) => { void chooseWorkspace(workspaceId); }}
    onBack={() => setStage({ kind: "role" })}
  />;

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
          : <BrandIdentityStep appearance={props.appearance} onCreate={services.beginBrand} onCreated={(identity) => {
              const token = ++checkToken.current;
              setStage({ kind: "checking", role: "brand" });
              void services.loadBrandResume(identity.workspaceId).then(async (resume) => {
                if (token === checkToken.current) await presentBrandResume(resume, token);
              }).catch(() => { if (token === checkToken.current) setStage({ kind: "check_error", role: "brand" }); });
            }} />}
      </div>
    );
  }

  if (stage.kind === "brand_business") {
    return (
      <div className="onboarding-start__frame">
        <BrandBusinessStep
          appearance={appearance ?? "light"}
          brandName={stage.brandName}
          draft={stage.draft}
          onUploadLogo={services.uploadBrandLogo}
          onSave={(fields) => services.saveBrandDraft(stage.draft, fields)}
          onSaved={(draft) => setStage({ kind: "brand_intent", draft, brandName: stage.brandName })}
          onBack={() => setStage({ kind: "role" })}
        />
      </div>
    );
  }

  if (stage.kind === "brand_intent") {
    return (
      <BrandIntentStep
        appearance={appearance ?? "light"}
        draft={stage.draft}
        onSave={(fields) => services.saveBrandDraft(stage.draft, fields)}
        onSaved={(draft) => setStage({ kind: "brand_review", draft, brandName: stage.brandName })}
        onBack={() => setStage({ kind: "brand_business", draft: stage.draft, brandName: stage.brandName })}
      />
    );
  }

  if (stage.kind === "brand_review") {
    return <BrandReviewStep
      appearance={appearance ?? "light"}
      brandName={stage.brandName}
      draft={stage.draft}
      onEditBusiness={() => setStage({ kind: "brand_business", draft: stage.draft, brandName: stage.brandName })}
      onEditIntent={() => setStage({ kind: "brand_intent", draft: stage.draft, brandName: stage.brandName })}
    />;
  }

  const message = stage.state === "complete"
    ? "Your profile is ready. The Desk is being prepared."
    : "Your identity is saved. The remaining setup steps are being prepared.";
  return (
    <main className="onboarding-start__status">
      <h1>{stage.role === "creator" ? "Creator setup" : "Brand setup"}</h1>
      <p>{message}</p>
      <button className="onboarding-start__secondary" onClick={() => setStage({ kind: "role" })}>Choose another path</button>
    </main>
  );
}
