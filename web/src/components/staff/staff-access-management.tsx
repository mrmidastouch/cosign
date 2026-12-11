"use client";

import Link from "next/link";
import { useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import { runWithStaffSession, type StaffSession } from "@/lib/supabase/staff-session";
import {
  findStaffAccessIdentity,
  listStaffAccess,
  setStaffAccess,
  staffAccessCapabilities,
  StaffAccessManagementError,
  type StaffAccessCapability,
  type StaffAccessIdentity,
  type StaffAccessMember,
} from "@/lib/supabase/staff-access-management";
import styles from "./staff-workspace.module.css";

type State = "ready" | "denied" | "unavailable";

function capabilityLabel(id: StaffAccessCapability) {
  return staffAccessCapabilities.find((capability) => capability.id === id)?.label ?? id;
}

function dateLabel(value: string | null) {
  if (!value) return "—";
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat("en", { dateStyle: "medium", timeZone: "UTC" }).format(date)
    : "—";
}

function AccessPolicy() {
  return <section className={styles.analyticsNotice} aria-labelledby="staff-access-policy">
    <h2 id="staff-access-policy">Access controls</h2>
    <p>Only existing, email-confirmed accounts can be granted staff access. This screen does not invite accounts or send email. Every change is audited and requires recent MFA.</p>
    <p>The first staff access manager must be provisioned by the trusted project owner.</p>
  </section>;
}

export function StaffAccessManagement({
  appearance,
  session,
  initialMembers,
  initialState,
}: {
  appearance: "light" | "dark" | "system";
  session: StaffSession | null;
  initialMembers: StaffAccessMember[];
  initialState: State;
}) {
  const [members, setMembers] = useState(initialMembers);
  const [state, setState] = useState<State>(initialState);
  const [email, setEmail] = useState("");
  const [candidate, setCandidate] = useState<StaffAccessIdentity | null>(null);
  const [selectedCapabilities, setSelectedCapabilities] = useState<StaffAccessCapability[]>(["support_tickets:review"]);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editingCapabilities, setEditingCapabilities] = useState<StaffAccessCapability[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const requestIds = useRef(new Map<string, string>());

  function showFailure(cause: unknown, fallback: string) {
    const message = cause instanceof OwnerSessionMismatchError
      ? "Your Staff session changed. Reload this page to check access again."
      : cause instanceof Error ? cause.message : fallback;
    if (cause instanceof OwnerSessionMismatchError
        || (cause instanceof StaffAccessManagementError && cause.operation === "denied")) {
      setMembers([]);
      setCandidate(null);
      setEditingId(null);
      setState("denied");
    }
    setError(message || fallback);
  }

  async function runLookup() {
    if (busy) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    setCandidate(null);
    try {
      const client = createBrowserSupabaseClient();
      const identity = await runWithStaffSession(client, session, (staffClient) => findStaffAccessIdentity(staffClient, email));
      setCandidate(identity);
      setSelectedCapabilities(["support_tickets:review"]);
      if (!identity) setNotice("No confirmed account matches that email address.");
    } catch (cause) {
      showFailure(cause, "Account lookup is unavailable. Retry after checking staff access and MFA.");
    } finally {
      setBusy(false);
    }
  }

  async function refreshMembers() {
    const client = createBrowserSupabaseClient();
    const rows = await runWithStaffSession(client, session, listStaffAccess);
    setMembers(rows);
    setState("ready");
  }

  async function saveMember(userId: string, active: boolean, capabilities: StaffAccessCapability[]) {
    if (busy) return;
    const sortedCapabilities = [...capabilities].sort();
    const key = JSON.stringify([userId, active, sortedCapabilities]);
    const requestId = requestIds.current.get(key) ?? crypto.randomUUID();
    requestIds.current.set(key, requestId);
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const client = createBrowserSupabaseClient();
      await runWithStaffSession(client, session, (staffClient) =>
        setStaffAccess(staffClient, { userId, active, capabilities: sortedCapabilities, requestId }));
      requestIds.current.delete(key);
      setCandidate(null);
      setEmail("");
      setEditingId(null);
      try {
        await refreshMembers();
        setNotice(active ? "Staff access updated." : "Staff access revoked immediately.");
      } catch (refreshError) {
        if (refreshError instanceof OwnerSessionMismatchError
            || (refreshError instanceof StaffAccessManagementError && refreshError.operation === "denied")) {
          throw refreshError;
        }
        setMembers([]);
        setState("unavailable");
        setError(active
          ? "The access change was saved, but the roster could not refresh. Retry to confirm the current list."
          : "Access was revoked, but the roster could not refresh. Retry to confirm the current list.");
      }
    } catch (cause) {
      showFailure(cause, "Staff access could not be updated. Retry the same change or refresh.");
    } finally {
      setBusy(false);
    }
  }

  function toggleCapability(
    current: StaffAccessCapability[],
    update: (next: StaffAccessCapability[]) => void,
    capability: StaffAccessCapability,
    checked: boolean,
  ) {
    const next = checked
      ? [...new Set([...current, capability])]
      : current.filter((item) => item !== capability);
    update(next);
  }

  function capabilityChoices(
    selected: StaffAccessCapability[],
    update: (next: StaffAccessCapability[]) => void,
    prefix: string,
  ) {
    return <fieldset className={styles.staffCapabilities} disabled={busy}>
      <legend>Permissions</legend>
      {staffAccessCapabilities.map((capability) => {
        const id = `${prefix}-${capability.id.replaceAll(":", "-")}`;
        return <label key={capability.id} htmlFor={id}>
          <input id={id} type="checkbox" checked={selected.includes(capability.id)}
            onChange={(event) => toggleCapability(selected, update, capability.id, event.currentTarget.checked)}/>
          <span>{capability.label}</span>
        </label>;
      })}
    </fieldset>;
  }

  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console}`}>
    <header className="role-desk__header staff-workspace__header">
      <Link href="/staff" aria-label="Back to Staff console">
        <img src="/cosign-wordmark-aligned.png" alt="Cosign"/>
      </Link>
      <nav className="staff-workspace__switch" aria-label="Staff navigation">
        <Link href="/staff">Staff tools</Link>
      </nav>
      <span className="role-desk__role">Staff</span>
    </header>

    <main className="role-desk__main staff-console__main">
      <Link href="/staff" className={styles.backLink}>‹&nbsp; Staff tools</Link>
      <h1>Staff access</h1>
      <p className="staff-console__intro">Manage permission-scoped Staff accounts. Access changes take effect immediately and are recorded in the audit trail.</p>
      <AccessPolicy/>

      {error && <p className={styles.staffAlert} role="alert">{error}</p>}
      {notice && <p className={styles.staffNotice} role="status">{notice}</p>}

      {state !== "ready" ? <section className={styles.analyticsNotice} role="status">
        <h2>{state === "denied" ? "Staff access needs authorization" : "Staff access unavailable"}</h2>
        <p>{state === "denied"
          ? "This view requires an active Staff identity, the staff access manager permission, and recent MFA. If you are setting up the first manager, the trusted project owner must provision that account."
          : "The staff access list could not be loaded. Check the Staging connection and retry; no change was made."}</p>
        <button className={styles.staffButton} type="button" disabled={busy} onClick={async () => {
          if (!session) {
            window.location.reload();
            return;
          }
          setBusy(true); setError(null);
          try { await refreshMembers(); }
          catch (cause) {
            if (!(cause instanceof OwnerSessionMismatchError)
                && !(cause instanceof StaffAccessManagementError && cause.operation === "denied")) {
              setState("unavailable");
            }
            showFailure(cause, "Staff access could not be refreshed. Confirm recent MFA and retry.");
          }
          finally { setBusy(false); }
        }}>{busy ? "Checking…" : "Retry"}</button>
      </section> : <>
        <section className={styles.staffPanel} aria-labelledby="staff-access-add">
          <h2 id="staff-access-add">Add an existing account</h2>
          <p>Use the email address of an account that has already confirmed its email.</p>
          <form className={styles.staffAddForm} onSubmit={(event) => { event.preventDefault(); void runLookup(); }}>
            <label htmlFor="staff-access-email">Confirmed account email</label>
            <input id="staff-access-email" type="email" autoComplete="off" maxLength={320}
              value={email} onChange={(event) => setEmail(event.currentTarget.value)} required disabled={busy}/>
            <button className={styles.staffButton} type="submit" disabled={busy}>{busy ? "Checking…" : "Find account"}</button>
          </form>
          {candidate && <div className={styles.staffCandidate}>
            <p><strong>{candidate.email}</strong></p>
            {capabilityChoices(selectedCapabilities, setSelectedCapabilities, "new-staff")}
            <button className={styles.staffButton} type="button" disabled={busy || selectedCapabilities.length === 0}
              onClick={() => void saveMember(candidate.user_id, true, selectedCapabilities)}>
              {busy ? "Saving…" : "Grant staff access"}
            </button>
          </div>}
        </section>

        <section className={styles.staffRoster} aria-labelledby="staff-roster-heading">
          <div className={styles.staffRosterHeading}>
            <h2 id="staff-roster-heading">Staff accounts</h2>
            <span>{members.length} total</span>
          </div>
          {members.length === 0 ? <div className={styles.analyticsNotice}>
            <h3>No separately provisioned staff accounts</h3>
            <p>Only authorized project owners can bootstrap the first staff access manager.</p>
          </div> : members.map((member: StaffAccessMember) => {
            const editing = editingId === member.user_id;
            return <article className={styles.staffMember} key={member.user_id}>
              <div className={styles.staffMemberHeading}>
                <div>
                  <h3>{member.email}</h3>
                  <p>{member.active ? "Active" : "Revoked"} · granted {dateLabel(member.granted_at)}{member.revoked_at ? ` · revoked ${dateLabel(member.revoked_at)}` : ""}</p>
                </div>
                <button className={styles.staffTextButton} type="button" disabled={busy}
                  onClick={() => {
                    if (editing) { setEditingId(null); return; }
                    setEditingId(member.user_id);
                    setEditingCapabilities(member.capabilities);
                    setError(null); setNotice(null);
                  }}>{editing ? "Close" : "Edit"}</button>
              </div>
              <p className={styles.staffMemberCapabilities}>{member.capabilities.length
                ? member.capabilities.map(capabilityLabel).join(" · ") : "No capabilities"}</p>
              {editing && <div className={styles.staffEdit}>
                {capabilityChoices(editingCapabilities, setEditingCapabilities, `staff-${member.user_id}`)}
                <div className={styles.staffActions}>
                  <button className={styles.staffButton} type="button" disabled={busy || editingCapabilities.length === 0}
                    onClick={() => void saveMember(member.user_id, true, editingCapabilities)}>
                    {busy ? "Saving…" : member.active ? "Save permissions" : "Reactivate"}
                  </button>
                  {member.active && <button className={styles.staffRevokeButton} type="button" disabled={busy}
                    onClick={() => {
                      if (window.confirm(`Revoke staff access for ${member.email}? This takes effect immediately and removes active support assignments.`)) {
                        void saveMember(member.user_id, false, []);
                      }
                    }}>{busy ? "Updating…" : "Revoke access"}</button>}
                </div>
              </div>}
            </article>;
          })}
        </section>
      </>}
    </main>
  </div>;
}
