import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type DealDeliverableState =
  | "not_started" | "submitted" | "replaced_pre_review" | "in_review"
  | "revision_requested" | "resubmitted" | "approved";

export type DealDeliverableSubmission = {
  version: number;
  url: string;
  request_id: string;
  submitted_at: string;
  submitted_by_me: boolean;
};

export type DealDeliverableReviewEvent = {
  version: number;
  event: "review_started" | "revision_requested" | "approved";
  feedback: string | null;
  occurred_at: string;
  by_me: boolean;
};

export type DealDeliverable = {
  deliverable_id: string;
  campaign_item_id: string;
  item_position: number;
  title: string;
  instructions: string | null;
  state: DealDeliverableState;
  current_version: number;
  workflow_open: boolean;
  reviewed_version: number | null;
  review_started_at: string | null;
  current_url: string | null;
  current_request_id: string | null;
  current_submitted_at: string | null;
  current_submitted_by_me: boolean;
  submission_history: DealDeliverableSubmission[];
  review_history: DealDeliverableReviewEvent[];
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_deal_deliverables" | "submit_deal_deliverable_link" | "begin_deal_deliverable_review" | "request_deal_deliverable_revision" | "approve_deal_deliverable"> & {
      list_deal_deliverables: {
        Args: { p_deal_id: string };
        Returns: DealDeliverable[];
      };
      submit_deal_deliverable_link: {
        Args: {
          p_deal_id: string;
          p_deliverable_id: string;
          p_expected_version: number;
          p_request_id: string;
          p_url: string;
        };
        Returns: Array<Pick<DealDeliverable, "deliverable_id" | "state" | "current_version">>;
      };
      begin_deal_deliverable_review: {
        Args: {
          p_deal_id: string;
          p_deliverable_id: string;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: Array<Pick<DealDeliverable, "deliverable_id" | "state" | "current_version">>;
      };
      request_deal_deliverable_revision: {
        Args: {
          p_deal_id: string;
          p_deliverable_id: string;
          p_expected_version: number;
          p_request_id: string;
          p_feedback: string;
        };
        Returns: Array<Pick<DealDeliverable, "deliverable_id" | "state" | "current_version">>;
      };
      approve_deal_deliverable: {
        Args: {
          p_deal_id: string;
          p_deliverable_id: string;
          p_expected_version: number;
          p_request_id: string;
        };
        Returns: Array<Pick<DealDeliverable, "deliverable_id" | "state" | "current_version">>;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const states = new Set<DealDeliverableState>([
  "not_started", "submitted", "replaced_pre_review", "in_review",
  "revision_requested", "resubmitted", "approved",
]);

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isTime(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function isSubmission(value: unknown): value is DealDeliverableSubmission {
  return isRecord(value) && Number.isInteger(value.version)
    && Number(value.version) > 0 && typeof value.url === "string"
    && normalizeHttpsLink(value.url) !== null
    && uuid.test(String(value.request_id)) && isTime(value.submitted_at)
    && typeof value.submitted_by_me === "boolean";
}

function isReviewEvent(value: unknown): value is DealDeliverableReviewEvent {
  return isRecord(value) && Number.isInteger(value.version)
    && Number(value.version) > 0
    && ["review_started", "revision_requested", "approved"].includes(String(value.event))
    && (value.feedback === null || typeof value.feedback === "string")
    && isTime(value.occurred_at) && typeof value.by_me === "boolean";
}

function isDeliverable(value: unknown): value is DealDeliverable {
  return isRecord(value) && uuid.test(String(value.deliverable_id))
    && uuid.test(String(value.campaign_item_id))
    && Number.isInteger(value.item_position) && Number(value.item_position) >= 1
    && typeof value.title === "string" && value.title.length >= 1
    && value.title.length <= 120
    && (value.instructions === null || (typeof value.instructions === "string"
      && value.instructions.length <= 2000))
    && states.has(value.state as DealDeliverableState)
    && Number.isInteger(value.current_version) && Number(value.current_version) >= 0
    && typeof value.workflow_open === "boolean"
    && (value.reviewed_version === null || (Number.isInteger(value.reviewed_version)
      && Number(value.reviewed_version) > 0
      && Number(value.reviewed_version) <= Number(value.current_version)))
    && (value.review_started_at === null || isTime(value.review_started_at))
    && (value.current_url === null || (typeof value.current_url === "string"
      && normalizeHttpsLink(value.current_url) !== null))
    && (value.current_request_id === null || uuid.test(String(value.current_request_id)))
    && (value.current_submitted_at === null || isTime(value.current_submitted_at))
    && typeof value.current_submitted_by_me === "boolean"
    && Array.isArray(value.submission_history)
    && value.submission_history.length <= 100
    && value.submission_history.every(isSubmission)
    && Array.isArray(value.review_history)
    && value.review_history.length <= 200
    && value.review_history.every(isReviewEvent);
}

export function normalizeHttpsLink(value: string): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (trimmed.length < 16 || trimmed.length > 2048) return null;
  try {
    const url = new URL(trimmed);
    if (url.protocol !== "https:" || !url.hostname || url.username || url.password) return null;
    const normalized = url.toString();
    return normalized.length <= 2048 ? normalized : null;
  } catch {
    return null;
  }
}

export async function listDealDeliverables(
  client: SupabaseClient<Database>, dealId: string,
): Promise<DealDeliverable[]> {
  if (!uuid.test(dealId)) throw new Error("Invalid deal ID.");
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_deal_deliverables", {
    p_deal_id: dealId.toLowerCase(),
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 50
      || data.some((item) => !isDeliverable(item))) {
    throw new Error("Deal deliverables were not confirmed by the server.");
  }
  return data;
}

async function mutate(
  client: SupabaseClient<Database>,
  functionName: "submit_deal_deliverable_link" | "begin_deal_deliverable_review"
    | "request_deal_deliverable_revision" | "approve_deal_deliverable",
  args: Record<string, string | number>,
  deliverableId: string,
  expectedState: DealDeliverableState | readonly DealDeliverableState[],
  expectedVersion: number,
  versionAdvances: boolean,
): Promise<Pick<DealDeliverable, "deliverable_id" | "state" | "current_version">> {
  if (!uuid.test(deliverableId) || !uuid.test(String(args.p_deal_id))
      || !uuid.test(String(args.p_request_id))
      || !Number.isInteger(expectedVersion) || expectedVersion < 0) {
    throw new Error("Invalid deliverable action.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc(functionName, args as never);
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1
      || !isRecord(data[0])
      || data[0].deliverable_id !== deliverableId.toLowerCase()
      || !(Array.isArray(expectedState)
        ? expectedState.includes(data[0].state as DealDeliverableState)
        : data[0].state === expectedState)
      || data[0].current_version !== expectedVersion + (versionAdvances ? 1 : 0)) {
    throw new Error("The deliverable action was not confirmed by the server.");
  }
  return data[0] as Pick<DealDeliverable, "deliverable_id" | "state" | "current_version">;
}

export function submitDealDeliverableLink(
  client: SupabaseClient<Database>,
  attempt: {
    dealId: string;
    deliverableId: string;
    expectedVersion: number;
    requestId: string;
    url: string;
  },
) {
  const url = normalizeHttpsLink(attempt.url);
  if (!url) throw new Error("Enter a valid HTTPS link.");
  return mutate(client, "submit_deal_deliverable_link", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_deliverable_id: attempt.deliverableId.toLowerCase(),
    p_expected_version: attempt.expectedVersion,
    p_request_id: attempt.requestId.toLowerCase(),
    p_url: url,
  }, attempt.deliverableId, attempt.expectedVersion === 0
    ? "submitted" : ["replaced_pre_review", "resubmitted"] as const,
  attempt.expectedVersion, true);
}

export function beginDealDeliverableReview(
  client: SupabaseClient<Database>,
  attempt: {
    dealId: string; deliverableId: string; expectedVersion: number; requestId: string;
  },
) {
  return mutate(client, "begin_deal_deliverable_review", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_deliverable_id: attempt.deliverableId.toLowerCase(),
    p_expected_version: attempt.expectedVersion,
    p_request_id: attempt.requestId.toLowerCase(),
  }, attempt.deliverableId, "in_review", attempt.expectedVersion, false);
}

export function requestDealDeliverableRevision(
  client: SupabaseClient<Database>,
  attempt: {
    dealId: string; deliverableId: string; expectedVersion: number;
    requestId: string; feedback: string;
  },
) {
  const feedback = attempt.feedback.trim();
  if (!feedback || feedback.length > 2000) throw new Error("Enter revision feedback.");
  return mutate(client, "request_deal_deliverable_revision", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_deliverable_id: attempt.deliverableId.toLowerCase(),
    p_expected_version: attempt.expectedVersion,
    p_request_id: attempt.requestId.toLowerCase(),
    p_feedback: feedback,
  }, attempt.deliverableId, "revision_requested", attempt.expectedVersion, false);
}

export function approveDealDeliverable(
  client: SupabaseClient<Database>,
  attempt: {
    dealId: string; deliverableId: string; expectedVersion: number; requestId: string;
  },
) {
  return mutate(client, "approve_deal_deliverable", {
    p_deal_id: attempt.dealId.toLowerCase(),
    p_deliverable_id: attempt.deliverableId.toLowerCase(),
    p_expected_version: attempt.expectedVersion,
    p_request_id: attempt.requestId.toLowerCase(),
  }, attempt.deliverableId, "approved", attempt.expectedVersion, false);
}
