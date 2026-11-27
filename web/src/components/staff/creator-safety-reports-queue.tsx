"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  CreatorSafetyReportError,
  listCreatorSafetyReportsWithContent,
  transitionCreatorSafetyReport,
  type CreatorReportFilter,
  type CreatorSafetyReport,
  type CreatorSafetyReportAttempt,
  type CreatorSafetyReportPage,
  type ReportCursor,
} from "@/lib/supabase/creator-safety-reports";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { observeStaffSession } from "@/lib/supabase/staff-session";
import styles from "./staff-workspace.module.css";

const filters: Array<{ value: CreatorReportFilter; label: string }> = [
  { value: "open", label: "Open" },
  { value: "reviewing", label: "In review" },
  { value: "resolved", label: "Reviewed" },
  { value: "all", label: "All reports" },
];
const contentLabel = {
  profile: "Profile",
  campaign: "Campaign brief",
  deal_message: "Deal message",
  campaign_message: "Campaign room message",
  friend_message: "Friend message",
};

function reportTime(value: string): string {
  const timestamp = Date.parse(value);
  return Number.isFinite(timestamp)
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(timestamp)
    : "Time unavailable";
}

export function CreatorSafetyReportsQueue({ ownerId, initial, appearance = "system" }: {
  ownerId: string;
  initial: CreatorSafetyReportPage;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [reports, setReports] = useState(initial.reports);
  const [ownerReady, setOwnerReady] = useState(false);
  const [sessionChanged, setSessionChanged] = useState(false);
  const [filter, setFilter] = useState<CreatorReportFilter>("open");
  const [hasMore, setHasMore] = useState(initial.hasMore);
  const [cursor, setCursor] = useState<ReportCursor | null>(initial.nextCursor);
  const [loading, setLoading] = useState(false);
  const [busyID, setBusyID] = useState<string | null>(null);
  const [pending, setPending] = useState<CreatorSafetyReportAttempt | null>(null);
  const [message, setMessage] = useState<{ kind: "status" | "error"; text: string } | null>(null);
  const pendingRef = useRef<CreatorSafetyReportAttempt | null>(null);
  const ownerMatchesRef = useRef(false);
  const sessionChangedRef = useRef(false);
  const ownerGeneration = useRef(0);

  const invalidateOwner = useCallback(() => {
    if (!ownerMatchesRef.current && sessionChangedRef.current) return;
    ownerMatchesRef.current = false;
    sessionChangedRef.current = true;
    ownerGeneration.current += 1;
    pendingRef.current = null;
    setOwnerReady(false);
    setSessionChanged(true);
    setReports([]);
    setFilter("open");
    setHasMore(false);
    setCursor(null);
    setLoading(false);
    setBusyID(null);
    setPending(null);
    setMessage(null);
  }, []);

  const load = useCallback(async (nextFilter: CreatorReportFilter, nextCursor: ReportCursor | null = null, append = false) => {
    if (!ownerMatchesRef.current) return;
    const requestGeneration = ownerGeneration.current;
    setLoading(true);
    setMessage(null);
    try {
      const page = await runWithOwnerAccess(client, ownerId, (ownerClient) =>
        listCreatorSafetyReportsWithContent(ownerClient, nextFilter, nextCursor));
      if (requestGeneration !== ownerGeneration.current || !ownerMatchesRef.current) return;
      setReports((current) => append
        ? [...current, ...page.reports.filter((item) =>
          !current.some((existing) => existing.report_id === item.report_id))]
        : page.reports);
      setFilter(nextFilter);
      setCursor(page.nextCursor);
      setHasMore(page.hasMore);
    } catch (cause) {
      if (requestGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateOwner();
        return;
      }
      const error = cause instanceof CreatorSafetyReportError
        ? cause : new CreatorSafetyReportError("retryable");
      if (error.operation === "unavailable") setReports([]);
      setMessage({ kind: "error", text: error.message });
    } finally {
      if (requestGeneration === ownerGeneration.current) setLoading(false);
    }
  }, [client, invalidateOwner, ownerId]);

  async function update(report: CreatorSafetyReport, nextState: "reviewing" | "resolved") {
    if (!ownerMatchesRef.current || busyID
        || (pendingRef.current && pendingRef.current.reportId !== report.report_id)) return;
    const requestGeneration = ownerGeneration.current;
    const attempt = pendingRef.current ?? {
      reportId: report.report_id,
      expectedVersion: report.version,
      nextState,
      requestId: crypto.randomUUID(),
    };
    pendingRef.current = attempt;
    setPending(attempt);
    setBusyID(report.report_id);
    setMessage(null);
    try {
      const result = await runWithOwnerAccess(client, ownerId, (ownerClient) =>
        transitionCreatorSafetyReport(ownerClient, attempt));
      if (requestGeneration !== ownerGeneration.current || !ownerMatchesRef.current) return;
      pendingRef.current = null;
      setPending(null);
      setReports((current) => current.flatMap((item) => {
        if (item.report_id !== report.report_id) return [item];
        if (filter !== "all" && filter !== result.state) return [];
        return [{ ...item, state: result.state, version: result.version }];
      }));
      setMessage({ kind: "status", text: "Report status updated." });
    } catch (cause) {
      if (requestGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateOwner();
        return;
      }
      const error = cause instanceof CreatorSafetyReportError
        ? cause : new CreatorSafetyReportError("retryable");
      if (error.operation !== "retryable") {
        pendingRef.current = null;
        setPending(null);
      }
      if (error.operation === "unavailable") setReports([]);
      if (error.operation === "conflict") {
        await load(filter);
        if (requestGeneration !== ownerGeneration.current || !ownerMatchesRef.current) return;
        setMessage({ kind: "error", text: "Another staff member updated this report. The queue has been refreshed." });
      } else {
        setMessage({ kind: "error", text: error.message });
      }
    } finally {
      if (requestGeneration === ownerGeneration.current) setBusyID(null);
    }
  }

  useEffect(() => observeStaffSession(client, ownerId, (access) => {
    if (access !== "ready") {
      if (ownerMatchesRef.current || access === "changed") invalidateOwner();
      return;
    }
    const needsReload = sessionChangedRef.current;
    ownerMatchesRef.current = true;
    sessionChangedRef.current = false;
    setOwnerReady(true);
    setSessionChanged(false);
    if (needsReload) void load("open");
  }), [client, invalidateOwner, load, ownerId]);

  if (!ownerReady) return <main className={`staff-reports staff-reports--${appearance} ${styles.reports}`}>
    <h1 id="staff-reports-title">Staff review access</h1>
    <p role="status">{sessionChanged
      ? "This staff session changed. Sign in with the staff account that opened this queue."
      : "Checking your staff sign-in…"}</p>
    {sessionChanged && <a href="/auth?mode=signin">Sign in with staff account</a>}
  </main>;

  return <main className={`staff-reports staff-reports--${appearance} ${styles.reports}`} aria-labelledby="staff-reports-title">
    <h1 id="staff-reports-title">Creator safety reports</h1>
    <p className="staff-reports__intro">
      Review private safety reports and update their triage status.
    </p>
    <div className="staff-reports__policy">
      Report details are private. Open only the cases needed for your work. Enforcement and appeals require a separate published policy.
    </div>

    <div className="staff-reports__toolbar">
      <label htmlFor="staff-report-filter">Show reports</label>
      <select id="staff-report-filter" value={filter} disabled={loading || pending !== null}
        onChange={(event) => { void load(event.currentTarget.value as CreatorReportFilter); }}>
        {filters.map((item) => <option key={item.value} value={item.value}>{item.label}</option>)}
      </select>
      <button type="button" disabled={loading || pending !== null}
        onClick={() => { void load(filter); }}>
        {loading ? "Refreshing…" : "Refresh"}
      </button>
    </div>
    {message && <p className={"staff-reports__message staff-reports__message--" + message.kind}
      role={message.kind === "error" ? "alert" : "status"}>{message.text}</p>}

    {reports.length === 0
      ? <section className="staff-reports__empty" aria-live="polite">
        <h2>{loading ? "Loading reports…" : "No reports in this view"}</h2>
        {!loading && <p>New private reports will appear here when submitted.</p>}
      </section>
      : <section className="staff-reports__list" aria-label={reports.length + " reports"}>
        {reports.map((report) => {
          const retrying = pending?.reportId === report.report_id;
          const nextState = retrying ? pending.nextState : report.state === "open" ? "reviewing" : "resolved";
          return <article className="staff-report" key={report.report_id}>
            <header className="staff-report__header">
              <div>
                <p className="staff-report__reference">Case {report.report_id.slice(0, 8)}</p>
                <h2>{report.category.replaceAll("_", " ")}</h2>
              </div>
              <span className={"staff-report__state staff-report__state--" + report.state}>
                {report.state === "reviewing" ? "In review" : report.state === "resolved" ? "Reviewed" : "Open"}
              </span>
            </header>
            <dl className="staff-report__parties">
              <div><dt>Reported by</dt><dd>{report.reporter_handle ? "@" + report.reporter_handle : "Account unavailable"}</dd></div>
              <div><dt>About</dt><dd>{report.target_handle ? "@" + report.target_handle : "Account unavailable"}</dd></div>
              <div><dt>Received</dt><dd>{reportTime(report.created_at)}</dd></div>
            </dl>
            {report.content && <dl className="staff-report__parties">
              <div><dt>{contentLabel[report.content.kind]}</dt><dd><code>{report.content.id}</code></dd></div>
              {"contextId" in report.content && <div><dt>Conversation reference</dt>
                <dd><code>{report.content.contextId}</code></dd></div>}
              {"version" in report.content && <div><dt>Brief version</dt><dd>{report.content.version}</dd></div>}
            </dl>}
            <p className="staff-report__details">{report.details || "No additional details were supplied."}</p>
            {report.state !== "resolved" && <div className="staff-report__actions">
              <button type="button" className="staff-report__primary"
                disabled={loading || Boolean(busyID) || (pending !== null && !retrying)}
                onClick={() => { void update(report, nextState); }}>
                {busyID === report.report_id ? "Updating…" : retrying ? "Retry same update"
                  : report.state === "open" ? "Start review" : "Mark reviewed"}
              </button>
              {!retrying && report.state === "open" && <button type="button"
                disabled={loading || Boolean(busyID) || pending !== null}
                onClick={() => { void update(report, "resolved"); }}>
                Mark reviewed
              </button>}
            </div>}
          </article>;
        })}
      </section>}

    {hasMore && cursor && <button type="button" className="staff-reports__load-more"
      disabled={loading || pending !== null}
      onClick={() => { void load(filter, cursor, true); }}>
      {loading ? "Loading…" : "Load older reports"}
    </button>}
  </main>;
}
