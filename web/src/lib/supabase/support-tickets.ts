import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export const SUPPORT_CATEGORIES = [
  { value: "account", label: "Account access" },
  { value: "technical", label: "Technical issue" },
  { value: "campaign", label: "Campaign" },
  { value: "deal_payment", label: "Deal or payment" },
  { value: "moderation_appeal", label: "Moderation appeal" },
  { value: "other", label: "Other" },
] as const;
export type SupportCategory = typeof SUPPORT_CATEGORIES[number]["value"];
export type SupportStatus = "open" | "awaiting_support" | "awaiting_user" | "resolved";
export type SupportOwnerReviewState = "none" | "requested" | "reviewed";
export type SupportOwnerReviewAttempt = {
  ticketId: string;
  expectedVersion: number;
  nextState: Exclude<SupportOwnerReviewState, "none">;
  requestId: string;
};
export type SupportTicket = {
  ticket_id: string;
  category: SupportCategory;
  subject: string;
  status: SupportStatus;
  version: number;
  created_at: string;
  updated_at: string;
};
export type SupportTicketCursor = { updated_at: string; ticket_id: string };
export type SupportMessage = {
  message_id: string;
  author_role: "requester" | "staff";
  body: string;
  created_at: string;
};
export type SupportTicketAssignment = {
  ticket_id: string;
  assignee_user_id: string;
  assignee_email: string;
};
export type SupportMessageCursor = { created_at: string; message_id: string };
export type SupportPage<T, C> = { items: T[]; hasMore: boolean; nextCursor: C | null };
export type SupportErrorOperation = "invalid" | "conflict" | "unavailable" | "retryable";

export class SupportTicketError extends Error {
  readonly operation: SupportErrorOperation;
  constructor(operation: SupportErrorOperation) {
    super(operation === "conflict"
      ? "This support case changed in another session. Refresh it before replying."
      : operation === "unavailable"
        ? "Support is unavailable to this account."
        : operation === "invalid"
          ? "Review the support details and try again."
          : "Cosign could not confirm that action. Retry the same action to check its status.");
    this.name = "SupportTicketError";
    this.operation = operation;
  }
}

type TicketRow = SupportTicket;
type StaffTicketRow = SupportTicket & {
  requester_handle: string | null;
  client_version: string;
};
type MessageRow = SupportMessage;
type SupportDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "create_support_ticket" | "get_my_support_ticket" | "list_my_support_tickets" | "list_support_tickets"
      | "list_support_ticket_messages" | "reply_to_support_ticket" | "transition_support_ticket"
      | "assign_support_ticket" | "list_support_ticket_assignments"> & {
      create_support_ticket: {
        Args: { p_request_id: string; p_category: SupportCategory;
          p_subject: string; p_message: string; p_client_version: string };
        Returns: Array<{ ticket_id: string; status: SupportStatus;
          version: number; created_at: string }>;
      };
      list_my_support_tickets: {
        Args: { p_before_at: string | null; p_before_id: string | null; p_limit: number };
        Returns: TicketRow[];
      };
      get_my_support_ticket: {
        Args: { p_ticket_id: string };
        Returns: TicketRow[];
      };
      list_support_tickets: {
        Args: { p_status: SupportStatus | "all"; p_before_at: string | null;
          p_before_id: string | null; p_limit: number };
        Returns: StaffTicketRow[];
      };
      list_support_ticket_messages: {
        Args: { p_ticket_id: string; p_before_at: string | null;
          p_before_id: string | null; p_limit: number };
        Returns: MessageRow[];
      };
      reply_to_support_ticket: {
        Args: { p_ticket_id: string; p_expected_version: number;
          p_message: string; p_request_id: string };
        Returns: Array<{ status: SupportStatus; version: number; updated_at: string }>;
      };
      transition_support_ticket: {
        Args: { p_ticket_id: string; p_expected_version: number;
          p_next_status: "awaiting_user" | "resolved"; p_request_id: string };
        Returns: Array<{ status: SupportStatus; version: number; updated_at: string }>;
      };
      assign_support_ticket: {
        Args: { p_ticket_id: string; p_assignee_user_id: string | null; p_request_id: string };
        Returns: Array<{ ticket_id: string; assignee_user_id: string | null }>;
      };
      list_support_ticket_assignments: {
        Args: { p_ticket_ids: string[] };
        Returns: SupportTicketAssignment[];
      };
      list_support_ticket_owner_review_states: {
        Args: { p_ticket_ids: string[] };
        Returns: { ticket_id: string; owner_review_state: SupportOwnerReviewState; version: number; updated_at: string }[];
      };
      transition_support_ticket_owner_review: {
        Args: { p_ticket_id: string; p_expected_version: number; p_next_state: string; p_request_id: string };
        Returns: { status: SupportStatus; owner_review_state: SupportOwnerReviewState; version: number; updated_at: string }[];
      };
    };
  };
};

function rpcClient(client: SupabaseClient<Database>): SupabaseClient<SupportDatabase> {
  return client as unknown as SupabaseClient<SupportDatabase>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const categoryValues = new Set<string>(SUPPORT_CATEGORIES.map(({ value }) => value));
const statusValues = new Set<SupportStatus>(["open", "awaiting_support", "awaiting_user", "resolved"]);
const reviewStates = new Set<SupportOwnerReviewState>(["none", "requested", "reviewed"]);

function timestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function operation(code?: string): SupportErrorOperation {
  if (code === "22023" || code === "23505") return "invalid";
  if (code === "40001") return "conflict";
  if (code === "42501") return "unavailable";
  return "retryable";
}

export async function getSupportTicketOwnerReview(client: SupabaseClient<Database>, ticketId: string) {
  if (!uuid.test(ticketId)) throw new SupportTicketError("invalid");
  const id = ticketId.toLowerCase();
  const { data, error } = await rpcClient(client).rpc("list_support_ticket_owner_review_states", {
    p_ticket_ids: [id],
  });
  if (error?.code === "PGRST202") return null;
  if (error) throw new SupportTicketError(operation(error.code));
  const row = data?.[0];
  if (!Array.isArray(data) || data.length !== 1 || !row || row.ticket_id !== id || !reviewStates.has(row.owner_review_state)
      || !Number.isSafeInteger(row.version) || row.version < 1 || !timestamp(row.updated_at)) {
    throw new SupportTicketError("retryable");
  }
  return row;
}

export async function transitionSupportTicketOwnerReview(
  client: SupabaseClient<Database>, attempt: SupportOwnerReviewAttempt,
) {
  if (!uuid.test(attempt.ticketId) || !uuid.test(attempt.requestId)
      || !Number.isSafeInteger(attempt.expectedVersion) || attempt.expectedVersion < 1
      || (attempt.nextState !== "requested" && attempt.nextState !== "reviewed")) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("transition_support_ticket_owner_review", {
    p_ticket_id: attempt.ticketId.toLowerCase(),
    p_expected_version: attempt.expectedVersion,
    p_next_state: attempt.nextState,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw new SupportTicketError(operation(error.code));
  const row = data?.[0];
  const minVersion = attempt.nextState === "reviewed" ? attempt.expectedVersion + 1 : attempt.expectedVersion;
  if (!Array.isArray(data) || data.length !== 1 || !row || row.owner_review_state !== attempt.nextState
      || !statusValues.has(row.status) || !Number.isSafeInteger(row.version)
      || row.version < minVersion || row.version > attempt.expectedVersion + 1
      || !timestamp(row.updated_at)) {
    throw new SupportTicketError("retryable");
  }
  return row;
}

function parseTicket(value: unknown, staff = false): SupportTicket & { requester_handle?: string | null } {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new SupportTicketError("unavailable");
  }
  const row = value as Record<string, unknown>;
  if (typeof row.ticket_id !== "string" || !uuid.test(row.ticket_id)
      || typeof row.category !== "string" || !categoryValues.has(row.category)
      || typeof row.subject !== "string" || row.subject.length < 5 || row.subject.length > 140
      || typeof row.status !== "string" || !statusValues.has(row.status as SupportStatus)
      || !Number.isSafeInteger(row.version) || (row.version as number) < 1
      || !timestamp(row.created_at) || !timestamp(row.updated_at)
      || (staff && (row.requester_handle !== null && typeof row.requester_handle !== "string"))
      || (staff && (typeof row.client_version !== "string"
        || row.client_version.length < 1 || row.client_version.length > 64))) {
    throw new SupportTicketError("unavailable");
  }
  return {
    ticket_id: row.ticket_id,
    category: row.category as SupportCategory,
    subject: row.subject,
    status: row.status as SupportStatus,
    version: row.version as number,
    created_at: row.created_at,
    updated_at: row.updated_at,
    ...(staff ? {
      requester_handle: row.requester_handle as string | null,
      client_version: row.client_version as string,
    } : {}),
  };
}

function parseMessage(value: unknown): SupportMessage {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new SupportTicketError("unavailable");
  }
  const row = value as Record<string, unknown>;
  if (typeof row.message_id !== "string" || !uuid.test(row.message_id)
      || (row.author_role !== "requester" && row.author_role !== "staff")
      || typeof row.body !== "string" || row.body.length > 4000
      || !timestamp(row.created_at)) {
    throw new SupportTicketError("unavailable");
  }
  return {
    message_id: row.message_id,
    author_role: row.author_role,
    body: row.body,
    created_at: row.created_at,
  };
}

function unique<T extends { ticket_id: string }>(items: T[]) {
  if (new Set(items.map((item) => item.ticket_id)).size !== items.length) {
    throw new SupportTicketError("unavailable");
  }
}
function uniqueMessages(items: SupportMessage[]) {
  if (new Set(items.map((item) => item.message_id)).size !== items.length) {
    throw new SupportTicketError("unavailable");
  }
}

export async function createSupportTicket(
  client: SupabaseClient<Database>,
  input: {
    requestId: string; category: SupportCategory; subject: string;
    message: string; clientVersion: string;
  },
): Promise<{ ticketId: string; status: SupportStatus; version: number; createdAt: string }> {
  if (!input || typeof input.requestId !== "string"
      || typeof input.category !== "string"
      || typeof input.subject !== "string"
      || typeof input.message !== "string"
      || typeof input.clientVersion !== "string") {
    throw new SupportTicketError("invalid");
  }
  const subject = input.subject.trim();
  const message = input.message.trim();
  const clientVersion = input.clientVersion.trim();
  if (!uuid.test(input.requestId) || !categoryValues.has(input.category)
      || subject.length < 5 || subject.length > 140
      || message.length < 10 || message.length > 4000
      || clientVersion.length < 1 || clientVersion.length > 64) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("create_support_ticket", {
    p_request_id: input.requestId,
    p_category: input.category,
    p_subject: subject,
    p_message: message,
    p_client_version: clientVersion,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length !== 1 || !data[0]
      || !uuid.test(data[0].ticket_id) || !statusValues.has(data[0].status)
      || !Number.isSafeInteger(data[0].version) || data[0].version < 1
      || !timestamp(data[0].created_at)) {
    throw new SupportTicketError("retryable");
  }
  return {
    ticketId: data[0].ticket_id,
    status: data[0].status,
    version: data[0].version,
    createdAt: data[0].created_at,
  };
}

export async function listMySupportTickets(
  client: SupabaseClient<Database>,
  cursor: SupportTicketCursor | null = null,
): Promise<SupportPage<SupportTicket, SupportTicketCursor>> {
  if (cursor && (!uuid.test(cursor.ticket_id) || !timestamp(cursor.updated_at))) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("list_my_support_tickets", {
    p_before_at: cursor?.updated_at ?? null,
    p_before_id: cursor?.ticket_id ?? null,
    p_limit: 26,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length > 26) throw new SupportTicketError("unavailable");
  const parsed = data.map((row) => parseTicket(row));
  unique(parsed);
  const items = parsed.slice(0, 25);
  const last = items.at(-1);
  return {
    items,
    hasMore: parsed.length > 25,
    nextCursor: last ? { updated_at: last.updated_at, ticket_id: last.ticket_id } : null,
  };
}

export async function getMySupportTicket(
  client: SupabaseClient<Database>,
  ticketId: string,
): Promise<SupportTicket | null> {
  if (!uuid.test(ticketId)) throw new SupportTicketError("invalid");
  const { data, error } = await rpcClient(client).rpc("get_my_support_ticket", { p_ticket_id: ticketId });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length > 1) throw new SupportTicketError("unavailable");
  if (data.length === 0) return null;
  const ticket = parseTicket(data[0]);
  if (ticket.ticket_id.toLowerCase() !== ticketId.toLowerCase()) throw new SupportTicketError("unavailable");
  return ticket;
}

export async function listSupportTickets(
  client: SupabaseClient<Database>,
  filter: SupportStatus | "all",
  cursor: SupportTicketCursor | null = null,
): Promise<SupportPage<StaffTicketRow, SupportTicketCursor>> {
  if (!(filter === "all" || statusValues.has(filter))
      || (cursor && (!uuid.test(cursor.ticket_id) || !timestamp(cursor.updated_at)))) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("list_support_tickets", {
    p_status: filter,
    p_before_at: cursor?.updated_at ?? null,
    p_before_id: cursor?.ticket_id ?? null,
    p_limit: 26,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length > 26) throw new SupportTicketError("unavailable");
  const parsed = data.map((row) => parseTicket(row, true) as StaffTicketRow);
  unique(parsed);
  const items = parsed.slice(0, 25);
  const last = items.at(-1);
  return {
    items,
    hasMore: parsed.length > 25,
    nextCursor: last ? { updated_at: last.updated_at, ticket_id: last.ticket_id } : null,
  };
}

export async function listSupportTicketMessages(
  client: SupabaseClient<Database>,
  ticketId: string,
  cursor: SupportMessageCursor | null = null,
): Promise<SupportPage<SupportMessage, SupportMessageCursor>> {
  if (!uuid.test(ticketId)
      || (cursor && (!uuid.test(cursor.message_id) || !timestamp(cursor.created_at)))) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("list_support_ticket_messages", {
    p_ticket_id: ticketId,
    p_before_at: cursor?.created_at ?? null,
    p_before_id: cursor?.message_id ?? null,
    p_limit: 26,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length > 26) throw new SupportTicketError("unavailable");
  const parsed = data.map(parseMessage);
  uniqueMessages(parsed);
  const descendingItems = parsed.slice(0, 25);
  const last = descendingItems.at(-1);
  return {
    items: descendingItems.reverse(),
    hasMore: parsed.length > 25,
    nextCursor: last ? { created_at: last.created_at, message_id: last.message_id } : null,
  };
}

export async function replyToSupportTicket(
  client: SupabaseClient<Database>,
  input: { ticketId: string; expectedVersion: number; message: string; requestId: string },
): Promise<{ status: SupportStatus; version: number; updated_at: string }> {
  const message = input.message.trim();
  if (!uuid.test(input.ticketId) || !uuid.test(input.requestId)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 1
      || message.length < 1 || message.length > 4000) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("reply_to_support_ticket", {
    p_ticket_id: input.ticketId,
    p_expected_version: input.expectedVersion,
    p_message: message,
    p_request_id: input.requestId,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length !== 1 || !data[0]
      || !statusValues.has(data[0].status)
      || !Number.isSafeInteger(data[0].version) || data[0].version <= input.expectedVersion
      || !timestamp(data[0].updated_at)) {
    throw new SupportTicketError("retryable");
  }
  return data[0];
}

export async function transitionSupportTicket(
  client: SupabaseClient<Database>,
  input: {
    ticketId: string; expectedVersion: number;
    nextStatus: "awaiting_user" | "resolved"; requestId: string;
  },
): Promise<{ status: SupportStatus; version: number; updated_at: string }> {
  if (!uuid.test(input.ticketId) || !uuid.test(input.requestId)
      || !Number.isSafeInteger(input.expectedVersion) || input.expectedVersion < 1
      || !(input.nextStatus === "awaiting_user" || input.nextStatus === "resolved")) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("transition_support_ticket", {
    p_ticket_id: input.ticketId,
    p_expected_version: input.expectedVersion,
    p_next_status: input.nextStatus,
    p_request_id: input.requestId,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length !== 1 || !data[0]
      || !statusValues.has(data[0].status)
      || !Number.isSafeInteger(data[0].version) || data[0].version <= input.expectedVersion
      || !timestamp(data[0].updated_at)) {
    throw new SupportTicketError("retryable");
  }
  return data[0];
}

export async function listSupportTicketAssignments(
  client: SupabaseClient<Database>, ticketIds: string[],
): Promise<SupportTicketAssignment[]> {
  const requested = [...new Set(ticketIds)];
  if (requested.length > 100 || requested.some((id) => !uuid.test(id))) {
    throw new SupportTicketError("invalid");
  }
  if (requested.length === 0) return [];
  const { data, error } = await rpcClient(client).rpc("list_support_ticket_assignments", {
    p_ticket_ids: requested,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length > requested.length) throw new SupportTicketError("unavailable");
  const parsed = data.map((value) => {
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      throw new SupportTicketError("unavailable");
    }
    const row = value as Record<string, unknown>;
    if (typeof row.ticket_id !== "string" || !uuid.test(row.ticket_id)
        || !requested.includes(row.ticket_id)
        || typeof row.assignee_user_id !== "string" || !uuid.test(row.assignee_user_id)
        || typeof row.assignee_email !== "string" || row.assignee_email.length > 320
        || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(row.assignee_email)) {
      throw new SupportTicketError("unavailable");
    }
    return {
      ticket_id: row.ticket_id,
      assignee_user_id: row.assignee_user_id,
      assignee_email: row.assignee_email,
    };
  });
  unique(parsed);
  return parsed;
}

export async function assignSupportTicket(
  client: SupabaseClient<Database>, input: {
    ticketId: string; assigneeUserId: string | null; requestId: string;
  },
): Promise<{ ticket_id: string; assignee_user_id: string | null }> {
  if (!uuid.test(input.ticketId) || !uuid.test(input.requestId)
      || (input.assigneeUserId !== null && !uuid.test(input.assigneeUserId))) {
    throw new SupportTicketError("invalid");
  }
  const { data, error } = await rpcClient(client).rpc("assign_support_ticket", {
    p_ticket_id: input.ticketId,
    p_assignee_user_id: input.assigneeUserId,
    p_request_id: input.requestId,
  });
  if (error) throw new SupportTicketError(operation(error.code));
  if (!Array.isArray(data) || data.length !== 1 || data[0]?.ticket_id !== input.ticketId
      || data[0]?.assignee_user_id !== input.assigneeUserId) {
    throw new SupportTicketError("retryable");
  }
  return { ticket_id: input.ticketId, assignee_user_id: input.assigneeUserId };
}
