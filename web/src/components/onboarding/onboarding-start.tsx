"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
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
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  brandWorkspaceOnboardingReturnTo, creatorCampaignReturnFromOnboarding, emailAuthSignInHref, onboardingRoleReturnTo,
} from "@/lib/supabase/email-auth-routing.mjs";
import type { Database } from "@/lib/supabase/database.types";
import type { SupabaseClient } from "@supabase/supabase-js";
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
  ensureBrandDraft, ensureCreatorDraft, loadBrandDraft, loadCreatorDraft, loadBrandWorkEmailVerification,
  OnboardingCompletionConflictError,
  saveBrandDraft, saveCreatorDraft, type BrandDraft, type BrandDraftFields,
  type CreatorDraft, type CreatorDraftFields,
} from "@/lib/supabase/onboarding-drafts";
import { uploadAndRegisterProfileMedia, type ProfileMediaUploadPlan } from "@/lib/supabase/profile-media";
import { listCreatorConnections, type CreatorSocialConnection } from "@/lib/supabase/applications";
import { deskEntryDestination } from "@/lib/desks/desk-model";
import { requestBrandWorkEmailVerification } from "@/lib/supabase/brand-work-email-verification";
import styles from "./onboarding-entry.module.css";
import {
  backFromOnboardingCheck, retryOnboardingCheck, type OnboardingCheckTarget,
} from "@/lib/onboarding-check-navigation";

export type OnboardingStartServices = {
  observeAuth: (listener: (event: string, userId: string | null) => void) => () => void;
  loadAppearance: () => Promise<Appearance | null>;
  loadAccountSignupIdentities: () => Promise<AccountSignupIdentities>;
  loadCreatorResume: () => Promise<CreatorOnboardingResume>;
  loadCreatorConnections: () => Promise<CreatorSocialConnection[]>;
  loadBrandResume: (workspaceId?: string) => Promise<BrandOnboardingResume>;
  loadCreatorDraft: (draft: CreatorDraft) => Promise<CreatorDraft | null>;
  loadBrandDraft: (draft: BrandDraft) => Promise<BrandDraft | null>;
  ensureCreatorDraft: (profileId: string) => Promise<CreatorDraft>;
  saveCreatorDraft: (draft: CreatorDraft, fields: CreatorDraftFields) => Promise<CreatorDraft>;
  uploadCreatorPhoto: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
  ensureBrandDraft: (profileId: string) => Promise<BrandDraft>;
  saveBrandDraft: (draft: BrandDraft, fields: BrandDraftFields) => Promise<BrandDraft>;
  completeCreator: (profileId: string, revision: number, requestId: string) => Promise<string>;
  completeBrand: (profileId: string, revision: number, requestId: string) => Promise<string>;
  loadBrandWorkEmailVerification: (profileId: string) => Promise<boolean>;
  requestBrandWorkEmailVerification: (profileId: string) => Promise<void>;
  uploadBrandLogo: (plan: ProfileMediaUploadPlan, file: File) => Promise<string>;
  beginCreator: (input: IdentityInput) => Promise<CreatorSignupIdentity>;
  beginBrand: (input: IdentityInput) => Promise<BrandSignupIdentity>;
};

type Stage =
  | { kind: "loading" }
  | { kind: "load_error" }
  | { kind: "role_conflict" }
  | { kind: "brand_workspace_unavailable"; otherWorkspaces: boolean }
  | { kind: "staff" }
  | { kind: "role" }
  | { kind: "checking"; target: OnboardingCheckTarget }
  | { kind: "check_error"; target: OnboardingCheckTarget }
  | { kind: "identity"; role: SignupRole }
  | { kind: "creator_accounts"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_experience"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_niches"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_work"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "creator_review"; draft: CreatorDraft; displayName: string; handle: string; connections: CreatorSocialConnection[] }
  | { kind: "brand_business"; draft: BrandDraft; brandName: string; workspaceId: string }
  | { kind: "brand_intent"; draft: BrandDraft; brandName: string; workspaceId: string }
  | { kind: "brand_review"; draft: BrandDraft; brandName: string; workspaceId: string; workEmailVerified: boolean }
  | { kind: "choose_workspace"; workspaces: BrandWorkspaceOption[] }
  | { kind: "saved"; role: SignupRole; state: "in_progress" | "complete"; workspaceId?: string };

export function ConnectedOnboardingStart({ userId, deskReady, initialRole, initialWorkspaceId, initialCampaignReturn, initialReturnTo, canConnectYouTube = false }: {
  userId: string;
  deskReady: { creator: boolean; brand: boolean };
  initialRole?: SignupRole;
  initialWorkspaceId?: string;
  initialCampaignReturn?: string;
  initialReturnTo?: string;
  canConnectYouTube?: boolean;
}) {
  const [savedCampaign, setSavedCampaign] = useState<{ owner: string; setup: string; campaign: string } | null>(null);
  const normalizedOwner = userId.toLowerCase();
  useEffect(() => {
    const storageKey = `cosign:onboarding-campaign:${normalizedOwner}`;
    try {
      if (initialReturnTo && initialCampaignReturn
          && creatorCampaignReturnFromOnboarding(initialReturnTo) === initialCampaignReturn) {
        window.sessionStorage.setItem(storageKey, initialReturnTo);
        setSavedCampaign({ owner: normalizedOwner, setup: initialReturnTo, campaign: initialCampaignReturn });
      } else if (initialRole !== "brand" && !initialWorkspaceId) {
        const setup = window.sessionStorage.getItem(storageKey);
        const campaign = creatorCampaignReturnFromOnboarding(setup);
        setSavedCampaign(setup && campaign ? { owner: normalizedOwner, setup, campaign } : null);
      } else {
        setSavedCampaign(null);
      }
    } catch {
      setSavedCampaign(null);
    }
  }, [normalizedOwner, initialCampaignReturn, initialReturnTo, initialRole, initialWorkspaceId]);
  const services = useMemo<OnboardingStartServices>(() => {
    const client = createBrowserSupabaseClient();
    const withOwner = <T,>(request: (ownerClient: SupabaseClient<Database>) => Promise<T>) =>
      runWithOwnerAccess(client, userId, request);
    return {
      observeAuth: (listener) => {
        const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
          listener(event, session?.user.id ?? null);
        });
        return () => subscription.unsubscribe();
      },
      loadAppearance: () => withOwner((ownerClient) => loadAppearance(ownerClient)),
      loadAccountSignupIdentities: () => withOwner((ownerClient) => loadAccountSignupIdentities(ownerClient)),
      loadCreatorResume: () => withOwner((ownerClient) => loadCreatorOnboardingResume(ownerClient)),
      loadCreatorConnections: () => withOwner(async (ownerClient) => {
        const { data, error } = await ownerClient.auth.getUser();
        if (error) throw error;
        if (!data.user) throw new Error("Authentication is required to load connected accounts.");
        const connections = await listCreatorConnections(ownerClient, data.user.id);
        if (connections.some((connection) => connection.creator_user_id !== data.user.id)) {
          throw new Error("Connected account ownership could not be confirmed.");
        }
        return connections;
      }),
      loadBrandResume: (workspaceId) => withOwner((ownerClient) => loadBrandOnboardingResume(ownerClient, workspaceId)),
      loadCreatorDraft: (draft) => withOwner((ownerClient) => loadCreatorDraft(ownerClient, draft.profile_id)),
      loadBrandDraft: (draft) => withOwner((ownerClient) => loadBrandDraft(ownerClient, draft.profile_id)),
      ensureCreatorDraft: (profileId) => withOwner((ownerClient) => ensureCreatorDraft(ownerClient, profileId)),
      saveCreatorDraft: (draft, fields) => withOwner((ownerClient) => saveCreatorDraft(ownerClient, draft.profile_id, draft.revision, fields)),
      uploadCreatorPhoto: (plan, file) => withOwner((ownerClient) => uploadAndRegisterProfileMedia(ownerClient, plan, file)),
      ensureBrandDraft: (profileId) => withOwner((ownerClient) => ensureBrandDraft(ownerClient, profileId)),
      saveBrandDraft: (draft, fields) => withOwner((ownerClient) => saveBrandDraft(ownerClient, draft.profile_id, draft.revision, fields)),
      completeCreator: (profileId, revision, requestId) => withOwner((ownerClient) => completeCreatorOnboarding(ownerClient, profileId, revision, requestId)),
      completeBrand: (profileId, revision, requestId) => withOwner((ownerClient) => completeBrandOnboarding(ownerClient, profileId, revision, requestId)),
      loadBrandWorkEmailVerification: (profileId) => withOwner((ownerClient) => loadBrandWorkEmailVerification(ownerClient, profileId)),
      requestBrandWorkEmailVerification: (profileId) => withOwner((ownerClient) => requestBrandWorkEmailVerification(ownerClient, profileId)),
      uploadBrandLogo: (plan, file) => withOwner((ownerClient) => uploadAndRegisterProfileMedia(ownerClient, plan, file)),
      beginCreator: (input) => withOwner((ownerClient) => beginCreatorSignup(ownerClient, input)),
      beginBrand: (input) => withOwner((ownerClient) => beginBrandSignup(ownerClient, input)),
    };
  }, [userId]);
  const restoredCampaign = initialRole !== "brand" && !initialWorkspaceId && savedCampaign?.owner === normalizedOwner
    ? savedCampaign : null;
  const target = initialReturnTo ?? restoredCampaign?.setup ?? brandWorkspaceOnboardingReturnTo(initialWorkspaceId) ?? onboardingRoleReturnTo(initialRole) ?? "/onboarding";
  return <OnboardingStart key={`${userId.toLowerCase()}:${target}`}
    userId={userId} services={services} deskReady={deskReady} canConnectYouTube={canConnectYouTube}
    initialRole={initialRole} initialWorkspaceId={initialWorkspaceId} returnTo={target} campaignReturn={initialCampaignReturn ?? restoredCampaign?.campaign}/>;
}

export function OnboardingStart({ userId, services, deskReady, initialRole, initialWorkspaceId, returnTo = "/onboarding", campaignReturn, canConnectYouTube = false }: {
  userId: string;
  services: OnboardingStartServices;
  deskReady: { creator: boolean; brand: boolean };
  initialRole?: SignupRole;
  initialWorkspaceId?: string;
  returnTo?: string;
  campaignReturn?: string;
  canConnectYouTube?: boolean;
}) {
  const router = useRouter();
  const [stage, setStage] = useState<Stage>({ kind: "loading" });
  const [appearance, setAppearance] = useState<Appearance | null>(null);
  const [deviceAppearance, setDeviceAppearance] = useState<OnboardingAppearance>("light");
  const [ownerReady, setOwnerReady] = useState(false);
  const [sessionChanged, setSessionChanged] = useState(false);
  const [loadAttempt, setLoadAttempt] = useState(0);
  const checkToken = useRef(0);
  const completionRequestIds = useRef(new Map<string, string>());
  const authMatchesRef = useRef(false);
  const sessionChangedRef = useRef(false);

  function completionRequestId(role: SignupRole, profileId: string, revision: number) {
    const key = `${role}:${profileId}:${revision}`;
    const pending = completionRequestIds.current.get(key);
    if (pending) return pending;
    const requestId = crypto.randomUUID();
    completionRequestIds.current.set(key, requestId);
    return requestId;
  }

  async function presentBrandReview(draft: BrandDraft, brandName: string, workspaceId: string, token: number) {
    const workEmailVerified = await services.loadBrandWorkEmailVerification(draft.profile_id);
    if (token !== checkToken.current) return;
    setStage({ kind: "brand_review", draft, brandName, workspaceId, workEmailVerified });
  }

  useEffect(() => {
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const syncDeviceAppearance = () => setDeviceAppearance(media.matches ? "dark" : "light");
    syncDeviceAppearance();
    media.addEventListener("change", syncDeviceAppearance);
    return () => media.removeEventListener("change", syncDeviceAppearance);
  }, []);

  useEffect(() => services.observeAuth((event, currentUserId) => {
    const matchesOwner = currentUserId?.toLowerCase() === userId.toLowerCase();
    if (event === "INITIAL_SESSION") {
      if (!matchesOwner) {
        invalidateOwner();
        return;
      }
      authMatchesRef.current = true;
      sessionChangedRef.current = false;
      setOwnerReady(true);
      setSessionChanged(false);
      return;
    }
    if (matchesOwner && authMatchesRef.current) return;
    if (matchesOwner) {
      authMatchesRef.current = true;
      sessionChangedRef.current = false;
      setOwnerReady(true);
      setSessionChanged(false);
      setStage({ kind: "loading" });
      setLoadAttempt((attempt) => attempt + 1);
      return;
    }
    invalidateOwner();
  }), [services, userId]);

  function invalidateOwner() {
    if (!authMatchesRef.current && sessionChangedRef.current) return;
    authMatchesRef.current = false;
    sessionChangedRef.current = true;
    setOwnerReady(false);
    setSessionChanged(true);
    checkToken.current += 1;
    completionRequestIds.current.clear();
    setStage({ kind: "loading" });
  }

  const effectiveAppearance: OnboardingAppearance = appearance === "dark"
    ? "dark"
    : appearance === "light" ? "light" : deviceAppearance;
  const statusClass = `onboarding-start__status ${styles.state}${effectiveAppearance === "dark" ? ` ${styles.stateDark}` : ""}`;

  useEffect(() => {
    if (!ownerReady) return;
    let active = true;
    const token = ++checkToken.current;
    void (async () => {
      try {
        const [stored, identities] = await Promise.all([
          services.loadAppearance().catch(() => null),
          services.loadAccountSignupIdentities(),
        ]);
        if (!active || token !== checkToken.current) return;
        setAppearance(stored);

        if (identities.role === "conflict") {
          setStage({ kind: "role_conflict" });
        } else if (identities.role === "staff") {
          setStage({ kind: "staff" });
        } else if (identities.role === "creator" && identities.creator) {
          await presentCreatorResume(await services.loadCreatorResume(), token);
        } else if (identities.role === "brand" && identities.brands.length > 0) {
          if (initialWorkspaceId && !identities.brands.some(({ workspaceId }) => workspaceId === initialWorkspaceId)) {
            setStage({ kind: "brand_workspace_unavailable", otherWorkspaces: true });
          } else {
            await presentBrandResume(await services.loadBrandResume(initialWorkspaceId), token);
          }
        } else if (identities.role === "brand" || initialWorkspaceId) {
          setStage({ kind: "brand_workspace_unavailable", otherWorkspaces: false });
        } else if (identities.role === "unassigned" && initialRole) {
          await chooseRole(initialRole);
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
  }, [services, ownerReady, loadAttempt, initialRole, initialWorkspaceId]);

  if (!ownerReady) {
    return <main className={statusClass} role={sessionChanged ? "alert" : "status"}>
      {sessionChanged
        ? <><h1>Your sign-in changed.</h1><p>Sign in with the account that started this setup to continue.</p>
            <Link href={emailAuthSignInHref(returnTo, "/app", true)}>Sign in</Link></>
        : <p>Checking your sign-in…</p>}
    </main>;
  }

  async function presentBrandResume(resume: BrandOnboardingResume, token: number) {
    if (token !== checkToken.current) return;
    if (resume.kind === "identity_required") {
      setStage({ kind: "identity", role: "brand" });
    } else if (resume.kind === "choose_brand_workspace") {
      setStage({ kind: "choose_workspace", workspaces: resume.workspaces });
    } else if (resume.kind === "brand_ready") {
      setStage({ kind: "saved", role: "brand", state: "complete", workspaceId: resume.workspaceId });
    } else if (resume.screen === "BR-ONB-001" || resume.screen === "BR-ONB-002") {
      const draft = resume.draft ?? await services.ensureBrandDraft(resume.profileId);
      if (token === checkToken.current) setStage(resume.screen === "BR-ONB-001"
        ? { kind: "brand_business", draft, brandName: resume.brandName, workspaceId: resume.workspaceId }
        : { kind: "brand_intent", draft, brandName: resume.brandName, workspaceId: resume.workspaceId });
    } else if (resume.draft) {
      await presentBrandReview(resume.draft, resume.brandName, resume.workspaceId, token);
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

  async function showBrandReview(draft: BrandDraft, brandName: string, workspaceId: string) {
    const token = ++checkToken.current;
    const target: OnboardingCheckTarget = { kind: "brand_review", draft, brandName, workspaceId };
    setStage({ kind: "checking", target });
    try {
      await presentBrandReview(draft, brandName, workspaceId, token);
    } catch {
      if (token === checkToken.current) setStage({ kind: "check_error", target });
    }
  }

  async function finishSetup(review: Extract<Stage, { kind: "creator_review" | "brand_review" }>) {
    const token = checkToken.current;
    const { profile_id: profileId, revision } = review.draft;
    const role = review.kind === "brand_review" ? "brand" : "creator";
    const requestId = completionRequestId(role, profileId, revision);
    try {
      const complete = role === "brand" ? services.completeBrand : services.completeCreator;
      await complete(profileId, revision, requestId);
    } catch (error) {
      if (token !== checkToken.current) return;
      if (error instanceof OnboardingCompletionConflictError) {
        if (review.kind === "brand_review") await chooseWorkspace(review.workspaceId);
        else await chooseRole("creator");
        return;
      }
      // The completion may have committed before the response was lost.
      const resume = await (review.kind === "brand_review"
        ? services.loadBrandResume(review.workspaceId)
        : services.loadCreatorResume()).catch(() => null);
      if (token !== checkToken.current) return;
      const matches = review.kind === "brand_review"
        ? resume?.kind === "brand_ready" && resume.workspaceId === review.workspaceId && resume.profileId === profileId
        : resume?.kind === "creator_ready" && resume.profileId === profileId;
      if (!matches) throw error;
    }
    if (token !== checkToken.current) return;
    setStage(review.kind === "brand_review"
      ? { kind: "saved", role, state: "complete", workspaceId: review.workspaceId }
      : { kind: "saved", role, state: "complete" });
  }

  if (stage.kind === "loading") {
    return <main className={statusClass} role="status">Loading your setup…</main>;
  }
  if (stage.kind === "role_conflict") {
    return (
      <main className={statusClass} aria-labelledby="onboarding-role-conflict-title">
        <h1 id="onboarding-role-conflict-title">This account has conflicting workspace access.</h1>
        <p>Contact support to restore the correct access.</p>
        <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noreferrer">Contact Cosign support on Discord</a>
      </main>
    );
  }
  if (stage.kind === "brand_workspace_unavailable") {
    return (
      <main className={statusClass} aria-labelledby="onboarding-brand-unavailable-title">
        <h1 id="onboarding-brand-unavailable-title">Brand workspace unavailable</h1>
        <p>This account can’t open the requested workspace.</p>
        {stage.otherWorkspaces
          ? <Link href="/onboarding?role=brand">Choose another workspace</Link>
          : <Link href="/support">Get support</Link>}
      </main>
    );
  }
  if (stage.kind === "staff") {
    return <main className={statusClass}>
      <h1>Continue to Staff</h1>
      <Link href="/staff">Open Staff console</Link>
    </main>;
  }
  if (stage.kind === "checking") {
    return (
      <main className={statusClass}>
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
      <main className={statusClass}>
        <h1>We couldn’t load your setup.</h1>
        <p>Your saved information is unchanged.</p>
        <button onClick={() => {
          if (stage.kind === "check_error") retryOnboardingCheck(
            stage.target,
            (role) => { void chooseRole(role); },
            (workspaceId, workspaces) => { void chooseWorkspace(workspaceId, workspaces); },
            (draft, brandName, workspaceId) => { void showBrandReview(draft, brandName, workspaceId); },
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
    onChoose={(workspaceId) => {
      const href = brandWorkspaceOnboardingReturnTo(workspaceId);
      if (href) router.push(href);
    }}
    onBack={() => router.push("/")}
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
      <div className={`onboarding-start__frame ${styles.identityFrame}${effectiveAppearance === "dark" ? ` ${styles.identityFrameDark}` : ""}`}>
        <button className={`onboarding-start__back ${styles.back}`} onClick={() => setStage({ kind: "role" })}>← Back</button>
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
      onReload={services.loadCreatorDraft}
      canConnectYouTube={canConnectYouTube}
      onConnectYouTube={() => router.push("/app/creator/office/performance")}
      onSaved={(draft) => setStage({ kind: "creator_experience", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={() => setStage({ kind: "role" })}
    />;
  }

  if (stage.kind === "creator_experience") {
    return <CreatorExperienceStep
      appearance={effectiveAppearance}
      draft={stage.draft}
      onSave={services.saveCreatorDraft}
      onReload={services.loadCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_niches", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={(draft) => setStage({ kind: "creator_accounts", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
    />;
  }

  if (stage.kind === "creator_niches") {
    return <CreatorNichesStep appearance={effectiveAppearance} draft={stage.draft}
      onSave={services.saveCreatorDraft}
      onReload={services.loadCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_work", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={(draft) => setStage({ kind: "creator_experience", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
    />;
  }

  if (stage.kind === "creator_work") {
    return <CreatorWorkStep appearance={effectiveAppearance} draft={stage.draft}
      onSave={services.saveCreatorDraft}
      onReload={services.loadCreatorDraft}
      onSaved={(draft) => setStage({ kind: "creator_review", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
      onBack={(draft) => setStage({ kind: "creator_niches", draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections })}
    />;
  }

  if (stage.kind === "creator_review") {
    const previous = { draft: stage.draft, displayName: stage.displayName, handle: stage.handle, connections: stage.connections };
    return <CreatorReviewStep appearance={effectiveAppearance} {...previous}
      canConnectYouTube={canConnectYouTube}
      onConnectYouTube={() => router.push("/app/creator/office/performance")}
      onEditAccounts={() => setStage({ kind: "creator_accounts", ...previous })}
      onEditExperience={() => setStage({ kind: "creator_experience", ...previous })}
      onEditNiches={() => setStage({ kind: "creator_niches", ...previous })}
      onEditWork={() => setStage({ kind: "creator_work", ...previous })}
      onSaveProgress={() => setStage({ kind: "saved", role: "creator", state: "in_progress" })}
      onComplete={() => finishSetup(stage)}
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
          onReload={services.loadBrandDraft}
          onSaved={(draft) => setStage({ kind: "brand_intent", draft, brandName: stage.brandName, workspaceId: stage.workspaceId })}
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
        onReload={services.loadBrandDraft}
        onSaved={(draft) => { void showBrandReview(draft, stage.brandName, stage.workspaceId); }}
        onBack={(draft) => setStage({ kind: "brand_business", draft, brandName: stage.brandName, workspaceId: stage.workspaceId })}
      />
    );
  }

  if (stage.kind === "brand_review") {
    return <BrandReviewStep
      appearance={effectiveAppearance}
      brandName={stage.brandName}
      draft={stage.draft}
      workEmailVerified={stage.workEmailVerified}
      onRequestWorkEmailVerification={() => services.requestBrandWorkEmailVerification(stage.draft.profile_id)}
      onRefreshWorkEmailVerification={async () => {
        const workEmailVerified = await services.loadBrandWorkEmailVerification(stage.draft.profile_id);
        if (workEmailVerified) {
          setStage((current) => current.kind === "brand_review"
            && current.draft.profile_id === stage.draft.profile_id
            ? { ...current, workEmailVerified: true }
            : current);
        }
        return workEmailVerified;
      }}
      onEditBusiness={() => setStage({ kind: "brand_business", draft: stage.draft, brandName: stage.brandName, workspaceId: stage.workspaceId })}
      onEditIntent={() => setStage({ kind: "brand_intent", draft: stage.draft, brandName: stage.brandName, workspaceId: stage.workspaceId })}
      onSaveProgress={() => setStage({ kind: "saved", role: "brand", state: "in_progress", workspaceId: stage.workspaceId })}
      onComplete={() => finishSetup(stage)}
    />;
  }

  const deskReadyForRole = stage.role === "creator" ? deskReady.creator : deskReady.brand;
  const deskHref = deskEntryDestination(stage.role, deskReady);
  const roleDeskHref = deskHref && stage.role === "brand" && stage.workspaceId
    ? `${deskHref}?workspace=${encodeURIComponent(stage.workspaceId)}`
    : deskHref;
  const message = stage.state === "complete"
    ? roleDeskHref
      ? "Your profile is ready."
      : "Your profile is saved. Your Desk isn’t available yet."
    : deskReadyForRole
      ? "Your setup progress is saved. Your Desk is read-only until setup is complete."
      : "Your setup progress is saved. Continue setup when you’re ready.";
  return (
    <main className={statusClass}>
      <h1>{stage.role === "creator" ? "Creator setup" : "Brand setup"}</h1>
      <p role="status">{message}</p>
      {stage.role === "creator" && stage.state === "complete" && campaignReturn &&
        <Link className="onboarding-start__secondary" href={campaignReturn} onClick={() => {
          try { window.sessionStorage.removeItem(`cosign:onboarding-campaign:${userId.toLowerCase()}`); }
          catch { /* The link still works when browser storage is unavailable. */ }
        }}>Return to campaign</Link>}
      {roleDeskHref
        ? <Link className="onboarding-start__primary" href={roleDeskHref}>{stage.state === "complete" ? "Open" : "Open read-only"} {stage.role === "creator" ? "Creator" : "Brand"} Desk</Link>
        : stage.state !== "complete" &&
          <button className="onboarding-start__secondary" onClick={() => { void chooseRole(stage.role); }}>Return to review</button>}
    </main>
  );
}
