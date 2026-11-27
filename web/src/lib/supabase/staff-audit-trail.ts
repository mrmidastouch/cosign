import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type StaffAuditEvent = {
  event_id: string;
  occurred_at: string;
  actor_user_id: string | null;
  action: string;
  subject_type: string;
  subject_id: string;
  request_id: string | null;
};

export type StaffAuditPage = {
  events: StaffAuditEvent[];
  hasMore: boolean;
  nextBeforeId: string | null;
};

type AuditDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "list_staff_audit_events" | "can_read_staff_audit_events"> & {
      can_read_staff_audit_events: {
        Args: Record<never, never>;
        Returns: boolean;
      };
      list_staff_audit_events: {
        Args: {
          p_before_id: string | null;
          p_action: string | null;
          p_subject_type: string | null;
          p_limit: number;
        };
        Returns: StaffAuditEvent[];
      };
    };
  };
};

function auditClient(client: SupabaseClient<Database>): SupabaseClient<AuditDatabase> {
  return client as unknown as SupabaseClient<AuditDatabase>;
}

export class StaffAuditTrailError extends Error {
  readonly operation: "denied" | "invalid" | "retryable";

  constructor(operation: "denied" | "invalid" | "retryable") {
    super(operation === "invalid"
      ? "Use a valid event action, subject type, or page cursor."
      : "The audit trail is unavailable to this staff account.");
    this.name = "StaffAuditTrailError";
    this.operation = operation;
  }
}

const opaqueId = /^[1-9][0-9]{0,18}$/;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const eventFilter = /^[a-z0-9_:-]{1,80}$/;
const maxBigint = BigInt("9223372036854775807");

function validCursor(value: string | null): boolean {
  if (value === null) return true;
  if (!opaqueId.test(value)) return false;
  return BigInt(value) <= maxBigint;
}

function parseEvent(value: unknown): StaffAuditEvent {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new StaffAuditTrailError("retryable");
  }
  const row = value as Record<string, unknown>;
  if (!(typeof row.event_id === "string" && validCursor(row.event_id)
    && typeof row.occurred_at === "string" && Number.isFinite(Date.parse(row.occurred_at))
    && (row.actor_user_id === null || (typeof row.actor_user_id === "string" && uuid.test(row.actor_user_id)))
    && typeof row.action === "string" && eventFilter.test(row.action)
    && typeof row.subject_type === "string" && eventFilter.test(row.subject_type)
    && typeof row.subject_id === "string" && uuid.test(row.subject_id)
    && (row.request_id === null || (typeof row.request_id === "string" && uuid.test(row.request_id))))) {
    throw new StaffAuditTrailError("retryable");
  }
  return {
    event_id: row.event_id as string,
    occurred_at: row.occurred_at as string,
    actor_user_id: row.actor_user_id as string | null,
    action: row.action as string,
    subject_type: row.subject_type as string,
    subject_id: row.subject_id as string,
    request_id: row.request_id as string | null,
  };
}

export async function listStaffAuditEvents(
  client: SupabaseClient<Database>,
  input: {
    beforeId: string | null;
    action: string | null;
    subjectType: string | null;
  },
): Promise<StaffAuditPage> {
  if (!validCursor(input.beforeId)
      || (input.action !== null && !eventFilter.test(input.action))
      || (input.subjectType !== null && !eventFilter.test(input.subjectType))) {
    throw new StaffAuditTrailError("invalid");
  }

  const { data, error } = await auditClient(client).rpc("list_staff_audit_events", {
    p_before_id: input.beforeId,
    p_action: input.action,
    p_subject_type: input.subjectType,
    p_limit: 26,
  });
  if (error) {
    throw new StaffAuditTrailError(error.code === "42501"
      ? "denied"
      : error.code === "22023" ? "invalid" : "retryable");
  }
  if (!Array.isArray(data) || data.length > 26) {
    throw new StaffAuditTrailError("retryable");
  }

  const events = data.map(parseEvent);
  if (new Set(events.map((event) => event.event_id)).size !== events.length) {
    throw new StaffAuditTrailError("retryable");
  }
  const page = events.slice(0, 25);
  return {
    events: page,
    hasMore: data.length > 25,
    nextBeforeId: page.at(-1)?.event_id ?? null,
  };
}

export async function canReadStaffAuditEvents(client: SupabaseClient<Database>): Promise<boolean | null> {
  const { data, error } = await auditClient(client).rpc("can_read_staff_audit_events");
  if (error?.code === "PGRST202" || error?.code === "42883") return null;
  if (error?.code === "42501") return false;
  if (error || typeof data !== "boolean") throw new StaffAuditTrailError("retryable");
  return data;
}
