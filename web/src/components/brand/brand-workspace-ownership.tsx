"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { emailAuthSignInHref } from "@/lib/supabase/email-auth-routing.mjs";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import type { BrandWorkspaceTeamEntry } from "@/lib/supabase/brand-team";
import {
  resolveBrandOwnershipTransfer, validBrandOwnershipAttempt, type BrandOwnershipAttempt,
} from "@/lib/supabase/brand-workspace-ownership";
import styles from "./brand-team.module.css";

export function BrandWorkspaceOwnership({ workspaceId, userId, primaryOwner, checking, candidates, onTransfer, onRefresh }: {
  workspaceId: string; userId: string; candidates: BrandWorkspaceTeamEntry[];
  primaryOwner: boolean; checking: boolean;
  onTransfer: () => void; onRefresh: () => void;
}) {
  const [client] = useState(createBrowserSupabaseClient);
  const key = `cosign:brand-ownership-transfer:${userId}:${workspaceId}`;
  const [targetId, setTargetId] = useState("");
  const [attempt, setAttempt] = useState<BrandOwnershipAttempt | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [receipt, setReceipt] = useState(false);
  const [needsSignIn, setNeedsSignIn] = useState(false);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const mounted = useRef(false);
  const inFlight = useRef(false);
  const candidate = candidates.find((row) => row.userId === (attempt?.targetId ?? targetId));
  const candidateMatches = !!candidate && (!attempt || candidate.version === attempt.version);
  const signInHref = emailAuthSignInHref(`/app/brand/team?workspace=${workspaceId}`, "/app", true);

  function remember(value: BrandOwnershipAttempt | null) {
    setAttempt(value);
    try {
      if (value) window.sessionStorage.setItem(key, JSON.stringify(value));
      else window.sessionStorage.removeItem(key);
    } catch { /* The open page can still verify the request. */ }
  }

  useEffect(() => {
    mounted.current = true;
    let active = true;
    let saved: unknown;
    try { saved = JSON.parse(window.sessionStorage.getItem(key) ?? "null"); } catch { /* No saved request. */ }
    if (validBrandOwnershipAttempt(saved)) {
      const previous = saved;
      setAttempt(previous);
      inFlight.current = true;
      setBusy(true);
      void runWithOwnerAccess(client, userId, (owner) => resolveBrandOwnershipTransfer(owner, {
        workspaceId, previousOwnerId: userId, attempt: previous,
      }, "read")).then((value) => {
        if (active && value) setReceipt(true);
      }).catch(() => {
        if (active) setError("Couldn’t check the transfer. Try again to verify its status.");
      }).finally(() => {
        if (active) {
          inFlight.current = false;
          setBusy(false);
        }
      });
    }
    return () => { active = false; mounted.current = false; };
  }, [client, key, userId, workspaceId]);

  async function submit() {
    if (inFlight.current || receipt) return;
    const next = attempt ?? (confirming && candidate?.userId ? {
      targetId: candidate.userId, version: candidate.version, requestId: crypto.randomUUID(),
    } : null);
    if (!next) return;
    inFlight.current = true;
    setBusy(true);
    setError("");
    setNeedsSignIn(false);
    const target = { workspaceId, previousOwnerId: userId, attempt: next };
    try {
      if (attempt) {
        const existing = await runWithOwnerAccess(client, userId,
          (owner) => resolveBrandOwnershipTransfer(owner, target, "read"));
        if (!mounted.current) return;
        if (existing) {
          setReceipt(true);
          onTransfer();
          return;
        }
        if (!candidateMatches) {
          setError("That teammate’s access changed. Refresh the team before choosing a recipient.");
          return;
        }
      }
      remember(next);
      await runWithOwnerAccess(client, userId,
        (owner) => resolveBrandOwnershipTransfer(owner, target, "transfer"));
      if (!mounted.current) return;
      setReceipt(true);
      onTransfer();
    } catch (cause) {
      if (!mounted.current || cause instanceof OwnerSessionMismatchError) return;
      const failure = typeof cause === "object" && cause !== null ? cause as { code?: string; message?: string } : {};
      if (failure.message === "brand_workspace_transfer_reauthentication_required") {
        setNeedsSignIn(true);
        setError("Sign in again before transferring ownership.");
      } else if (["40001", "42501", "22023", "23505", "PGRST202"].includes(failure.code ?? "")) {
        remember(null);
        setConfirming(false);
        setTargetId("");
        setError("The teammate or your access changed. Check the current team and try again.");
        onRefresh();
      } else {
        setError("Couldn’t confirm the transfer. Retry to check whether it completed.");
      }
    } finally {
      inFlight.current = false;
      if (mounted.current) setBusy(false);
    }
  }

  function cancel() {
    remember(null);
    setNeedsSignIn(false);
    setConfirming(false);
    setTargetId("");
    setError("");
  }

  if (!receipt && !attempt && !primaryOwner && !error) return null;
  return <section className={styles.panel} aria-labelledby="brand-ownership-title" aria-busy={busy}>
    <h2 id="brand-ownership-title">Workspace ownership</h2>
    {receipt ? <>
      <p role="status">Ownership transfer confirmed.</p>
      <button type="button" className={styles.secondary} onClick={() => {
        cancel();
        setReceipt(false);
      }}>Done</button>
    </> : <>
      {(confirming || attempt) ? <>
        {candidate && <p>Transfer primary ownership to <strong>{candidate.email ?? "this teammate"}</strong>?
          {" "}This account will become a workspace member.</p>}
        {error && <p className={styles.alert} role="alert">{error}</p>}
        <div className={styles.actions}>
          {needsSignIn ? <Link className={styles.primary} href={signInHref}>Sign in again</Link>
            : <button className={styles.primary} type="button" disabled={busy || checking}
              onClick={() => void submit()}>{busy ? "Checking transfer…"
                : candidateMatches ? "Confirm transfer" : "Check transfer status"}</button>}
          <button className={styles.secondary} type="button" disabled={busy} onClick={cancel}>Cancel</button>
        </div>
      </> : candidates.length === 0 ? <p>Add a verified teammate before transferring ownership.</p> : <>
        <p>Choose a verified teammate to take over this workspace and its Brand profile.</p>
        {error && <p className={styles.alert} role="alert">{error}</p>}
        <div className={styles.actions}>
          <select aria-label="New primary owner" className={styles.ownershipSelect}
            value={targetId} onChange={(event) => setTargetId(event.target.value)}>
            <option value="">Choose a teammate</option>
            {candidates.map((row) => <option key={row.entryId} value={row.userId ?? ""}>
              {row.email ?? "Verified teammate"}
            </option>)}
          </select>
          <button className={styles.secondary} type="button" disabled={!candidate}
            onClick={() => { setConfirming(true); setError(""); }}>Transfer ownership</button>
        </div>
      </>}
    </>}
  </section>;
}
