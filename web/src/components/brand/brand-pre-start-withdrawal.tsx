"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import type { Database } from "@/lib/supabase/database.types";
import { validDealId } from "@/lib/supabase/deal-messages";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import styles from "./brand-inbox-workflows.module.css";

type Status = Database["public"]["Functions"]["get_brand_pre_start_withdrawal"]["Returns"][number];
type Attempt = { version: number; state: string; requestId: string };

function validStateToken(token: unknown): token is string {
  return typeof token === "string" && token.length <= 128 && /^[a-z_]+(?::[a-z_]+){1,3}$/.test(token);
}

function readAttempt(key: string): Attempt | null {
  try {
    const saved = JSON.parse(window.sessionStorage.getItem(key) ?? "null");
    return saved && Number.isSafeInteger(saved.version) && saved.version > 0
      && validStateToken(saved.state) && typeof saved.requestId === "string" && validDealId(saved.requestId)
      ? saved : null;
  } catch { return null; }
}

export function BrandPreStartWithdrawal({ dealId, userId, workspaceId, onWithdrawn }: {
  dealId: string; userId: string; workspaceId: string; onWithdrawn: () => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const key = `cosign:agreement-withdraw:${userId}:${workspaceId}:${dealId}`;
  const args = useMemo(() => ({ p_workspace_id: workspaceId, p_deal_id: dealId }), [dealId, workspaceId]);
  const [status, setStatus] = useState<Status | null>(null);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState("");
  const [operation, setOperation] = useState<"checking" | "withdrawing" | null>(null);
  const inFlight = useRef(false);
  const mounted = useRef(false);

  const readStatus = useCallback(() => runWithOwnerAccess(client, userId, async (owner) => {
    const { data, error } = await owner.rpc("get_brand_pre_start_withdrawal", args);
    if (error?.code === "PGRST202") return null;
    if (error) throw error;
    const row = data?.[0];
    if (!row) return null;
    if (data.length !== 1 || row.deal_id !== dealId || !Number.isSafeInteger(row.contract_version)
        || row.contract_version < 1 || typeof row.withdrawn !== "boolean"
        || (row.withdrawn ? row.state_token !== null : !validStateToken(row.state_token))) {
      throw new Error("Withdrawal status could not be verified.");
    }
    return row;
  }), [args, client, dealId, userId]);

  function remember(value: Attempt | null) {
    setAttempt(value);
    try {
      if (value) window.sessionStorage.setItem(key, JSON.stringify(value));
      else window.sessionStorage.removeItem(key);
    } catch { /* The open page can still reconcile the latest attempt. */ }
  }

  useEffect(() => {
    mounted.current = true;
    let active = true;
    const saved = readAttempt(key);
    setAttempt(saved);
    void readStatus().then((current) => {
      if (!active) return;
      setStatus(current);
      if (current?.withdrawn) {
        onWithdrawn();
        setAttempt(null);
        try { window.sessionStorage.removeItem(key); } catch { /* Best-effort cleanup. */ }
      }
    }).catch(() => {
      if (active && saved) setError("The withdrawal status could not be checked.");
    });
    return () => { active = false; mounted.current = false; };
  }, [key, onWithdrawn, readStatus]);

  async function withdraw() {
    if (inFlight.current) return;
    const next = attempt ?? (confirming && status?.state_token ? {
      version: status.contract_version, state: status.state_token, requestId: crypto.randomUUID(),
    } : null);
    if (!next) return;
    inFlight.current = true;
    setError("");
    setOperation(attempt ? "checking" : "withdrawing");
    try {
      let snapshot = status;
      if (attempt) {
        const current = await readStatus();
        if (!mounted.current) return;
        snapshot = current;
        setStatus(current);
        if (current?.withdrawn) {
          onWithdrawn();
          remember(null);
          return;
        }
        if (current?.state_token !== attempt.state || current.contract_version !== attempt.version) {
          remember(null);
          setConfirming(false);
          setError("The deal changed. Review its current status before withdrawing.");
          return;
        }
      }
      remember(next);
      setConfirming(false);
      setOperation("withdrawing");
      await runWithOwnerAccess(client, userId, async (owner) => {
        const { data, error } = await owner.rpc("withdraw_brand_pre_start_agreement", {
          ...args, p_expected_contract_version: next.version,
          p_expected_state: next.state, p_request_id: next.requestId,
        });
        if (error) throw error;
        if (data !== "withdrawn_pre_start") throw new Error("Withdrawal could not be verified.");
      });
      if (!mounted.current) return;
      if (snapshot) setStatus({ ...snapshot, state_token: null, withdrawn: true });
      onWithdrawn();
      remember(null);
    } catch (cause) {
      if (!mounted.current) return;
      const code = cause && typeof cause === "object" && "code" in cause ? cause.code : null;
      if (cause instanceof OwnerSessionMismatchError || code === "42501" || code === "28000") {
        setAttempt(null);
        setStatus(null);
        setError("");
      } else if (code === "40001" || code === "23505" || code === "22023" || code === "PGRST202") {
        remember(null);
        setStatus(null);
        setError("The deal changed. Refresh the conversation to see its current status.");
      } else {
        setError("Withdrawal could not be confirmed. A retry checks the current status first.");
      }
    } finally {
      inFlight.current = false;
      if (mounted.current) setOperation(null);
    }
  }

  if (!status && !attempt && !error) return null;
  const signed = status?.contract_state === "signed";
  const agreement = signed || status?.contract_state === "sent" || status?.contract_state === "creator_review";
  return <section className={styles.withdrawalPanel} aria-label="Pre-start withdrawal" aria-busy={!!operation}>
    {status?.withdrawn ? <>
      <p role="status">{agreement ? "Agreement" : "Offer"} withdrawn before work started.</p>
      {signed && <a href={`/agreements/${dealId}/${status.contract_version}`}>Open signed copy</a>}
    </> : <>
      {confirming && <p>
        {agreement ? "Withdraw this agreement?" : "Withdraw this offer?"} The Creator will be notified and the conversation will be archived.
      </p>}
      {error && <p role="alert">{error}</p>}
      {operation && <p role="status">{operation === "checking" ? "Checking withdrawal…" : "Withdrawing…"}</p>}
      <div className={styles.withdrawalActions}>
        {attempt ? <button type="button" disabled={!!operation} onClick={withdraw}>Retry withdrawal</button>
          : confirming ? <>
            <button type="button" disabled={!!operation} onClick={withdraw}>Confirm withdrawal</button>
            <button type="button" disabled={!!operation} onClick={() => setConfirming(false)}>Cancel</button>
          </> : status?.state_token && <button type="button" onClick={() => {
            setError("");
            setConfirming(true);
          }}>{agreement ? "Withdraw agreement" : "Withdraw offer"}</button>}
      </div>
    </>}
  </section>;
}
