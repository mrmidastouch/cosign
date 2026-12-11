"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { closeCampaignListing, loadOwnCampaignIntake } from "@/lib/supabase/campaigns";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import styles from "./brand-campaign-overview.module.css";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
type Notice = "pending-applications" | "closed" | "changed" | "unavailable";

export function BrandCampaignCloseListing({
  campaignId, workspaceId, publishedVersion, expectedState, userId, applicantsHref,
}: {
  campaignId: string;
  workspaceId: string;
  publishedVersion: number;
  expectedState: "published" | "paused";
  userId: string;
  applicantsHref?: string;
}) {
  const router = useRouter();
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:close-listing:${userId}:${workspaceId}:${campaignId}:${publishedVersion}:${expectedState}`;
  const inFlight = useRef(false);
  const [requestId, setRequestId] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [operation, setOperation] = useState<"checking" | "closing" | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const busy = operation !== null;

  useEffect(() => {
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (saved && uuid.test(saved)) setRequestId(saved);
    } catch { /* Retry remains available in the mounted page. */ }
  }, [storageKey]);

  function remember(id: string | null) {
    setRequestId(id);
    try {
      if (id) window.sessionStorage.setItem(storageKey, id);
      else window.sessionStorage.removeItem(storageKey);
    } catch { /* Retry remains available in the mounted page. */ }
  }

  function finish(next: Notice) {
    remember(null);
    setConfirming(false);
    setNotice(next);
    if (next === "closed" || next === "changed") router.refresh();
  }

  async function close() {
    if (inFlight.current || (!requestId && !confirming)) return;
    inFlight.current = true;
    setOperation(requestId ? "checking" : "closing");
    setNotice(null);
    try {
      if (requestId) {
        const current = await runWithOwnerAccess(client, userId, (ownerClient) =>
          loadOwnCampaignIntake(ownerClient, campaignId, workspaceId));
        if (current?.state === "filled_or_closed" && current.intake === "closed" &&
            current.publishedVersion === publishedVersion) {
          finish("closed");
          return;
        }
        if (current?.state !== expectedState || current.publishedVersion !== publishedVersion) {
          finish("changed");
          return;
        }
      }

      const id = requestId ?? crypto.randomUUID();
      setOperation("closing");
      remember(id);
      await runWithOwnerAccess(client, userId, (ownerClient) =>
        closeCampaignListing(ownerClient, { campaignId, publishedVersion, expectedState, requestId: id }));
      finish("closed");
    } catch (cause) {
      if (cause instanceof OwnerSessionMismatchError) {
        setRequestId(null);
        setConfirming(false);
        setNotice("changed");
        router.refresh();
        return;
      }
      const error = cause && typeof cause === "object" ? cause as { code?: string; message?: string } : {};
      if (error.code === "55000" && error.message === "campaign_pending_applications") {
        finish("pending-applications");
      } else if (error.code === "P0001" && error.message === "campaign_close_state_conflict") {
        finish("changed");
      } else if (error.code && ["22023", "23505", "42501", "28000", "PGRST202"].includes(error.code)) {
        finish("unavailable");
      }
    } finally {
      setOperation(null);
      inFlight.current = false;
    }
  }

  return <div className={styles.closure}>
    {!requestId && !confirming && notice !== "closed" && notice !== "changed" &&
      <button type="button" className={styles.closeButton} onClick={() => { setNotice(null); setConfirming(true); }}>
        Close listing
      </button>}
    {confirming && !requestId && <div role="group" aria-label="Confirm listing closure">
      <p>Close this listing? Existing applications and deals stay in your workspace.</p>
      <div className={styles.closureActions}>
        <button type="button" className={styles.closeButton} disabled={busy} onClick={close}>Confirm closure</button>
        <button type="button" disabled={busy} onClick={() => setConfirming(false)}>Cancel</button>
      </div>
    </div>}
    <div role="status">
      {busy && <p>{operation === "checking" ? "Checking listing closure…" : "Closing listing…"}</p>}
      {!busy && requestId && <p>Closure could not be confirmed. A retry checks the current listing first.</p>}
      {notice === "closed" && <p>Listing closed.</p>}
      {notice === "changed" && <p>The listing or your access changed. Refresh to see its current status.</p>}
      {notice === "pending-applications" && <p>Review all pending applications before closing.</p>}
      {notice === "unavailable" && <p>Listing closure is unavailable. Refresh and try again.</p>}
    </div>
    {requestId && <button type="button" className={styles.closeButton} disabled={busy} onClick={close}>Retry closure</button>}
    {notice === "pending-applications" && applicantsHref && <Link href={applicantsHref}>Review applications across versions</Link>}
  </div>;
}
