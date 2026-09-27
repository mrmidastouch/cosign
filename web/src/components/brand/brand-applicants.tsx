"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { ApplicationPassSession } from "@/lib/application-pass-session";
import { ApplicationAcceptSession } from "@/lib/application-accept-session";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import {
  acceptBrandApplication, listBrandApplicantPage, loadBrandApplicationState, passBrandApplication,
  signApplicantAvatar,
  type ApplicantCursor, type ApplicantFilter, type ApplicantPage, type BrandApplicant,
} from "@/lib/supabase/brand-applicants";

const filters: { value: ApplicantFilter; label: string }[] = [
  { value: "all", label: "All" },
  { value: "to_review", label: "To review" },
  { value: "accepted", label: "Accepted" },
  { value: "passed", label: "Passed" },
];
const kinds = { tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads" };
const states: Record<BrandApplicant["application_state"], string> = {
  submitted: "Submitted", under_review: "Under review", accepted: "Accepted",
  passed: "Passed", withdrawn_by_creator: "Withdrawn", campaign_closed: "Campaign closed",
};

function safeWorkUrl(value: string): string | null {
  try {
    const url = new URL(value);
    return url.protocol === "https:" || url.protocol === "http:" ? url.href : null;
  } catch { return null; }
}

function AccountEvidence({ applicant }: { applicant: BrandApplicant }) {
  return <section className="brand-applicants__section">
    <h3>Selected accounts</h3>
    {applicant.selected_accounts.length === 0
      ? <p>No account selected for this application.</p>
      : <ul className="brand-applicants__accounts">
        {applicant.selected_accounts.map((account) => <li key={`${account.platform}-${account.position}`}>
          <strong>{account.platform.replaceAll("_", " ")}</strong>
          <span>{account.display_handle || "Handle unavailable"}</span>
          <small>{account.ownership_verified_at ? "Ownership verified" : "Ownership not verified"}
            {` · ${account.state.replaceAll("_", " ")}`}</small>
        </li>)}
      </ul>}
  </section>;
}

export function BrandApplicants({ campaignId, workspaceId, campaignVersion,
  campaignTitle, campaignKind, brandName, appearance, ready, initialSelected }: {
    campaignId: string;
    workspaceId: string;
    campaignVersion: number;
    campaignTitle: string;
    campaignKind: keyof typeof kinds;
    brandName: string;
    appearance: "light" | "dark" | "system";
    ready: Record<string, boolean>;
    initialSelected?: BrandApplicant;
  }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [query, setQuery] = useState("");
  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<ApplicantFilter>("all");
  const [applicants, setApplicants] = useState<BrandApplicant[]>([]);
  const [cursor, setCursor] = useState<ApplicantCursor | null>(null);
  const [status, setStatus] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [retry, setRetry] = useState(0);
  const [selected, setSelected] = useState<BrandApplicant | null>(null);
  const [avatar, setAvatar] = useState<string | null>(null);
  const [passConfirm, setPassConfirm] = useState(false);
  const [passBusy, setPassBusy] = useState(false);
  const [passUncertain, setPassUncertain] = useState(false);
  const [passError, setPassError] = useState<string | null>(null);
  const [acceptConfirm, setAcceptConfirm] = useState(false);
  const [acceptBusy, setAcceptBusy] = useState(false);
  const [acceptUncertain, setAcceptUncertain] = useState(false);
  const [acceptError, setAcceptError] = useState<string | null>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const openedDeepLink = useRef<string | null>(null);
  const generation = useRef(0);
  const passSessions = useRef(new Map<string, ApplicationPassSession>());
  const acceptSessions = useRef(new Map<string, ApplicationAcceptSession>());

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    setStatus("loading");
    setApplicants([]);
    setCursor(null);
    listBrandApplicantPage(client, campaignId, {
      version: campaignVersion, filter, search,
    }).then((page) => {
      if (!active || generation.current !== current) return;
      setApplicants(page.applicants);
      setCursor(page.nextCursor);
      setStatus("ready");
    }, () => {
      if (active && generation.current === current) setStatus("error");
    });
    return () => { active = false; };
  }, [client, campaignId, campaignVersion, filter, search, retry]);

  useEffect(() => {
    if (!selected) return;
    setAvatar(null);
    if (dialog.current && !dialog.current.open) dialog.current.showModal();
    let active = true;
    void signApplicantAvatar(client, selected).then((url) => {
      if (active) setAvatar(url);
    });
    return () => { active = false; };
  }, [client, selected]);

  useEffect(() => {
    if (!initialSelected || openedDeepLink.current === initialSelected.application_id) return;
    openedDeepLink.current = initialSelected.application_id;
    openApplicant(initialSelected);
  }, [initialSelected]);

  async function loadMore() {
    if (!cursor || status === "more") return;
    const current = generation.current;
    setStatus("more");
    try {
      const page: ApplicantPage = await listBrandApplicantPage(client, campaignId, {
        version: campaignVersion, filter, search, before: cursor,
      });
      if (current !== generation.current) return;
      setApplicants((previous) => {
        const seen = new Set(previous.map((item) => item.application_id));
        return [...previous, ...page.applicants.filter((item) => !seen.has(item.application_id))];
      });
      setCursor(page.nextCursor);
      setStatus("ready");
    } catch {
      if (current === generation.current) setStatus("more_error");
    }
  }

  function openApplicant(applicant: BrandApplicant) {
    setSelected(applicant);
    setPassConfirm(false);
    setPassError(null);
    setPassUncertain(passSessions.current.get(applicant.application_id)?.hasPendingResult ?? false);
    setAcceptConfirm(false);
    setAcceptError(null);
    setAcceptUncertain(acceptSessions.current.get(applicant.application_id)?.hasPendingResult ?? false);
  }

  function passSessionFor(applicationId: string): ApplicationPassSession {
    let session = passSessions.current.get(applicationId);
    if (!session) {
      session = new ApplicationPassSession(
        (attempt) => passBrandApplication(client, attempt),
        () => loadBrandApplicationState(client, applicationId, campaignId, campaignVersion),
      );
      passSessions.current.set(applicationId, session);
    }
    return session;
  }

  function acceptSessionFor(applicationId: string): ApplicationAcceptSession {
    let session = acceptSessions.current.get(applicationId);
    if (!session) {
      session = new ApplicationAcceptSession(
        (attempt) => acceptBrandApplication(client, attempt),
        () => loadBrandApplicationState(client, applicationId, campaignId, campaignVersion),
      );
      acceptSessions.current.set(applicationId, session);
    }
    return session;
  }

  async function sendPass(retryPending: boolean) {
    const applicant = selected;
    if (!applicant || passBusy || acceptBusy || acceptUncertain) return;
    const session = passSessionFor(applicant.application_id);
    if (!retryPending && !["submitted", "under_review"].includes(applicant.application_state)) return;
    setPassBusy(true);
    setPassError(null);
    try {
      if (retryPending) await session.retryPending();
      else await session.pass(applicant.application_id,
        applicant.application_state as "submitted" | "under_review");
      setApplicants((rows) => rows.map((row) => row.application_id === applicant.application_id
        ? { ...row, application_state: "passed" } : row));
      setSelected((current) => current?.application_id === applicant.application_id
        ? { ...current, application_state: "passed" } : current);
      setPassConfirm(false);
      setPassUncertain(false);
      setRetry((value) => value + 1);
    } catch (cause) {
      const uncertain = session.hasPendingResult;
      setPassUncertain(uncertain);
      setPassError(uncertain
        ? "The decision may have saved. Retry the original decision to confirm it."
        : typeof cause === "object" && cause !== null && "code" in cause
          && cause.code === "P0001"
          ? "This application changed while you were reviewing it. Reload to see its current state."
          : "The decision could not be saved. Reload and try again.");
    } finally { setPassBusy(false); }
  }

  async function sendAccept(retryPending: boolean) {
    const applicant = selected;
    if (!applicant || acceptBusy || passBusy || passUncertain) return;
    const session = acceptSessionFor(applicant.application_id);
    if (!retryPending && !["submitted", "under_review"].includes(applicant.application_state)) return;
    setAcceptBusy(true);
    setAcceptError(null);
    try {
      if (retryPending) await session.retryPending();
      else await session.accept(applicant.application_id,
        applicant.application_state as "submitted" | "under_review");
      setApplicants((rows) => rows.map((row) => row.application_id === applicant.application_id
        ? { ...row, application_state: "accepted" } : row));
      setSelected((current) => current?.application_id === applicant.application_id
        ? { ...current, application_state: "accepted" } : current);
      setAcceptConfirm(false);
      setAcceptUncertain(false);
      setRetry((value) => value + 1);
    } catch (cause) {
      const uncertain = session.hasPendingResult;
      setAcceptUncertain(uncertain);
      setAcceptError(uncertain
        ? "The decision may have saved. Retry the original decision to confirm its deal."
        : typeof cause === "object" && cause !== null && "code" in cause
          && cause.code === "55000"
          ? "This campaign is closed or has reached its accepted Creator limit. Reload to check it."
          : typeof cause === "object" && cause !== null && "code" in cause
            && cause.code === "P0001"
            ? "This application changed while you were reviewing it. Reload to see its current state."
            : "The decision could not be saved. Reload and try again.");
    } finally { setAcceptBusy(false); }
  }

  const returnUrl = `/brand/campaigns?workspace=${encodeURIComponent(workspaceId)}`;
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-applicants brand-applicants--${appearance}`}>
    <a className="skip-link" href="#main-content">Skip to main content</a>
    <header className="brand-applicants__header">
      <a href={returnUrl} aria-label="Back to Brand campaigns">‹</a>
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-applicants__main" id="main-content" tabIndex={-1}>
      <p className="brand-applicants__eyebrow">{kinds[campaignKind]} · {campaignTitle}</p>
      <h1>Applicants</h1>
      <p className="brand-applicants__intro">Review the people who applied to this campaign.</p>
      <form className="brand-applicants__search" onSubmit={(event) => {
        event.preventDefault();
        setSearch(query.trim());
      }}>
        <label htmlFor="applicant-search">Search applicants</label>
        <div><input id="applicant-search" type="search" maxLength={80}
          value={query} onChange={(event) => setQuery(event.target.value)}
          placeholder="Name or Cosign handle" />
          <button type="submit">Search</button></div>
      </form>
      <div className="brand-applicants__filters" role="group" aria-label="Application status">
        {filters.map((option) => <button key={option.value} type="button"
          aria-pressed={filter === option.value} onClick={() => setFilter(option.value)}>
          {option.label}
        </button>)}
      </div>
      {status === "loading" && <p className="brand-applicants__message">Loading applicants…</p>}
      {status === "error" && <div className="brand-applicants__message" role="alert">
        <p>Applicants could not load.</p>
        <button type="button" onClick={() => setRetry((value) => value + 1)}>Try again</button>
      </div>}
      {status !== "loading" && status !== "error" && applicants.length === 0 &&
        <p className="brand-applicants__message">No applicants match this view.</p>}
      <div className="brand-applicants__list">{applicants.map((applicant) =>
        <article className="brand-applicants__card" key={applicant.application_id}>
          <div className="brand-applicants__card-head">
            <div className="brand-applicants__monogram" aria-hidden="true">
              {(applicant.creator_display_name || "C").charAt(0).toUpperCase()}
            </div>
            <div><h2>{applicant.creator_display_name || "Creator profile unavailable"}</h2>
              {applicant.creator_handle && <p>@{applicant.creator_handle}</p>}</div>
            <span>{states[applicant.application_state]}</span>
          </div>
          {applicant.creator_niches?.length ? <p className="brand-applicants__niches">
            {applicant.creator_niches.join(" · ")}</p> : null}
          {applicant.pitch && <p className="brand-applicants__pitch">“{applicant.pitch}”</p>}
          <div className="brand-applicants__card-foot">
            <small>Applied {new Date(applicant.submitted_at).toLocaleDateString()}</small>
            <button type="button" onClick={() => openApplicant(applicant)}>View application</button>
          </div>
        </article>)}</div>
      {cursor && status !== "loading" && status !== "error" && <button
        className="brand-applicants__more" type="button" disabled={status === "more"}
        onClick={() => void loadMore()}>
        {status === "more" ? "Loading more…" : status === "more_error"
          ? "Retry loading more" : "Load more"}
      </button>}
    </main>
    <dialog ref={dialog} className="brand-applicants__sheet"
      aria-labelledby="brand-applicant-sheet-title" onClose={() => setSelected(null)}>
      {selected && <>
        <button type="button" className="brand-applicants__close"
          aria-label="Close application" onClick={() => dialog.current?.close()}>×</button>
        <div className="brand-applicants__identity">
          {avatar ? <img src={avatar} alt="" />
            : <div className="brand-applicants__monogram" aria-hidden="true">
              {(selected.creator_display_name || "C").charAt(0).toUpperCase()}</div>}
          <div><h2 id="brand-applicant-sheet-title">
            {selected.creator_display_name || "Creator profile unavailable"}</h2>
            {selected.creator_handle && <p>@{selected.creator_handle}</p>}
            {selected.creator_niches?.length ? <small>{selected.creator_niches.join(" · ")}</small> : null}
          </div>
        </div>
        <p className="brand-applicants__state">{states[selected.application_state]} · Applied to version {selected.campaign_version}</p>
        {selected.pitch && <section className="brand-applicants__section">
          <h3>Application note</h3><p>{selected.pitch}</p></section>}
        {selected.creator_bio && <section className="brand-applicants__section">
          <h3>Creator intro</h3><p>{selected.creator_bio}</p></section>}
        {selected.creator_signature?.length ? <section className="brand-applicants__section">
          <h3>Creative signature</h3>
          <div className="brand-applicants__chips">{selected.creator_signature.map((item) =>
            <span key={item}>{item}</span>)}</div></section> : null}
        {selected.creator_experience && <section className="brand-applicants__section">
          <h3>Experience</h3><p>{selected.creator_experience}</p></section>}
        {selected.creator_work_example_urls?.length ? <section className="brand-applicants__section">
          <h3>Work examples</h3><ul className="brand-applicants__work">
            {selected.creator_work_example_urls.map((value, index) => {
              const url = safeWorkUrl(value);
              return url && <li key={`${url}-${index}`}><a href={url} target="_blank" rel="noopener noreferrer">
                View work example {index + 1}</a></li>;
            })}</ul></section> : null}
        <AccountEvidence applicant={selected} />
        <p className="brand-applicants__unavailable">Performance data and selected reels are unavailable for this application.</p>
        <div className="brand-applicants__decision">
          {selected.application_state === "accepted" && <p className="brand-applicants__draft-note">
            Accepted. A shared deal exists, and its commercial terms are an unsent draft.
          </p>}
          {acceptError && <p role="alert">{acceptError}</p>}
          {acceptUncertain ? <button type="button" disabled={acceptBusy}
            onClick={() => void sendAccept(true)}>
            {acceptBusy ? "Checking…" : "Retry original Accept decision"}
          </button> : !passUncertain && ["submitted", "under_review"].includes(selected.application_state) && (
            acceptConfirm ? <div className="brand-applicants__confirm">
              <p>Accept this Creator? This creates a deal and an unsent draft of the commercial terms. It does not send a contract.</p>
              <button type="button" disabled={acceptBusy} onClick={() => setAcceptConfirm(false)}>
                Keep reviewing</button>
              <button type="button" disabled={acceptBusy} onClick={() => void sendAccept(false)}>
                {acceptBusy ? "Saving…" : "Confirm Accept"}</button>
            </div> : <button type="button" disabled={acceptBusy || passBusy}
              onClick={() => { setPassConfirm(false); setAcceptConfirm(true); }}>
              Accept application</button>
          )}
          {passError && <p role="alert">{passError}</p>}
          {passUncertain ? <button type="button" disabled={passBusy}
            onClick={() => void sendPass(true)}>
            {passBusy ? "Checking…" : "Retry original Pass decision"}
          </button> : !acceptUncertain && ["submitted", "under_review"].includes(selected.application_state) && (
            passConfirm ? <div className="brand-applicants__confirm">
              <p>Pass on this application? It will leave your review queue.</p>
              <button type="button" disabled={passBusy} onClick={() => setPassConfirm(false)}>
                Keep reviewing</button>
              <button type="button" disabled={passBusy} onClick={() => void sendPass(false)}>
                {passBusy ? "Saving…" : "Confirm Pass"}</button>
            </div> : <button type="button" disabled={passBusy || acceptBusy}
              onClick={() => { setAcceptConfirm(false); setPassConfirm(true); }}>
              Pass on application</button>
          )}
        </div>
      </>}
    </dialog>
    <DeskNavigation role="brand" current="Campaigns" ready={ready} workspaceId={workspaceId}/>
  </div>;
}
