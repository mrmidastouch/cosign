"use client";

import type { ReactNode } from "react";
import { useEffect, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import { canReadStaffAuditEvents } from "@/lib/supabase/staff-audit-trail";
import {
  observeStaffSession, runWithStaffSession, type StaffSession, type StaffSessionStatus,
} from "@/lib/supabase/staff-session";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import styles from "./staff-workspace.module.css";

export function StaffSessionBoundary({ session, appearance, checkAuditAccess = false, children }: {
  session: StaffSession;
  appearance: "light" | "dark" | "system";
  checkAuditAccess?: boolean;
  children: ReactNode;
}) {
  const [access, setAccess] = useState<StaffSessionStatus>("checking");
  const [auditAccess, setAuditAccess] = useState<StaffSessionStatus | "unavailable">("checking");
  useEffect(() => observeStaffSession(createBrowserSupabaseClient(), session.userId, (next) => {
    setAccess((current) => current === "changed" ? current : next);
  }, session), [session]);

  useEffect(() => {
    if (!checkAuditAccess || access !== "ready") return;
    const client = createBrowserSupabaseClient();
    let active = true;
    let inFlight = false;
    let denied = false;
    async function check() {
      if (!active || inFlight || denied || document.hidden || navigator.onLine === false) return;
      inFlight = true;
      try {
        const allowed = await runWithStaffSession(client, session, canReadStaffAuditEvents);
        if (!active) return;
        denied = allowed === false;
        setAuditAccess(denied ? "changed" : allowed ? "ready" : "unavailable");
      } catch (cause) {
        if (!active) return;
        if (cause instanceof OwnerSessionMismatchError) {
          denied = true;
          setAccess("changed");
        } else {
          setAuditAccess((current) => current === "ready" ? current : "unavailable");
        }
      } finally {
        inFlight = false;
      }
    }
    const refresh = () => { void check(); };
    const stopPolling = startVisibleOnlineRefreshPoll(refresh);
    window.addEventListener("focus", refresh);
    window.addEventListener("pageshow", refresh);
    window.addEventListener("online", refresh);
    document.addEventListener("visibilitychange", refresh);
    refresh();
    return () => {
      active = false;
      stopPolling();
      window.removeEventListener("focus", refresh);
      window.removeEventListener("pageshow", refresh);
      window.removeEventListener("online", refresh);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [access, checkAuditAccess, session]);

  if (access === "ready" && (!checkAuditAccess || auditAccess === "ready")) return children;

  const waitingForAuditAccess = access === "ready" && auditAccess === "checking";

  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console}`}>
    <main className="role-desk__main staff-console__main">
      <section className={styles.analyticsNotice} role="status">
        {access === "checking" ? <p>Checking your Staff sign-in…</p> : waitingForAuditAccess
          ? <p>Checking your audit access…</p> : <>
          <h1>Verify Staff access</h1>
          <p>{access === "changed" ? "Your Staff session changed. Reload this page to check access again."
            : auditAccess === "changed" ? "Your audit access changed. Reload this page to check access again."
              : "Couldn’t verify audit access. Reload this page to try again."}</p>
          <button type="button" className={styles.staffButton} onClick={() => window.location.reload()}>Reload page</button>
        </>}
      </section>
    </main>
  </div>;
}
