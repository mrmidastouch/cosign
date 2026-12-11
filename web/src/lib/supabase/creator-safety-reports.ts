import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { ContentReportTarget } from "./content-safety-reports";

export const CREATOR_REPORT_STATES = ["open", "reviewing", "resolved"] as const;
export type CreatorReportState = typeof CREATOR_REPORT_STATES[number];
export type CreatorReportFilter = CreatorReportState | "all";
export type CreatorSafetyReport = {
  report_id: string;
  reporter_handle: string | null;
  target_handle: string | null;
  category: "harassment" | "spam" | "impersonation" | "unsafe_content" | "other";
  details: string;
  state: CreatorReportState;
  version: number;
  created_at: string;
  content?: ContentReportTarget;
};
export type ReportCursor = { created_at: string; report_id: string };
export type CreatorSafetyReportPage = {
  reports: CreatorSafetyReport[];
  hasMore: boolean;
  nextCursor: ReportCursor | null;
};
export type CreatorSafetyReportAttempt = {
  reportId: string;
  expectedVersion: number;
  nextState: "reviewing" | "resolved";
  requestId: string;
};
export type ReportOperation = "invalid" | "conflict" | "unavailable" | "retryable";

export class CreatorSafetyReportError extends Error {
  readonly operation: ReportOperation;

  constructor(operation: ReportOperation) {
    super(operation === "conflict"
      ? "This report changed in another review. Reload the queue before making another update."
      : operation === "unavailable"
        ? "The report review queue is unavailable to this account."
        : operation === "invalid"
          ? "This report update is invalid. Reload the queue and try again."
          : "Cosign could not confirm the update. Retry the same action to check its status.");
    this.name = "CreatorSafetyReportError";
    this.operation = operation;
  }
}

type ReportRow = {
  report_id: string;
  reporter_handle: string | null;
  target_handle: string | null;
  category: string;
  details: string;
  state: string;
  version: number;
  created_at: string;
};

type ReportDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "list_creator_safety_reports" | "transition_creator_safety_report"> & {
      list_creator_safety_reports: {
        Args: { p_state: CreatorReportFilter; p_before_at: string | null;
          p_before_id: string | null; p_limit: number };
        Returns: ReportRow[];
      };
      transition_creator_safety_report: {
        Args: { p_report_id: string; p_expected_version: number;
          p_next_state: "reviewing" | "resolved"; p_request_id: string };
        Returns: Array<{ state: CreatorReportState; version: number }>;
      };
    };
  };
};

function reportClient(client: SupabaseClient<Database>): SupabaseClient<ReportDatabase> {
  return client as unknown as SupabaseClient<ReportDatabase>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const categories = new Set(["harassment", "spam", "impersonation", "unsafe_content", "other"]);
const states = new Set<CreatorReportState>(CREATOR_REPORT_STATES);

function validTimestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function parseReport(value: unknown): CreatorSafetyReport {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new CreatorSafetyReportError("unavailable");
  }
  const row = value as Record<string, unknown>;
  if (typeof row.report_id !== "string" || !uuid.test(row.report_id)
      || (row.reporter_handle !== null && typeof row.reporter_handle !== "string")
      || (row.target_handle !== null && typeof row.target_handle !== "string")
      || typeof row.category !== "string" || !categories.has(row.category)
      || typeof row.details !== "string" || row.details.length > 2000
      || typeof row.state !== "string" || !states.has(row.state as CreatorReportState)
      || !Number.isSafeInteger(row.version) || (row.version as number) < 1
      || !validTimestamp(row.created_at)) {
    throw new CreatorSafetyReportError("unavailable");
  }
  return {
    report_id: row.report_id,
    reporter_handle: row.reporter_handle as string | null,
    target_handle: row.target_handle as string | null,
    category: row.category as CreatorSafetyReport["category"],
    details: row.details,
    state: row.state as CreatorReportState,
    version: row.version as number,
    created_at: row.created_at,
  };
}

function mapOperation(code?: string): ReportOperation {
  if (code === "22023") return "invalid";
  if (code === "40001") return "conflict";
  if (code === "42501") return "unavailable";
  return "retryable";
}

export async function listCreatorSafetyReports(
  client: SupabaseClient<Database>,
  filter: CreatorReportFilter,
  cursor: ReportCursor | null = null,
): Promise<CreatorSafetyReportPage> {
  if (!(filter === "all" || states.has(filter as CreatorReportState))
      || (cursor !== null && (!uuid.test(cursor.report_id) || !validTimestamp(cursor.created_at)))) {
    throw new CreatorSafetyReportError("invalid");
  }
  const { data, error } = await reportClient(client).rpc("list_creator_safety_reports", {
    p_state: filter,
    p_before_at: cursor?.created_at ?? null,
    p_before_id: cursor?.report_id ?? null,
    p_limit: 26,
  });
  if (error) throw new CreatorSafetyReportError(mapOperation(error.code));
  if (!Array.isArray(data) || data.length > 26) {
    throw new CreatorSafetyReportError("unavailable");
  }
  const parsed = data.map(parseReport);
  if (new Set(parsed.map((report) => report.report_id)).size !== parsed.length) {
    throw new CreatorSafetyReportError("unavailable");
  }
  const hasMore = parsed.length > 25;
  const reports = parsed.slice(0, 25);
  const last = reports.at(-1);
  return {
    reports,
    hasMore,
    nextCursor: last ? { created_at: last.created_at, report_id: last.report_id } : null,
  };
}

export async function listCreatorSafetyReportsWithContent(
  client: SupabaseClient<Database>, filter: CreatorReportFilter, cursor: ReportCursor | null = null,
): Promise<CreatorSafetyReportPage> {
  const page = await listCreatorSafetyReports(client, filter, cursor);
  if (page.reports.length === 0) return page;
  const reportIds = page.reports.map((report) => report.report_id);
  const { data, error } = await client.rpc("list_safety_report_content", { p_report_ids: reportIds });
  if (error?.code === "PGRST202") return page;
  if (error) throw new CreatorSafetyReportError(mapOperation(error.code));
  if (!Array.isArray(data) || data.length > reportIds.length) throw new CreatorSafetyReportError("unavailable");
  const content = new Map<string, ContentReportTarget>();
  for (const row of data) {
    if (!reportIds.includes(row.report_id) || content.has(row.report_id) || !uuid.test(row.content_id)) {
      throw new CreatorSafetyReportError("unavailable");
    }
    const { content_kind: kind, content_id: id, context_id: contextId, content_version: version } = row;
    if (kind === "profile" && contextId === null && version === null) {
      content.set(row.report_id, { kind, id });
    } else if (kind === "campaign" && contextId === null && typeof version === "number"
        && Number.isInteger(version) && version > 0) {
      content.set(row.report_id, { kind, id, version });
    } else if ((kind === "deal_message" || kind === "campaign_message" || kind === "friend_message")
        && version === null && contextId !== null && uuid.test(contextId)) {
      content.set(row.report_id, { kind, id, contextId });
    } else throw new CreatorSafetyReportError("unavailable");
  }
  return { ...page, reports: page.reports.map((report) => ({ ...report, content: content.get(report.report_id) })) };
}

export async function transitionCreatorSafetyReport(
  client: SupabaseClient<Database>,
  attempt: CreatorSafetyReportAttempt,
): Promise<{ state: CreatorReportState; version: number }> {
  if (!uuid.test(attempt.reportId) || !uuid.test(attempt.requestId)
      || !Number.isSafeInteger(attempt.expectedVersion) || attempt.expectedVersion < 1
      || !(attempt.nextState === "reviewing" || attempt.nextState === "resolved")) {
    throw new CreatorSafetyReportError("invalid");
  }
  const { data, error } = await reportClient(client).rpc("transition_creator_safety_report", {
    p_report_id: attempt.reportId,
    p_expected_version: attempt.expectedVersion,
    p_next_state: attempt.nextState,
    p_request_id: attempt.requestId,
  });
  if (error) throw new CreatorSafetyReportError(mapOperation(error.code));
  if (!Array.isArray(data) || data.length !== 1 || !data[0]
      || !states.has(data[0].state)
      || !Number.isSafeInteger(data[0].version)
      || data[0].version < attempt.expectedVersion + 1) {
    throw new CreatorSafetyReportError("retryable");
  }
  return data[0];
}
