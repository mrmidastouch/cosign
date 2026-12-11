"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { CreatorCircleNotice as Notice } from "@/lib/creator-circle-destination";
import {
  decideCircleNotice, readCircleNotice, type CircleNoticeContent, type CircleNoticeDecision,
} from "@/lib/supabase/creator-circle-notices";
import type { Database } from "@/lib/supabase/database.types";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";

export function CreatorCircleNotice({ client, ownerId, circleId, notice, onDecided }: {
  client: SupabaseClient<Database>; ownerId: string; circleId: string; notice: Notice;
  onDecided: (message: string) => void;
}) {
  const [content, setContent] = useState<CircleNoticeContent | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error">("loading");
  const [status, setStatus] = useState("");
  const [pending, setPending] = useState<CircleNoticeDecision | null>(null);
  const [saving, setSaving] = useState(false);
  const heading = useRef<HTMLHeadingElement>(null);
  const mounted = useRef(false);
  const request = useRef(0);
  const inFlight = useRef(false);
  const focused = useRef(false);
  const decided = useRef(false);

  const refresh = useCallback(async () => {
    if (decided.current || inFlight.current) return;
    const sequence = ++request.current;
    try {
      const next = await runWithOwnerAccess(client, ownerId, (owner) => readCircleNotice(owner, circleId, notice));
      if (request.current !== sequence) return;
      setContent(next);
      setState("ready");
    } catch (cause) {
      if (request.current !== sequence) return;
      setContent(null);
      setState(cause instanceof OwnerSessionMismatchError ? "ready" : "error");
    }
  }, [circleId, client, notice, ownerId]);

  useEffect(() => {
    mounted.current = true;
    void refresh();
    const stopPolling = startVisibleOnlineRefreshPoll(() => { void refresh(); });
    window.addEventListener("focus", refresh);
    return () => {
      mounted.current = false;
      request.current += 1;
      stopPolling();
      window.removeEventListener("focus", refresh);
    };
  }, [refresh]);

  useEffect(() => {
    if (state === "loading" || focused.current) return;
    const frame = window.requestAnimationFrame(() => {
      focused.current = true;
      heading.current?.scrollIntoView({ block: "center" });
      heading.current?.focus({ preventScroll: true });
    });
    return () => window.cancelAnimationFrame(frame);
  }, [state]);

  async function save(attempt: CircleNoticeDecision, retry = false) {
    if (inFlight.current) return;
    inFlight.current = true;
    request.current += 1;
    setSaving(true);
    setPending(attempt);
    setStatus("");
    try {
      await runWithOwnerAccess(client, ownerId, async (owner) => {
        if (retry) await readCircleNotice(owner, circleId, notice);
        await decideCircleNotice(owner, circleId, attempt);
      });
      if (!mounted.current) return;
      decided.current = true;
      setPending(null);
      setContent(null);
      onDecided(attempt.action === "approve" ? "Join request approved." : "Join request declined.");
    } catch (cause) {
      if (!mounted.current) return;
      if (cause instanceof OwnerSessionMismatchError) {
        setContent(null);
        setPending(null);
      } else {
        const code = typeof cause === "object" && cause !== null && "code" in cause ? cause.code : null;
        const stale = code === "P0001" && typeof cause === "object" && cause !== null
          && "message" in cause && cause.message === "creator_circle_join_request_changed";
        if (stale || code === "40001" || code === "42501" || code === "55000" || code === "23505" || code === "54000" || code === "PGRST202") {
          setPending(null);
          setStatus(code === "PGRST202" ? "This request can’t be decided until this environment is updated." : "Couldn’t decide this request. Check the latest Circle access and request status.");
        }
      }
    } finally {
      inFlight.current = false;
      if (mounted.current) {
        setSaving(false);
        await refresh();
      }
    }
  }

  return <section className="circle-room__notice" aria-labelledby="circle-notice-heading">
    <h3 ref={heading} id="circle-notice-heading" tabIndex={-1}>
      {notice.kind === "mention" ? "Mentioned message" : "Circle join request"}
    </h3>
    {state === "loading" && <p role="status">Opening notification…</p>}
    {state === "error" && <div role="alert">
      <p>Couldn’t open the notification.</p>
      <button type="button" className="community-secondary" onClick={() => void refresh()}>Try again</button>
    </div>}
    {state === "ready" && !content && !status && !pending && <p role="status">
      {notice.kind === "mention" ? "This mention is no longer available." : "This join request is no longer pending."}
    </p>}
    {content?.kind === "mention" && <article className="circle-message">
      <strong>{content.record.display_name}</strong>
      <p>{content.record.body}</p>
    </article>}
    {content?.kind === "join_request" && !pending && <div className="circle-card">
      <div className="circle-card__body">
        <strong>{content.record.display_name}</strong><p>@{content.record.handle}</p>
      </div>
      <div className="circle-card__actions">
        {(["approve", "decline"] as const).map((action) => <button key={action} type="button"
          className={action === "approve" ? "community-primary" : "community-secondary"}
          onClick={() => void save({ action, requestId: crypto.randomUUID(), applicant: content.record })}>
          {action === "approve" ? "Approve request" : "Decline request"}
        </button>)}
      </div>
    </div>}
    {pending && <div>
      <p role="status">{saving ? "Checking the request decision…" : "The decision is unconfirmed."}</p>
      {!saving && <button type="button" className="community-secondary"
        onClick={() => void save(pending, true)}>Check and retry decision</button>}
    </div>}
    {status && <p role="status">{status}</p>}
  </section>;
}
