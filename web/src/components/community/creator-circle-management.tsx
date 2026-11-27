"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  circleManagementError, commitCircleManagement, getCircleManagement, listCircleJoinRequests,
  type CircleInvitePolicy, type CircleJoinCursor, type CircleJoinRequest, type CircleManagement,
  type CircleManagementCommand,
} from "@/lib/supabase/creator-circle-management";
import type { Database } from "@/lib/supabase/database.types";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";

export function CreatorCircleManagement({ circleId, ownerId, client, onChanged }: {
  circleId: string; ownerId: string; client: SupabaseClient<Database>;
  onChanged: (policy: CircleInvitePolicy, refreshMembers: boolean) => void;
}) {
  const [management, setManagement] = useState<CircleManagement | null>(null);
  const [rows, setRows] = useState<CircleJoinRequest[]>([]);
  const [cursor, setCursor] = useState<CircleJoinCursor | null>(null);
  const [loadState, setLoadState] = useState<"loading" | "ready" | "error">("loading");
  const [selection, setSelection] = useState<{ policy: CircleInvitePolicy; source: CircleManagement } | null>(null);
  const [pending, setPending] = useState<CircleManagementCommand | null>(null);
  const [saving, setSaving] = useState(false);
  const [status, setStatus] = useState("");
  const mounted = useRef(false);
  const readVersion = useRef(0);
  const writing = useRef(false);

  const refresh = useCallback(async (before?: CircleJoinCursor) => {
    if (writing.current) return null;
    const request = ++readVersion.current;
    setLoadState("loading");
    try {
      const state = await runWithOwnerAccess(client, ownerId, async (owner) => {
        const current = await getCircleManagement(owner, circleId);
        const page = current?.visibility === "public" ? await listCircleJoinRequests(owner, circleId, before) : null;
        return { current, page };
      });
      if (request !== readVersion.current) return null;
      setManagement(state.current);
      if (!state.current || !state.page) { setRows([]); setCursor(null); }
      else {
        const loaded = state.page;
        setRows((current) => before
          ? [...current, ...loaded.rows.filter((row) => !current.some((item) => item.profile_id === row.profile_id))]
          : loaded.rows);
        setCursor(loaded.next);
      }
      setLoadState("ready");
      return state.current;
    } catch (cause) {
      if (request !== readVersion.current) return null;
      setRows([]); setCursor(null); setManagement(null);
      setLoadState(cause instanceof OwnerSessionMismatchError ? "ready" : "error");
      return null;
    }
  }, [circleId, client, ownerId]);

  useEffect(() => {
    mounted.current = true;
    void refresh();
    const recheck = () => { void refresh(); };
    window.addEventListener("focus", recheck);
    return () => {
      mounted.current = false;
      readVersion.current += 1;
      window.removeEventListener("focus", recheck);
    };
  }, [refresh]);

  async function save(action: CircleManagementCommand, retry: boolean) {
    if (writing.current) return;
    writing.current = true;
    readVersion.current += 1;
    setSaving(true);
    setPending(action);
    setStatus("");
    let confirmed = false;
    let recheck = false;
    try {
      confirmed = await runWithOwnerAccess(client, ownerId, (owner) => commitCircleManagement(owner, action, retry));
      if (!mounted.current || !confirmed) return;
      setSelection(null);
      setStatus(action.operation === "invites" ? "Invitation settings saved."
        : action.action === "approve" ? "Join request approved." : "Join request declined.");
      recheck = true;
    } catch (cause) {
      if (!mounted.current) return;
      const message = circleManagementError(cause);
      if (cause instanceof OwnerSessionMismatchError || message) {
        setStatus(message ?? "");
        setSelection(null);
        recheck = true;
      }
    } finally {
      writing.current = false;
      if (mounted.current) {
        setSaving(false);
        if (recheck) {
          const current = await refresh();
          if (!mounted.current) return;
          setPending(null);
          if (current && confirmed) onChanged(current.invite_policy, action.operation === "join" && action.action === "approve");
        }
      }
    }
  }

  function updatePolicy(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selection || pending || loadState !== "ready") return;
    const { source, policy } = selection;
    void save({
      operation: "invites", circleId, requestId: crypto.randomUUID(),
      current: source.invite_policy, next: policy, version: source.circle_version,
    }, false);
  }

  if (loadState === "ready" && !management && !pending && !status) return null;
  const locked = Boolean(pending) || loadState !== "ready";
  return <div className="circle-room__management" aria-busy={saving || loadState === "loading"}>
    {loadState === "loading" && !management && <p role="status">Checking Circle access…</p>}
    {loadState === "error" && <p role="alert">Circle management couldn’t load.</p>}
    {status && <p role="status">{status}</p>}
    {pending && <div className="community-alert">
      <p role="status">{saving ? "Checking the saved change…" : "This change is unconfirmed."}</p>
      {!saving && <button type="button" className="community-secondary"
        onClick={() => void save(pending, true)}>Check and retry change</button>}
    </div>}
    {management?.visibility === "public" && <section aria-labelledby="circle-join-queue-title">
      <h4 id="circle-join-queue-title">Join requests</h4>
      {loadState === "ready" && rows.length === 0 && <p>No pending requests.</p>}
      {rows.length > 0 && <ul className="circle-join-queue">
        {rows.map((applicant) => <li key={applicant.profile_id}>
          <div>
            <strong>{applicant.display_name}</strong>
            <small>@{applicant.handle}</small>
            <small>{applicant.rank_name} · {applicant.mutual_friend_count} mutual {applicant.mutual_friend_count === 1 ? "friend" : "friends"}</small>
            <time dateTime={applicant.requested_at}>{new Date(applicant.requested_at).toLocaleDateString()}</time>
          </div>
          <div className="circle-member-actions">
            {(["approve", "decline"] as const).map((action) => <button type="button" key={action} disabled={locked}
              className={action === "approve" ? "community-primary" : "community-secondary"}
              aria-label={`${action === "approve" ? "Approve" : "Decline"} request from ${applicant.display_name}`}
              onClick={() => void save({ operation: "join", action, applicant, circleId, requestId: crypto.randomUUID() }, false)}>
              {action === "approve" ? "Approve" : "Decline"}
            </button>)}
          </div>
        </li>)}
      </ul>}
      {cursor && <button className="community-secondary" type="button" disabled={locked}
        onClick={() => void refresh(cursor)}>Load more requests</button>}
    </section>}
    {management?.role === "owner" && <form onSubmit={updatePolicy}>
      <h4>Invitation settings</h4>
      <label>Who can invite
        <select value={selection?.policy ?? management.invite_policy} disabled={locked} onChange={(event) => {
          const policy = event.target.value as CircleInvitePolicy;
          setSelection(policy === management.invite_policy ? null : { policy, source: management });
        }}>
          <option value="managers_only">Owners and moderators</option>
          <option value="members">All members</option>
        </select>
      </label>
      <button className="community-primary" type="submit" disabled={locked || !selection}>Save invitation settings</button>
    </form>}
    {(management || loadState === "error") && <button type="button" className="community-secondary"
      disabled={locked && loadState !== "error"} onClick={() => void refresh()}>Refresh Circle management</button>}
  </div>;
}
