import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type AccountDeletionReviewStatus = "confirmed_pending_review" | "scheduled" | "processing";
export type AccountDeletionReviewRequest = {
  request_id: string;
  status: AccountDeletionReviewStatus;
  requested_at: string;
  confirmed_at: string;
  cancellation_deadline_at: string | null;
  workspace_ownership_transfer_count: number;
  active_deal_count: number;
  unresolved_payment_count: number;
  open_safety_case_count: number;
  connected_social_account_count: number;
  unresolved_support_ticket_count: number;
  open_wallet_withdrawal_count: number;
  eligible: boolean;
};
export type AccountDeletionReviewCursor = { confirmed_at: string; request_id: string };
export type AccountDeletionReviewPage = {
  requests: AccountDeletionReviewRequest[];
  hasMore: boolean;
  nextCursor: AccountDeletionReviewCursor | null;
};

type ReviewDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_account_deletion_review_queue"> & {
      list_account_deletion_review_queue: {
        Args: { p_before_at: string | null; p_before_id: string | null; p_limit: number };
        Returns: AccountDeletionReviewRequest[];
      };
    };
  };
};

export class AccountDeletionReviewError extends Error {
  readonly operation: "denied" | "invalid" | "retryable";

  constructor(operation: "denied" | "invalid" | "retryable") {
    super("The account deletion review queue is unavailable to this staff account.");
    this.name = "AccountDeletionReviewError";
    this.operation = operation;
  }
}

function reviewClient(client: SupabaseClient<Database>): SupabaseClient<ReviewDatabase> {
  return client as unknown as SupabaseClient<ReviewDatabase>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function timestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function parseRequest(value: unknown): AccountDeletionReviewRequest {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new AccountDeletionReviewError("invalid");
  }
  const row = value as Record<string, unknown>;
  const countKeys = [
    "workspace_ownership_transfer_count", "active_deal_count", "unresolved_payment_count",
    "open_safety_case_count", "connected_social_account_count",
    "unresolved_support_ticket_count", "open_wallet_withdrawal_count",
  ] as const;
  if (typeof row.request_id !== "string" || !uuid.test(row.request_id)
      || !["confirmed_pending_review", "scheduled", "processing"].includes(String(row.status))
      || !timestamp(row.requested_at) || !timestamp(row.confirmed_at)
      || !(row.cancellation_deadline_at === null || timestamp(row.cancellation_deadline_at))
      || countKeys.some((key) => !Number.isSafeInteger(row[key]) || (row[key] as number) < 0)
      || typeof row.eligible !== "boolean") {
    throw new AccountDeletionReviewError("invalid");
  }
  return {
    request_id: row.request_id as string,
    status: row.status as AccountDeletionReviewStatus,
    requested_at: row.requested_at as string,
    confirmed_at: row.confirmed_at as string,
    cancellation_deadline_at: row.cancellation_deadline_at as string | null,
    workspace_ownership_transfer_count: row.workspace_ownership_transfer_count as number,
    active_deal_count: row.active_deal_count as number,
    unresolved_payment_count: row.unresolved_payment_count as number,
    open_safety_case_count: row.open_safety_case_count as number,
    connected_social_account_count: row.connected_social_account_count as number,
    unresolved_support_ticket_count: row.unresolved_support_ticket_count as number,
    open_wallet_withdrawal_count: row.open_wallet_withdrawal_count as number,
    eligible: row.eligible,
  };
}

export async function listAccountDeletionReviewQueue(
  client: SupabaseClient<Database>,
  cursor: AccountDeletionReviewCursor | null = null,
): Promise<AccountDeletionReviewPage> {
  if (cursor && (!uuid.test(cursor.request_id) || !timestamp(cursor.confirmed_at))) {
    throw new AccountDeletionReviewError("invalid");
  }
  const { data, error } = await reviewClient(client).rpc("list_account_deletion_review_queue", {
    p_before_at: cursor?.confirmed_at ?? null,
    p_before_id: cursor?.request_id ?? null,
    p_limit: 26,
  });
  if (error) {
    throw new AccountDeletionReviewError(error.code === "42501" ? "denied"
      : error.code === "22023" ? "invalid" : "retryable");
  }
  if (!Array.isArray(data) || data.length > 26) throw new AccountDeletionReviewError("invalid");
  const allRequests = data.map(parseRequest);
  if (new Set(allRequests.map((request) => request.request_id)).size !== allRequests.length) {
    throw new AccountDeletionReviewError("invalid");
  }
  const requests = allRequests.slice(0, 25);
  const last = requests.at(-1);
  return {
    requests,
    hasMore: allRequests.length > 25,
    nextCursor: allRequests.length > 25 && last
      ? { confirmed_at: last.confirmed_at, request_id: last.request_id }
      : null,
  };
}
