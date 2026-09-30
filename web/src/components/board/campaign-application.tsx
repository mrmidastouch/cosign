"use client";

import { useMemo, useState, type FormEvent } from "react";
import { CampaignApplicationSession } from "@/lib/campaign-application-session";
import {
  eligibleApplicationAccounts, hasDuplicateApplicationPlatforms,
  missingRequiredAccountPairs, wouldDuplicateApplicationPlatform,
} from "@/lib/campaign-application-eligibility";
import { applicationsOpen } from "@/lib/campaign-intake";
import {
  getApplicationReceipt, submitCampaignApplication,
  type CreatorSocialConnection,
} from "@/lib/supabase/applications";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import type { PublicCampaignDetail } from "@/lib/supabase/public-campaign-detail";

const platformLabels: Record<CreatorSocialConnection["platform"], string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};

function rejectionMessage(cause: unknown): string {
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    switch (cause.code) {
      case "22023": return "The selection does not match the campaign requirements. Check which platforms require two verified accounts in the brief.";
      case "42501": return "Your Creator profile or selected account is not eligible for this campaign.";
      case "55000": return "Applications are closed for this campaign.";
      case "P0001": return "This campaign changed. Return to Board and open the latest version.";
      case "23505": return "An application already exists for this version. Reload this page to check your receipt.";
      case "28000": return "Your session expired. Sign in again before applying.";
    }
  }
  return "The application could not be confirmed. Please try again.";
}

export function CampaignApplication({ detail, connections, existingReceipt }: {
  detail: PublicCampaignDetail;
  connections: CreatorSocialConnection[];
  existingReceipt: string | null;
}) {
  const [receipt, setReceipt] = useState(existingReceipt);
  const [expanded, setExpanded] = useState(false);
  const [selected, setSelected] = useState<string[]>([]);
  const [pitch, setPitch] = useState("");
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const eligibility = useMemo(() => eligibleApplicationAccounts(detail, connections),
    [detail, connections]);
  const session = useMemo(() => {
    const client = createBrowserSupabaseClient();
    return new CampaignApplicationSession(
      (attempt) => submitCampaignApplication(client, attempt),
      (campaignId, version) => getApplicationReceipt(client, campaignId, version),
    );
  }, [detail.campaign_id, detail.published_version]);
  const open = applicationsOpen(detail.application_intake, detail.applications_close_at);
  const duplicatePlatforms = hasDuplicateApplicationPlatforms(selected, eligibility.accounts,
    eligibility.requiredTwoAccountPlatforms);
  const missingPairs = missingRequiredAccountPairs(selected, eligibility.accounts,
    eligibility.requiredTwoAccountPlatforms);
  const canSubmit = open && eligibility.ruleAvailable &&
    (!eligibility.accountRequired || selected.length > 0) && !duplicatePlatforms
    && missingPairs.length === 0
    && !busy && !uncertain;

  function toggleAccount(id: string) {
    if (!selected.includes(id)
        && wouldDuplicateApplicationPlatform(selected, id, eligibility.accounts,
          eligibility.requiredTwoAccountPlatforms)) {
      setError("This brief allows only the required number of accounts for that platform.");
      return;
    }
    if (!selected.includes(id) && selected.length >= 10) {
      setError("Choose up to ten accounts.");
      return;
    }
    setSelected((current) => current.includes(id)
      ? current.filter((candidate) => candidate !== id)
      : [...current, id]);
    setError(null);
  }

  async function send(retry: boolean) {
    if (busy || (!retry && !canSubmit)) return;
    if (!retry && !applicationsOpen(detail.application_intake, detail.applications_close_at)) {
      setError("Applications have closed. Return to Board for current opportunities.");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const applicationId = retry ? await session.retryPending() : await session.submit({
        campaignId: detail.campaign_id,
        expectedPublishedVersion: detail.published_version,
        selectedConnectionIds: selected,
        pitch: pitch.trim() || null,
      });
      setReceipt(applicationId);
      setUncertain(false);
      setExpanded(false);
    } catch (cause) {
      const pending = session.hasPendingResult;
      setUncertain(pending);
      setError(pending
        ? "The submission result is uncertain. Retry the original application to confirm it."
        : rejectionMessage(cause));
    } finally { setBusy(false); }
  }

  function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void send(false);
  }

  if (receipt) return <footer className="campaign-detail__footer" role="status">
    <strong>Application received</strong>
    <p>Your application for this campaign version is saved. The Brand will review it.</p>
  </footer>;

  return <footer className="campaign-detail__footer">
    {!expanded && <button type="button" disabled={!open}
      onClick={() => setExpanded(true)}>Apply to partnership</button>}
    {!open && <p>Applications are closed or paused for this campaign.</p>}
    {expanded && <form className="campaign-application" onSubmit={onSubmit}>
      <h2>Apply to partnership</h2>
      <p>Review the brief, compensation, rights, deadlines, and account requirements above before submitting.</p>
      {!eligibility.ruleAvailable && <p role="alert">The account requirement cannot be verified for this campaign yet.</p>}
      {eligibility.ruleAvailable && <fieldset disabled={busy || uncertain}>
        <legend>{eligibility.accountRequired ? "Select a verified account" : "Select relevant verified accounts (optional)"}</legend>
        {eligibility.accounts.map((connection) => <label key={connection.id} className="campaign-application__account">
          <input type="checkbox" checked={selected.includes(connection.id)}
            disabled={!selected.includes(connection.id)
              && wouldDuplicateApplicationPlatform(selected, connection.id, eligibility.accounts,
                eligibility.requiredTwoAccountPlatforms)}
            onChange={() => toggleAccount(connection.id)} />
          <span>{platformLabels[connection.platform]}{connection.display_handle
            ? ` · ${connection.display_handle}` : ""}</span>
        </label>)}
        {eligibility.accounts.length === 0 && <p>{eligibility.accountRequired
          ? "No eligible verified accounts are connected. Connect the required provider before applying."
          : "No verified accounts are connected. You can apply without one when the campaign does not require an account."}</p>}
      </fieldset>}
      <label className="campaign-application__pitch">
        <span>Short pitch (optional)</span>
        <textarea value={pitch} maxLength={1500} rows={4} disabled={busy || uncertain}
          onChange={(event) => setPitch(event.target.value)} />
      </label>
      {detail.account_requirements && <p>Check the Brand’s account requirements above before applying.</p>}
      <p>Only provider-verified accounts can be selected. A second account is available only for platforms the Brand explicitly requires in this brief.</p>
      {eligibility.requiredTwoAccountPlatforms.map((platform) => <p key={platform}>
        {platformLabels[platform]}: select exactly two verified accounts
        {selected.filter((id) => eligibility.accounts.find((account) => account.id === id)?.platform === platform).length > 0
          ? ` (${selected.filter((id) => eligibility.accounts.find((account) => account.id === id)?.platform === platform).length}/2 selected)`
          : ""}.
      </p>)}
      {missingPairs.length > 0 && <p role="status">Select two verified accounts for each required platform before submitting.</p>}
      {error && <p role="alert">{error}</p>}
      {uncertain ? <button type="button" disabled={busy} onClick={() => void send(true)}>
        {busy ? "Checking application…" : "Confirm original application"}
      </button> : <button type="submit" disabled={!canSubmit}>
        {busy ? "Submitting…" : "Submit application"}
      </button>}
    </form>}
  </footer>;
}
