"use client";

import { useEffect, useMemo, useState } from "react";
import { CampaignIntakeSession, type OwnIntakeStatus } from "@/lib/campaign-intake-session";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { loadOwnCampaignIntake, setCampaignApplicationIntake } from "@/lib/supabase/campaigns";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";

function failureMessage(cause: unknown): string {
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    switch (cause.code) {
      case "42501": return "Owner access to this Brand campaign is no longer available.";
      case "55000": return "This campaign is no longer accepting intake changes.";
      case "P0001": return "The campaign changed elsewhere. Its current intake is shown below.";
      case "23505": return "This request conflicts with another intake change.";
      case "28000": return "Your session expired. Sign in again before changing applications.";
    }
  }
  return "The intake change could not be confirmed. Please try again.";
}

export function BrandCampaignIntakeControl({ campaignId, userId, publicationRevision }: {
  campaignId: string; userId: string; publicationRevision: number;
}) {
  const [status, setStatus] = useState<OwnIntakeStatus>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [reload, setReload] = useState(0);
  const [loadedRevision, setLoadedRevision] = useState(publicationRevision);
  const session = useMemo(() => {
    const client = createBrowserSupabaseClient();
    return new CampaignIntakeSession(
      (attempt) => runWithOwnerAccess(client, userId, (owner) =>
        setCampaignApplicationIntake(owner, { campaignId, ...attempt })),
      () => runWithOwnerAccess(client, userId, (owner) => loadOwnCampaignIntake(owner, campaignId)),
    );
  }, [campaignId, userId]);

  useEffect(() => {
    let active = true;
    session.load().then((current) => {
      if (!active) return;
      setStatus(current);
      setLoading(false);
      setLoadedRevision(publicationRevision);
      if (!current) setError("This campaign is unavailable.");
      else if (!session.hasPendingResult) setError(null);
    }, () => {
      if (!active) return;
      setLoading(false);
      setLoadedRevision(publicationRevision);
      setError("Current application intake could not load.");
    });
    return () => { active = false; };
  }, [session, reload, publicationRevision]);
  const checking = loading || loadedRevision !== publicationRevision;

  async function change(retry: boolean) {
    if (busy || checking || (!retry && (uncertain || error || status?.state !== "published" ||
      !status.publishedVersion || !["open", "paused"].includes(status.intake)))) return;
    setBusy(true);
    setError(null);
    setMessage(null);
    try {
      const result = retry ? await session.retryPending() : await session.transition(
        status!.publishedVersion!, status!.intake as "open" | "paused",
      );
      setStatus((current) => current ? { ...current, intake: result } : current);
      setUncertain(false);
      setMessage(result === "paused"
        ? "New applications are paused. Active campaign work continues."
        : "New applications are open again.");
    } catch (cause) {
      const pending = session.hasPendingResult;
      setUncertain(pending);
      setError(pending
        ? "The result is uncertain. Check the original intake change before making another."
        : failureMessage(cause));
      if (!pending) {
        try { setStatus(await session.load()); } catch { /* keep the error visible */ }
      }
    } finally { setBusy(false); }
  }

  return <section className="campaign-editor__intake">
    <h2>Applications</h2>
    {checking ? <p>Checking current intake…</p> : status?.state === "published" ? <>
      <p>New applications: <strong>{status.intake === "open" ? "Open"
        : status.intake === "paused" ? "Paused" : "Closed"}</strong></p>
      <p>Changing intake does not pause deals or active work.</p>
      {status.intake !== "closed" && (uncertain
        ? <button type="button" disabled={busy} onClick={() => void change(true)}>
          {busy ? "Checking…" : "Check original change"}
        </button>
        : <button type="button" disabled={busy || !!error || !status.publishedVersion}
          onClick={() => void change(false)}>
          {busy ? "Saving…" : status.intake === "open"
            ? "Pause new applications" : "Resume new applications"}
        </button>)}
    </> : !error && <p>Intake controls are available for published campaigns.</p>}
    {error && <p role="alert">{error}</p>}
    {message && <p role="status">{message}</p>}
    {!checking && !uncertain && error && <button type="button" disabled={busy}
      onClick={() => { setLoading(true); setError(null); setMessage(null);
        setReload((value) => value + 1); }}>
      Reload intake
    </button>}
  </section>;
}
