"use client";

import { useEffect, useMemo, useState, type ReactNode } from "react";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { brandCampaignEditorMode } from "@/lib/brand-campaign-editor-access";
import { findAssignedBrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { createOwnerAccessClient } from "@/lib/supabase/owner-access";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import styles from "./brand-campaign-editor.module.css";

export function BrandCampaignAccessBoundary({
  userId, workspaceId, campaignId, workspaceOwner, canEdit = false, canReview = false,
  canViewBudget = false, appearance = "system", children,
}: {
  userId: string;
  workspaceId: string;
  campaignId: string;
  workspaceOwner: boolean;
  canEdit?: boolean;
  canReview?: boolean;
  canViewBudget?: boolean;
  appearance?: "light" | "dark" | "system";
  children: ReactNode;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [accessLost, setAccessLost] = useState<"account" | "campaign" | null>(null);

  useEffect(() => {
    const expectedUser = userId.toLowerCase();
    let stopped = false;
    let inFlight = false;
    const deny = (reason: "account" | "campaign") => {
      if (stopped) return;
      stopped = true;
      setAccessLost(reason);
    };

    async function check() {
      if (stopped || inFlight || document.hidden || !navigator.onLine) return;
      inFlight = true;
      try {
        const { data: { session }, error } = await client.auth.getSession();
        if (error) throw error;
        if (session?.user.id.toLowerCase() !== expectedUser || !session.access_token) {
          deny("account");
          return;
        }
        const ownerClient = createOwnerAccessClient(session.access_token);
        const membership = await ownerClient.from("brand_memberships")
          .select("role,revoked_at").eq("workspace_id", workspaceId).eq("user_id", expectedUser).maybeSingle();
        if (stopped) return;
        if (membership.error) throw membership.error;
        if (!membership.data || membership.data.revoked_at !== null
            || (membership.data.role === "owner") !== workspaceOwner) {
          deny("campaign");
          return;
        }
        if (workspaceOwner) return;

        const assignment = await findAssignedBrandCampaignSummary(ownerClient, workspaceId, campaignId);
        if (!assignment
          || (canEdit && !brandCampaignEditorMode(false, assignment.campaign_type, assignment.campaign_state, assignment))
          || (canReview && assignment.review_applications_visible !== true)
          || (canViewBudget && assignment.budget_visible !== true)) deny("campaign");
      } catch (cause) {
        // A failed connection is not evidence that a valid assignment changed.
        // Keep checking while online; an explicit authorization denial clears the view.
        if (cause && typeof cause === "object") {
          if ("status" in cause && cause.status === 401) deny("account");
          else if ("code" in cause && cause.code === "42501") deny("campaign");
        }
      } finally {
        inFlight = false;
      }
    }

    const refresh = () => { void check(); };
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() !== expectedUser) deny("account");
    });
    const stopPolling = startVisibleOnlineRefreshPoll(refresh);
    window.addEventListener("focus", refresh);
    window.addEventListener("pageshow", refresh);
    window.addEventListener("online", refresh);
    document.addEventListener("visibilitychange", refresh);
    refresh();
    return () => {
      stopped = true;
      subscription.unsubscribe();
      stopPolling();
      window.removeEventListener("focus", refresh);
      window.removeEventListener("pageshow", refresh);
      window.removeEventListener("online", refresh);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [client, userId, workspaceId, campaignId, workspaceOwner, canEdit, canReview, canViewBudget]);

  if (!accessLost) return children;
  return <div className={`campaign-editor role-desk role-desk--brand role-desk--${appearance} campaign-editor--${appearance} ${styles.theme}`}>
    <main className="campaign-editor__sheet">
      <WorkspacePageHeading title="Campaign" />
      <div role="alert">
        <p>{accessLost === "account" ? "Your account changed. Reload this page to continue."
          : "Campaign access changed. Reload this page to continue."}</p>
        <button type="button" className={styles.topFeedbackAction}
          onClick={() => window.location.reload()}>Reload page</button>
      </div>
    </main>
  </div>;
}
