"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import type { OnboardingAppearance } from "./appearance-mode";
import { BrandBusinessStep } from "./brand-business-step";
import { BrandIntentStep } from "./brand-intent-step";
import { BrandReviewStep } from "./brand-review-step";
import { BrandWorkspaceChoice } from "./brand-workspace-choice";
import { CreatorAccountsStep } from "./creator-accounts-step";
import { CreatorExperienceStep } from "./creator-experience-step";
import { CreatorNichesStep } from "./creator-niches-step";
import { CreatorWorkStep } from "./creator-work-step";
import { CreatorReviewStep } from "./creator-review-step";
import { BrandIdentityStep, CreatorIdentityStep } from "./identity-step";
import { RoleChoice, type SignupRole } from "./role-choice";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { loadAppearance, type Appearance } from "@/lib/supabase/appearance";
import {
  beginBrandSignup,
  beginCreatorSignup,
  loadAccountSignupIdentities,
  type BrandSignupIdentity,
  type CreatorSignupIdentity,
  type AccountSignupIdentities,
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
  completeBrandOnboarding, completeCreatorOnboarding,
  ensureBrandDraft, ensureCreatorDraft, loadBrandWorkEmailVerification,
  saveBrandDraft, saveCreatorDraft, type BrandDraft, type BrandDraftFields,
  type CreatorDraft, type CreatorDraftFields,
} from "@/lib/supabase/onboarding-drafts";
import { uploadAndRegisterProfileMedia, type ProfileMediaUploadPlan } from "@/lib/supabase/profile-media";
import { listCreatorConnections, type CreatorSocialConnection } from "@/lib/supabase/applications";
import { deskEntryDestination } from "@/lib/desks/desk-model";
import {
  backFromOnboardingCheck, retryOnboardingCheck, type OnboardingCheckTarget,
} from "@/lib/onboarding-check-navigation";

export type OnboardingStartServices = {
  loadAppearance: () => Promise<Appearance | null>;
  loadAccountSignupIdentities: () => Promise<AccountSignupIdentities>;
  loadCreatorResume: () => Promise<CreatorOnboardingResume>;
  loadCreatorConnections: () => Promise<CreatorSocialConnection[]>;
  loadBrandResume: (workspaceId?: string) => Promise<BrandOnboardingResume>;
  ensureCreatorDraft: (profileId: string) => Promise<CreatorDraft>;
  saveCreatorDraft: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  uploadCreatorPhoto: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
  ensureBrandDraft: (profileId: string) => Promise<BrandDraft>;
  saveBrandDraft: (draft: BrandDraft, fields: BrandDraftFields) => Promise<BrandDraft>;
  completeCreator: (profileId: string, revision: number, requestId: string) => Promise<string>;
  completeBrand: (profileId: string, revision: number, requestId: string) => Promise<string>;
  loadBrandWorkEmailVerification: (profileId: string) => Promise<boolean>;
  uploadBrandLogo: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
  beginCreator: (input: IdentityInput) => Promise<CreatorSignupIdentity>;
  beginBrand: (input: IdentityInput) => Promise<BrandSignupIdentity>;
};

type Stage =
  | { kind: "loading" }
  | { kind: "load_error" }
  | { kind: "role_conflict" }
  | { kind: "brand_workspace_unavailable" }
  | { kind: "role" }
  | { kind: "checking"; target: OnboardingCheckTarget }
  | { kind: "check_error"; target: OnboardingCheckTarget }
  | { kind: "identity"; role: SignupRole }
  | { kind: "creator_accounts"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_experience"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_niches"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_work"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_review"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "brand_business"; draft: BrandDraft; brandName: string }
  | { kind: "brand_intent"; draft: BrandDraft; brandName: string }
  | { kind: "brand_review"; draft: BrandDraft; brandName: string; workEmailVerified: boolean }
  | { kind: "choose_workspace"; workspaces: BrandWorkspaceOption[] }
  | { kind: "saved"; role: SignupRole; state: "in_progress" | "complete" };

export function ConnectedOnboardingStart({ deskReady }: {
  deskReady: { creator: boolean; brand: boolean };
}) {
  const services = useMemo<OnboardingStartServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      loadAppearance: () => loadAppearance(client),
      loadAccountSignupIdentities: () => loadAccountSignupIdentities(client),
      loadCreatorResume: () => loadCreatorOnboardingResume(client),
      loadCreatorConnections: async () => {
        const { data, error } = await client.auth.getUser();
        if (error) throw error;
        if (!data.user) throw new Error("Authentication is required to load connected accounts.");
        const connections = await listCreatorConnections(client, data.user.id);
        if (connections.some((connection) => connection.creator_user_id !== data.user.id)) {
          throw new Error("Connected account ownership could not be confirmed.");
        }
        return connections;
      },
      loadBrandResume: (workspaceId) => loadBrandOnboardingResume(client, workspaceId),
      ensureCreatorDraft: (profileId) => ensureCreatorDraft(client, profileId),
      saveCreatorDraft: (draft, fields) => saveCreatorDraft(client, draft.profile_id, draft.revision, fields),
      uploadCreatorPhoto: (plan, file) => uploadAndRegisterProfileMedia(client, plan, file),
      ensureBrandDraft: (profileId) => ensureBrandDraft(client, profileId),
      saveBrandDraft: (draft, fields) => saveBrandDraft(client, draft.profile_id, draft.revision, fields),
      completeCreator: (profileId, revision, requestId) => completeCreatorOnboarding(client, profileId, revision, requestId),
      completeBrand: (profileId, revision, requestId) => completeBrandOnboarding(client, profileId, revision, requestId),
      loadBrandWorkEmailVerification: (profileId) => loadBrandWorkEmailVerification(client, profileId),
      uploadBrandLogo: (plan, file) => uploadAndRegisterProfileMedia(client, plan, file),
      beginCreator: (input) => beginCreatorSignup(client, input),
      beginBrand: (input) => beginBrandSignup(client, input),
    };
  }, []);
  return <OnboardingStart services={services} deskReady={deskReady} />;
}

export function OnboardingStart({ services, deskReady }: {
  services: OnboardingStartServices;
  deskReady: { creator: boolean; brand: boolean };
}) {
  const [stage, setStage] = useState<Stage>({ kind: "loading" });
  const [appearance, setAppearance] = useState<Appearance | null>(null);
  const [deviceAppearance, setDeviceAppearance] = useState<OnboardingAppearance>("light");
  const [loadAttempt, setLoadAttempt] = useState(0);
  const checkToken = useRef(0);
  const completionRequestIds = useRef(new Map<string, string>());

  function completionRequestId(role: SignupRole, profileId: string) {
    const key = `${role}:${profileId}`;
    const pending = completionRequestIds.current.get(key);
    if (pending) return pending;
    const requestId = crypto.randomUUID();
    completionRequestIds.current.set(key, requestId);
    return requestId;
  }

  async function presentBrandReview(draft: BrandDraft, brandName: string, token: number) {
    const workEmailVerified = await services.loadBrandWorkEmailVerification(draft.profile_id);
    if (token !== checkToken.current) return;
    setStage({ kind: "brand_review", draft, brandName, workEmailVerified });
  }

  useEffect(() => {
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const syncDeviceAppearance = () => setDeviceAppearance(media.matches ? "dark" : "light");
    syncDeviceAppearance();
    media.addEventListener("change", syncDeviceAppearance);
    return () => media.removeEventListener("change", syncDeviceAppearance);
  }, []);

  const effectiveAppearance: OnboardingAppearance = appearance === "dark"
    ? "dark"
    : appearance === "light" ? "light" : deviceAppearance;

  useEffect(() => {
    let active = true;
    const token = ++checkToken.current;
    void (async () => {
      try {
        const [stored, identities] = await Promise.all([
          services.loadAppearance(),
          services.loadAccountSignupIdentities(),
        ]);
        if (!active || token !== checkToken.current) return;
        setAppearance(stored);

        if (identities.role === "conflict") {
          setStage({ kind: "role_conflict" });
        } else if (identities.role === "creator" && identities.creator) {
          await presentCreatorResume(await services.loadCreatorResume(), token);
        } else if (identities.role === "brand" && identities.brands.length > 0) {
          await presentBrandResume(await services.loadBrandResume(), token);
        } else if (identities.role === "brand") {
          setStage({ kind: "brand_workspace_unavailable" });
        } else {
          setStage({ kind: "role" });
        }
      } catch {
        if (active && token === checkToken.current) setStage({ kind: "load_error" });
      }
    })();
    return () => {
      active = false;
      if (token === checkToken.current) checkToken.current++;
    };
  }, [services, loadAttempt]);

  async function presentBrandResume(resume: BrandOnboardingResume, token: number) {
    if (token !== checkToken.current) return;
    if (resume.kind === "identity_required") {
      setStage({ kind: "identity", role: "brand" });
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
      await presentBrandReview(resume.draft, resume.brandName, token);
    } else {
      throw new Error("Brand review draft is unavailable.");
    }
  }

  async function presentCreatorResume(resume: CreatorOnboardingResume, token: number) {
    if (token !== checkToken.current) return;
    if (resume.kind === "identity_required") {
      setStage({ kind: "identity", role: "creator" });
    } else if (resume.kind === "creator_ready") {
      setStage({ kind: "saved", role: "creator", state: "complete" });
    } else {
      const draft = resume.draft ?? await services.ensureCreatorDraft(resume.profileId);
      if (token !== checkToken.current) return;
      const connections = await services.loadCreatorConnections();
      if (token !== checkToken.current) return;
      if (resume.screen === "CON-ONB-001") {
        setStage({ kind: "creator_accounts", draft, displayName: resume.displayName, handle: resume.handle, connections });
      } else if (resume.screen === "CON-ONB-002") {
        setStage({ kind: "creator_experience", draft, displayName: resume.displayName, handle: resume.handle, connections });
      } else if (resume.screen === "CON-ONB-003") {
        setStage({ kind: "creator_niches", draft, displayName: resume.displayName, handle: resume.handle, connections });
      } else if (resume.screen === "CON-ONB-004") {
        setStage({ kind: "creator_work", draft, displayName: resume.displayName, handle: resume.handle, connections });
      } else {
        setStage({ kind: "creator_review", draft, displayName: resume.displayName, handle: resume.handle, connections });
      }
    }
  }

  async function chooseRole(role: SignupRole) {
    const token = ++checkToken.current;
    const target: OnboardingCheckTarget = { kind: "role", role };
    setStage({ kind: "checking", target });
    try {
      if (role === "creator") {
        const resume = await services.loadCreatorResume();
        await presentCreatorResume(resume, token);
      } else {
        const resume = await services.loadBrandResume();
        if (token !== checkToken.current) return;
        await presentBrandResume(resume, token);
      }
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", target });
    }
  }

  async function chooseWorkspace(workspaceId: string, workspaces?: BrandWorkspaceOption[]) {
    const token = ++checkToken.current;
    const target: OnboardingCheckTarget = { kind: "workspace", workspaceId, workspaces };
    setStage({ kind: "checking", target });
    try {
      const resume = await services.loadBrandResume(workspaceId);
      await presentBrandResume(resume, token);
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", target });
    }
  }

  async function showBrandReview(draft: BrandDraft, brandName: string) {
    const token = ++checkToken.current;
    const target: OnboardingCheckTarget = { kind: "brand_review", draft, brandName };
    setStage({ kind: "checking", target });
    try {
      await presentBrandReview(draft, brandName, token);
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", target });
    }
  }

  async function finishCreatorSetup(draft: CreatorDraft) {
    await services.completeCreator(
      draft.profile_id, draft.revision, completionRequestId("creator", draft.profile_id),
    );
    setStage({ kind: "saved", role: "creator", state: "complete" });
  }

  async function finishBrandSetup(draft: BrandDraft) {
    await services.completeBrand(
      draft.profile_id, draft.revision, completionRequestId("brand", draft.profile_id),
    );
    setStage({ kind: "saved", role: "brand", state: "complete" });
  }

  if (stage.kind === "loading") {
    return <main className="onboarding-start__status" role="status">Loading your setup…</main>;
  }
  if (stage.kind === "role_conflict") {
    return (
      <main className="onboarding-start__status" aria-labelledby="onboarding-role-conflict-title">
        <h1 id="onboarding-role-conflict-title">This account has conflicting workspace access.</h1>
        <p>Cosign accounts are either Creator or Brand. Contact support so we can review the account and restore the correct access.</p>
        <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noreferrer">Contact Cosign support on Discord</a>
      </main>
    );
  }
  if (stage.kind === "brand_workspace_unavailable") {
    return (
      <main className="onboarding-start__status" aria-labelledby="onboarding-brand-unavailable-title">
        <h1 id="onboarding-brand-unavailable-title">No Brand workspace is available.</h1>
        <p>This account is assigned to the Brand section, but no workspace you can currently access can be resumed here. Contact support if you think this is a mistake.</p>
        <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noreferrer">Contact Cosign support on Discord</a>
      </main>
    );
  }
  if (stage.kind === "checking") {
    return (
      <main className="onboarding-start__status">
        <p role="status">Loading your setup…</p>
        <button className="onboarding-start__secondary" onClick={() => {
          checkToken.current++;
          setStage(backFromOnboardingCheck(stage.target));
        }}>Back</button>
      </main>
    );
  }
  if (stage.kind === "load_error" || stage.kind === "check_error") {
    return (
      <main className="onboarding-start__status">
        <h1>We couldn’t load your setup.</h1>
        <p>Your saved information is still on your account.</p>
        <button onClick={() => {
          if (stage.kind === "check_error") retryOnboardingCheck(
            stage.target,
            (role) => { void chooseRole(role); },
            (workspaceId, workspaces) => { void chooseWorkspace(workspaceId, workspaces); },
            (draft, brandName) => { void showBrandReview(draft, brandName); },
          );
          else { setStage({ kind: "loading" }); setLoadAttempt((attempt) => attempt + 1); }
        }}>Retry</button>
        {stage.kind === "check_error" && <button className="onboarding-start__secondary" onClick={() => setStage(backFromOnboardingCheck(stage.target))}>Back</button>}
      </main>
    );
  }
  if (stage.kind === "role") return <RoleChoice appearance={effectiveAppearance} onContinue={(role) => { void chooseRole(role); }} />;

  if (stage.kind === "choose_workspace") return <BrandWorkspaceChoice
    appearance={effectiveAppearance}
    workspaces={stage.workspaces}
    onChoose={(workspaceId) => { void chooseWorkspace(workspaceId, stage.workspaces); }}
    onBack={() => setStage({ kind: "role" })}
  />;

  if (stage.kind === "identity") {
    const props = {
      appearance: effectiveAppearance,
      onCreated: () => {
        const token = ++checkToken.current;
        setStage({ kind: "checking", target: { kind: "role", role: "creator" } });
        void services.loadCreatorResume().then((resume) => presentCreatorResume(resume, token))
          .catch(() => { if (token === checkToken.current) setStage({ kind: "check_error", target: { kind: "role", role: "creator" } }); });
      },
    };
    return (
      <div className="onboarding-start__frame">
        <button className="onboarding-start__back" onClick={() => setStage({ kind: "role" })}>← Back</button>
        {stage.role === "creator"
          ? <CreatorIdentityStep {...props} onCreate={services.beginCreator} />
          : <BrandIdentityStep appearance={props.appearance} onCreate={services.beginBrand} onCreated={(identity) => {
              const token = ++checkToken.current;
              setStage({ kind: "checking", target: { kind: "workspace", workspaceId: identity.workspaceId } });
              void services.loadBrandResume(identity.workspaceId).then(async (resume) => {
                if (token === checkToken.current) await presentBrandResume(resume, token);
              }).catch(() => { if (token === checkToken.current) setStage({ kind: "check_error", target: { kind: "workspace", workspaceId: identity.workspaceId } }); });
            }} />}
      </div>
    );
  }

  if (stage.kind === "creator_accounts") {
    return <CreatorAccountsStep
      appearance={effectiveAppearance}
      displayName={stage.displayName}
      handle={stage.handle}
      connections={stage.connections}
      draft={stage.draft}
      onUploadPhoto={services.uploadCreatorPhoto}
      onSave={services.saveCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_experience", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={() => setStage({ kind: "role" })}
    />;
  }

  if (stage.kind === "creator_experience") {
    return <CreatorExperienceStep
      appearance={effectiveAppearance}
      draft={stage.draft}
      onSave={services.saveCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_niches", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={(draft) => setStage({ kind: "creator_accounts", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
    />;
  }

  if (stage.kind === "creator_niches") {
    return <CreatorNichesStep appearance={effectiveAppearance} draft={stage.draft}
      onSave={services.saveCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_work", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={(draft) => setStage({ kind: "creator_experience", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
    />;
  }

  if (stage.kind === "creator_work") {
    return <CreatorWorkStep appearance={effectiveAppearance} draft={stage.draft}
      onSave={services.saveCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_review", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={(draft) => setStage({ kind: "creator_niches", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
    />;
  }

  if (stage.kind === "creator_review") {
    const previous = { draft: stage.draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections };
    return <CreatorReviewStep appearance={effectiveAppearance} {...previous}
      onEditAccounts={() => setStage({ kind: "creator_accounts", ...previous })}
      onEditExperience={() => setStage({ kind: "creator_experience", ...previous })}
      onEditNiches={() => setStage({ kind: "creator_niches", ...previous })}
      onEditWork={() => setStage({ kind: "creator_work", ...previous })}
      onSaveProgress={() => setStage({ kind: "saved", role: "creator", state: "in_progress" })}
      onComplete={() => finishCreatorSetup(stage.draft)}
    />;
  }

  if (stage.kind === "brand_business") {
    return (
      <div className="onboarding-start__frame">
        <BrandBusinessStep
          appearance={effectiveAppearance}
          brandName={stage.brandName}
          draft={stage.draft}
          onUploadLogo={services.uploadBrandLogo}
          onSave={services.saveBrandDraft}
          onSaved={(draft) => setStage({ kind: "brand_intent", draft, brandName: stage.brandName })}
          onBack={() => setStage({ kind: "role" })}
        />
      </div>
    );
  }

  if (stage.kind === "brand_intent") {
    return (
      <BrandIntentStep
        appearance={effectiveAppearance}
        draft={stage.draft}
        onSave={services.saveBrandDraft}
        onSaved={(draft) => { void showBrandReview(draft, stage.brandName); }}
        onBack={(draft) => setStage({ kind: "brand_business", draft, brandName: stage.brandName })}
      />
    );
  }

  if (stage.kind === "brand_review") {
    return <BrandReviewStep
      appearance={effectiveAppearance}
      brandName={stage.brandName}
      draft={stage.draft}
      workEmailVerified={stage.workEmailVerified}
      onEditBusiness={() => setStage({ kind: "brand_business", draft: stage.draft, brandName: stage.brandName })}
      onEditIntent={() => setStage({ kind: "brand_intent", draft: stage.draft, brandName: stage.brandName })}
      onSaveProgress={() => setStage({ kind: "saved", role: "brand", state: "in_progress" })}
      onComplete={() => finishBrandSetup(stage.draft)}
    />;
  }

  const deskHref = stage.state === "complete"
    ? deskEntryDestination(stage.role, deskReady)
    : null;
  const message = stage.state === "complete"
    ? deskHref
      ? "Your profile is ready. Open your role-specific Desk to see what’s next."
      : "Your profile is ready and your information is saved. Your Desk will open after its preview checks are complete."
    : stage.role === "creator"
      ? "Your Creator profile is saved. Social account linking isn’t available in this build, so Creator setup can’t finish yet."
      : "Your Brand profile is saved. Work-email verification isn’t available in this build, so setup can’t finish yet.";
  return (
    <main className="onboarding-start__status">
      <h1>{stage.role === "creator" ? "Creator setup" : "Brand setup"}</h1>
      <p>{message}</p>
      {deskHref
        ? <Link className="onboarding-start__primary" href={deskHref}>Open {stage.role === "creator" ? "Creator" : "Brand"} Desk</Link>
        : stage.state === "complete"
          ? <p role="status">Your setup is saved.</p>
          : <button className="onboarding-start__secondary" onClick={() => { void chooseRole(stage.role); }}>Return to review</button>}
    </main>
  );
}
