"use client";

import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { loadCreatorCompletionNotice, type CompletionNoticeTarget, type CompletionNoticeResult } from "@/lib/supabase/creator-completion-notice";

export function CreatorCompletionNotice({ dealId, userId, target, className }: {
  dealId: string; userId: string; target: CompletionNoticeTarget; className?: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [owner, setOwner] = useState<string | null>(null);
  const [result, setResult] = useState<CompletionNoticeResult | null>(null);
  const [retry, setRetry] = useState(0);
  const expected = userId.toLowerCase();
  useEffect(() => {
    let active = true;
    let generation = 0;
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      generation++;
      const next = session?.user.id.toLowerCase() ?? null;
      setOwner(next);
      setResult(null);
      if (next !== expected) return;
      const request = generation;
      void runWithOwnerAccess(client, expected, (ownerClient) => loadCreatorCompletionNotice(ownerClient, dealId, target))
        .then((value) => { if (active && request === generation) setResult(value); },
          () => { if (active && request === generation) setResult({ kind: "retry" }); });
    });
    return () => { active = false; generation++; subscription.unsubscribe(); };
  }, [client, dealId, expected, target.notificationId, target.requestId, retry]);

  if (owner !== expected) return null;
  return <section className={className} aria-labelledby="completion-notice-title">
    <h2 id="completion-notice-title">Completion approval</h2>
    {!result ? <p role="status">Loading approval details…</p>
      : result.kind === "retry" ? <div role="alert"><p>Approval details couldn’t load.</p>
        <button type="button" onClick={() => setRetry((value) => value + 1)}>Try again</button></div>
      : result.kind === "unavailable" ? <p role="status">This approval notice is unavailable.</p>
      : <>
        <p>Approved <time dateTime={result.record.approved_at}>{new Intl.DateTimeFormat("en-US", { dateStyle: "medium", timeStyle: "short" }).format(new Date(result.record.approved_at))}</time> · Agreement version {result.record.contract_version}</p>
        {result.record.payment_blocker && <p>Payment tracking is unavailable for these agreement terms.</p>}
        <Link href={`/agreements/${dealId}/${result.record.contract_version}`}>View signed agreement ↗</Link>
      </>}
  </section>;
}
