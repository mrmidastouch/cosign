import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export const SUPPORT_CATEGORIES = [
  { value: "account", label: "Account access" },
  { value: "technical", label: "Technical issue" },
  { value: "campaign", label: "Campaign" },
  { value: "deal_payment", label: "Deal or payment" },
  { value: "other", label: "Other" },
] as const;
export type SupportCategory = typeof SUPPORT_CATEGORIES[number]["value"];
export type SupportStatus = "open" | "awaiting_support" | "awaiting_user" | "resolved";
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
      "create_support_ticket" | "list_my_support_tickets" | "list_support_tickets"
      | "list_support_ticket_messages" | "reply_to_support_ticket" | "transition_support_ticket"> & {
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
    };
  };
};

function rpcClient(client: SupabaseClient<Database>): SupabaseClient<SupportDatabase> {
  return client as unknown as SupabaseClient<SupportDatabase>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const categoryValues = new Set<string>(SUPPORT_CATEGORIES.map(({ value }) => value));
const statusValues = new Set<SupportStatus>(["open", "awaiting_support", "awaiting_user", "resolved"]);

function timestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function operation(code?: string): SupportErrorOperation {
  if (code === "22023" || code === "23505") return "invalid";
  if (code === "40001") return "conflict";
  if (code === "42501") return "unavailable";
  return "retryable";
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
