"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import {
  checkPartnerManagementAccess, commitPartnerChange, findPartnerIdentity, listAssignablePartnerBrands,
  listPartnerAccounts, listPartnerAssignments, partnerAccessDenied, partnerChangeError, readPartnerChange,
  type PartnerAccount, type PartnerAssignment, type PartnerBrandOption, type PartnerChange, type PartnerIdentity, type PartnerRelationship,
} from "@/lib/supabase/partner-workspace";
import { runWithStaffSession, type StaffSession } from "@/lib/supabase/staff-session";
import styles from "./partner.module.css";

type Confirmation = { change: PartnerChange; title: string; detail?: string };
const labelRelationship = (kind: PartnerRelationship) => kind === "assigned" ? "Assigned" : "Referred";

export function StaffPartnerAccess({ session, appearance, initialAccounts }: {
  session: StaffSession; appearance: "light" | "dark" | "system"; initialAccounts: PartnerAccount[] | null;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:partner-change:${session.userId}:${session.sessionId}`;
  const [accounts, setAccounts] = useState(initialAccounts);
  const [email, setEmail] = useState("");
  const [candidate, setCandidate] = useState<PartnerIdentity | null>(null);
  const [selected, setSelected] = useState<string | null>(null);
  const [assignments, setAssignments] = useState<PartnerAssignment[]>([]);
  const [brands, setBrands] = useState<PartnerBrandOption[]>([]);
  const [brandId, setBrandId] = useState("");
  const [relationship, setRelationship] = useState<PartnerRelationship>("assigned");
  const [confirmation, setConfirmation] = useState<Confirmation | null>(null);
  const [pending, setPending] = useState<PartnerChange | null>(null);
  const [busy, setBusy] = useState(false);
  const [denied, setDenied] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const alive = useRef(false);
  const accessLost = useRef(false);
  const inFlight = useRef(false);

  useEffect(() => {
    alive.current = true;
    try { setPending(readPartnerChange(window.sessionStorage.getItem(storageKey))); }
    catch { /* Recovery can still use this page's saved attempt. */ }
    let probing = false;
    function probe() {
      if (!alive.current || accessLost.current || probing || document.hidden) return;
      probing = true;
      void withBoardReadTimeout(runWithStaffSession(client, session, checkPartnerManagementAccess)).catch((cause) => {
        if (alive.current && (partnerAccessDenied(cause) || cause instanceof OwnerSessionMismatchError)) {
          accessLost.current = true;
          setAccounts(null); setAssignments([]); setBrands([]); setCandidate(null); setConfirmation(null); setDenied(true);
        }
      }).finally(() => { probing = false; });
    }
    probe();
    window.addEventListener("focus", probe);
    document.addEventListener("visibilitychange", probe);
    const timer = window.setInterval(probe, 5000);
    return () => {
      alive.current = false;
      window.removeEventListener("focus", probe);
      document.removeEventListener("visibilitychange", probe);
      window.clearInterval(timer);
    };
  }, [client, session, storageKey]);

  function remember(change: PartnerChange | null) {
    setPending(change);
    try {
      if (change) window.sessionStorage.setItem(storageKey, JSON.stringify(change));
      else window.sessionStorage.removeItem(storageKey);
    } catch { /* Keep a local copy until this page closes. */ }
  }

  async function action(work: () => Promise<void>) {
    if (inFlight.current || accessLost.current) return;
    inFlight.current = true;
    setBusy(true); setError(""); setNotice("");
    try { await work(); }
    catch (cause) {
      if (!alive.current || accessLost.current) return;
      const known = partnerChangeError(cause);
      if (cause instanceof OwnerSessionMismatchError || (partnerAccessDenied(cause)
          && (!known || (typeof cause === "object" && cause && "message" in cause && cause.message === "partner_access_manager_required")))) {
        accessLost.current = true;
        setAccounts(null); setAssignments([]); setBrands([]); setCandidate(null); setConfirmation(null); setDenied(true);
      } else setError(known ?? "Couldn’t load the requested Partner details. Try again.");
    } finally {
      inFlight.current = false;
      if (alive.current) setBusy(false);
    }
  }

  async function refresh(userId: string | null) {
    const result = await withBoardReadTimeout(runWithStaffSession(client, session, async (staff) => Promise.all([
      listPartnerAccounts(staff), userId ? listPartnerAssignments(staff, userId) : [],
      userId ? listAssignablePartnerBrands(staff) : [],
    ])));
    if (!alive.current || accessLost.current) return;
    setAccounts(result[0]); setAssignments(result[1]); setBrands(result[2]); setSelected(userId);
    setBrandId(""); setRelationship("assigned");
  }

  function changeAccess(identity: PartnerIdentity, active: boolean) {
    setConfirmation({ change: { operation: "access", userId: identity.user_id, active, requestId: crypto.randomUUID() },
      title: `${active ? "Grant" : "Revoke"} Partner access for ${identity.email}?`,
      detail: active ? undefined : "Revocation also removes every active Brand assignment." });
  }

  function changeAssignment(userId: string, workspaceId: string, kind: PartnerRelationship, active: boolean, brandName: string) {
    setConfirmation({ change: { operation: "assignment", userId, workspaceId, relationship: kind, active, requestId: crypto.randomUUID() },
      title: active ? `Add ${brandName} as ${kind}?` : `Remove access to ${brandName}?` });
  }

  function save(change: PartnerChange, retry: boolean) {
    void action(async () => {
      setConfirmation(null);
      remember(change);
      let committed: boolean;
      try {
        committed = await withBoardReadTimeout(runWithStaffSession(client, session, (staff) => commitPartnerChange(staff, change, retry)));
      } catch (cause) {
        const known = partnerChangeError(cause);
        if (known && alive.current && !accessLost.current) remember(null);
        if (!known && !partnerAccessDenied(cause) && !(cause instanceof OwnerSessionMismatchError)) {
          // An unknown result remains stored for an exact receipt check.
          return;
        }
        throw cause;
      }
      if (!alive.current || accessLost.current || !committed) return;
      remember(null);
      setEmail(""); setCandidate(null);
      setNotice("Partner change confirmed.");
      setAccounts(null); setAssignments([]); setBrands([]);
      await refresh(change.userId);
    });
  }

  const selectedAccount = accounts?.find((account) => account.user_id === selected);
  const choices = brands.filter((brand) => !assignments.some((assignment) => assignment.active && assignment.workspace_id === brand.workspace_id));
  const locked = busy || Boolean(pending) || Boolean(confirmation);

  return <div className={`role-desk role-desk--${appearance} ${styles.shell}`}>
    <header className="role-desk__header role-desk__header--workspace">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <Link href="/staff">Staff console</Link>
    </header>
    <main className={styles.main} aria-labelledby="manage-partners-heading">
      <div className={styles.heading}><h1 id="manage-partners-heading">Partner access</h1></div>
      {denied ? <section className={styles.card} role="status"><p>Your Staff access changed.</p><Link href="/staff">Back to Staff console</Link></section>
        : <>
          {error && <p role="alert">{error}</p>}
          {notice && <p role="status">{notice}</p>}
          {pending && <section className={styles.card} aria-label="Unconfirmed Partner change">
            <p role="status">{busy ? "Checking the saved change…" : "The change is unconfirmed. Check the same request to continue."}</p>
            {!busy && <button type="button" onClick={() => save(pending, true)}>Check and retry change</button>}
          </section>}
          {confirmation && <section className={styles.card} aria-labelledby="confirm-partner-change">
            <h2 id="confirm-partner-change">{confirmation.title}</h2>
            {confirmation.detail && <p>{confirmation.detail}</p>}
            <div className={styles.actions}><button type="button" onClick={() => setConfirmation(null)}>Keep current access</button>
              <button type="button" className={styles.primary} onClick={() => save(confirmation.change, false)}>Confirm change</button></div>
          </section>}
          <section className={styles.card} aria-labelledby="partner-find-title">
            <h2 id="partner-find-title">Find a confirmed account</h2>
            <form className={styles.actions} onSubmit={(event) => {
              event.preventDefault();
              setCandidate(null);
              void action(async () => {
                const found = await withBoardReadTimeout(runWithStaffSession(client, session, (staff) => findPartnerIdentity(staff, email)));
                if (!alive.current || accessLost.current) return;
                setCandidate(found);
                if (!found) setNotice("No eligible confirmed account matches that email.");
              });
            }}>
              <label>Email address<input type="email" autoComplete="off" required maxLength={320} value={email} disabled={locked}
                onChange={(event) => { setEmail(event.target.value); setCandidate(null); }}/></label>
              <button type="submit" disabled={locked}>Find account</button>
            </form>
            {candidate && <div className={styles.actions}><strong>{candidate.email}</strong>
              <button type="button" disabled={locked} onClick={() => changeAccess(candidate, true)}>Grant Partner access</button></div>}
          </section>
          <section className={styles.card} aria-labelledby="partner-roster-title">
            <div className={styles.heading}><h2 id="partner-roster-title">Partner accounts</h2>
              <button type="button" disabled={locked} onClick={() => void action(() => refresh(selected))}>Refresh accounts</button></div>
            {!accounts ? <p>Refresh to load the Partner roster.</p> : accounts.length === 0 ? <p>No Partner accounts yet.</p>
              : <ul className={styles.roster}>{accounts.map((account) => <li key={account.user_id}>
                <div><strong>{account.email}</strong><p>{account.active ? "Active" : "Revoked"} · {account.assigned_brand_count} Brands</p></div>
                <div className={styles.actions}>
                  <button type="button" disabled={locked} aria-label={`Manage Brands for ${account.email}`}
                    onClick={() => void action(() => refresh(account.user_id))}>Manage Brands</button>
                  <button type="button" disabled={locked} aria-label={`${account.active ? "Revoke" : "Restore"} Partner access for ${account.email}`}
                    onClick={() => changeAccess(account, !account.active)}>{account.active ? "Revoke access" : "Restore access"}</button>
                </div>
              </li>)}</ul>}
          </section>
          {selectedAccount && <section className={styles.card} aria-labelledby="partner-assignments-title">
            <h2 id="partner-assignments-title">Brand assignments</h2><p className={styles.assignmentAccount}>{selectedAccount.email}</p>
            {assignments.length === 0 ? <p>No Brand assignments yet.</p> : <ul className={styles.roster}>{assignments.map((assignment) => <li key={assignment.assignment_id}>
              <div><strong>{assignment.brand_name}</strong><p>{labelRelationship(assignment.relationship_kind)}{assignment.active ? "" : " · Revoked"}</p></div>
              {assignment.active && <button type="button" disabled={locked} aria-label={`Remove ${assignment.brand_name} assignment`}
                onClick={() => changeAssignment(selectedAccount.user_id, assignment.workspace_id, assignment.relationship_kind, false, assignment.brand_name)}>Remove</button>}
            </li>)}</ul>}
            {selectedAccount.active && choices.length > 0 && <form className={styles.actions} onSubmit={(event) => {
              event.preventDefault();
              const brand = choices.find((item) => item.workspace_id === brandId);
              if (brand) changeAssignment(selectedAccount.user_id, brand.workspace_id, relationship, true, brand.display_name);
            }}>
              <label>Brand<select value={brandId} onChange={(event) => setBrandId(event.target.value)} disabled={locked} required>
                <option value="">Choose a Brand</option>
                {choices.map((brand) => <option key={brand.workspace_id} value={brand.workspace_id}>{brand.display_name}</option>)}
              </select></label>
              <label>Relationship<select value={relationship} disabled={locked} onChange={(event) => setRelationship(event.target.value as PartnerRelationship)}>
                <option value="assigned">Assigned</option><option value="referred">Referred</option>
              </select></label>
              <button type="submit" disabled={locked || !brandId}>Add Brand</button>
            </form>}
          </section>}
        </>}
    </main>
  </div>;
}
