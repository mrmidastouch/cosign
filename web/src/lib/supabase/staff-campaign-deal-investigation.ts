import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const applicationStates = ["submitted", "under_review", "accepted", "passed", "withdrawn_by_creator", "campaign_closed"] as const;
const deliverableStates = ["not_started", "submitted", "replaced_pre_review", "in_review", "revision_requested", "resubmitted", "approved"] as const;
const dealStages = ["accepted_or_outreach", "contract_pending", "signed_pre_start", "in_progress", "creator_marked_complete", "brand_dispute", "approved", "payment_due", "payment_in_progress", "completed", "read_only_archive"] as const;
const contractStates = ["draft_generated", "brand_review", "sent", "creator_review", "negotiating", "superseded", "signed", "withdrawn_pre_start", "voided", "completed_archive"] as const;
const fundingStatuses = ["not_received", "received", "cleared", "returned"] as const;
const submissionStatuses = ["not_reported", "brand_reported_sent", "brand_reported_cancelled"] as const;

type PaymentSummary = {
  total: number;
  funding_status_counts: Record<(typeof fundingStatuses)[number], number>;
  submission_status_counts: Record<(typeof submissionStatuses)[number], number>;
};

export type StaffCampaignDealInvestigation =
  | { entity_type: "campaign"; entity_id: string; found: false }
  | {
      entity_type: "campaign";
      entity_id: string;
      found: true;
      campaign_type: "tiktok_shop" | "ugc" | "meta_ads";
      visibility: "public" | "invite_only";
      state: "draft" | "pending_checks" | "published" | "paused" | "filled_or_closed" | "archived" | "removed";
      application_intake: "open" | "paused" | "closed";
      published_version: number | null;
      created_at: string;
      updated_at: string;
      applications: Record<(typeof applicationStates)[number], number>;
      deal_count: number;
    }
  | { entity_type: "deal"; entity_id: string; found: false }
  | {
      entity_type: "deal";
      entity_id: string;
      found: true;
      campaign_id: string;
      campaign_type: "tiktok_shop" | "ugc" | "meta_ads";
      stage: (typeof dealStages)[number];
      accepted_at: string;
      created_at: string;
      updated_at: string;
      contract_version: number;
      contract_state: (typeof contractStates)[number];
      deliverables: { total: number } & Record<(typeof deliverableStates)[number], number>;
      payment: PaymentSummary | null;
    };

type InvestigationDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_staff_campaign_deal_investigation"> & {
      get_staff_campaign_deal_investigation: {
        Args: { p_entity_type: "campaign" | "deal"; p_entity_id: string };
        Returns: Json;
      };
    };
  };
};

function investigationClient(client: SupabaseClient<Database>): SupabaseClient<InvestigationDatabase> {
  return client as unknown as SupabaseClient<InvestigationDatabase>;
}

export class StaffCampaignDealInvestigationError extends Error {
  readonly operation: "denied" | "invalid" | "retryable";

  constructor(operation: "denied" | "invalid" | "retryable") {
    super(operation === "invalid"
      ? "Choose a campaign or deal and enter its exact ID."
      : "Campaign and deal investigation is unavailable to this staff account.");
    this.name = "StaffCampaignDealInvestigationError";
    this.operation = operation;
  }
}

function record(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

function enumValue<const T extends readonly string[]>(value: unknown, values: T): value is T[number] {
  return typeof value === "string" && (values as readonly string[]).includes(value);
}

function count(value: unknown): value is number {
  return Number.isSafeInteger(value) && typeof value === "number" && value >= 0;
}

function timestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function parseCounts<const T extends readonly string[]>(value: unknown, keys: T): Record<T[number], number> | null {
  if (!record(value)) return null;
  const counts = {} as Record<T[number], number>;
  for (const key of keys) {
    if (!count(value[key])) return null;
    counts[key as T[number]] = value[key] as number;
  }
  return Object.keys(value).length === keys.length ? counts : null;
}

function parseInvestigation(value: unknown): StaffCampaignDealInvestigation | null {
  if (!record(value) || typeof value.entity_id !== "string" || !uuid.test(value.entity_id)
      || typeof value.found !== "boolean"
      || (value.entity_type !== "campaign" && value.entity_type !== "deal")) return null;
  if (!value.found) {
    return Object.keys(value).length === 3
      ? { entity_type: value.entity_type, entity_id: value.entity_id, found: false }
      : null;
  }

  if (value.entity_type === "campaign") {
    const applications = parseCounts(value.applications, applicationStates);
    if (!enumValue(value.campaign_type, ["tiktok_shop", "ugc", "meta_ads"] as const)
        || !enumValue(value.visibility, ["public", "invite_only"] as const)
        || !enumValue(value.state, ["draft", "pending_checks", "published", "paused", "filled_or_closed", "archived", "removed"] as const)
        || !enumValue(value.application_intake, ["open", "paused", "closed"] as const)
        || !(value.published_version === null || (Number.isSafeInteger(value.published_version) && (value.published_version as number) > 0))
        || !timestamp(value.created_at) || !timestamp(value.updated_at)
        || !applications || !count(value.deal_count)
        || Object.keys(value).length !== 12) return null;
    return {
      entity_type: "campaign", entity_id: value.entity_id, found: true,
      campaign_type: value.campaign_type, visibility: value.visibility, state: value.state,
      application_intake: value.application_intake, published_version: value.published_version as number | null,
      created_at: value.created_at, updated_at: value.updated_at, applications,
      deal_count: value.deal_count,
    };
  }

  const deliverableMap = record(value.deliverables) ? value.deliverables : null;
  const deliverableStateMap = deliverableMap ? { ...deliverableMap } : null;
  if (deliverableStateMap) delete deliverableStateMap.total;
  const deliverableCounts = deliverableStateMap ? parseCounts(deliverableStateMap, deliverableStates) : null;
  if (deliverableMap && deliverableCounts && !count(deliverableMap.total)) return null;
  const payment = value.payment;
  const paymentRecord = record(payment) ? payment : null;
  const fundingCounts = paymentRecord
    ? parseCounts(paymentRecord.funding_status_counts, fundingStatuses)
    : null;
  const submissionCounts = paymentRecord
    ? parseCounts(paymentRecord.submission_status_counts, submissionStatuses)
    : null;
  const paymentValid = payment === null || (
    !!paymentRecord
    && Object.keys(paymentRecord).length === 3
    && count(paymentRecord.total)
    && paymentRecord.total > 0
    && !!fundingCounts
    && Object.values(fundingCounts).reduce((sum, total) => sum + total, 0) === paymentRecord.total
    && !!submissionCounts
    && Object.values(submissionCounts).reduce((sum, total) => sum + total, 0) === paymentRecord.total
  );
  if (Object.keys(value).length !== 13
      || typeof value.campaign_id !== "string" || !uuid.test(value.campaign_id)
      || !enumValue(value.campaign_type, ["tiktok_shop", "ugc", "meta_ads"] as const)
      || !enumValue(value.stage, dealStages) || !timestamp(value.accepted_at)
      || !timestamp(value.created_at) || !timestamp(value.updated_at)
      || !count(value.contract_version) || value.contract_version < 1
      || !enumValue(value.contract_state, contractStates)
      || !deliverableMap || !count(deliverableMap.total) || !deliverableCounts
      || deliverableMap.total !== Object.values(deliverableCounts).reduce((sum, n) => sum + n, 0)
      || !paymentValid) return null;
  return {
    entity_type: "deal", entity_id: value.entity_id, found: true,
    campaign_id: value.campaign_id, campaign_type: value.campaign_type,
    stage: value.stage, accepted_at: value.accepted_at, created_at: value.created_at,
    updated_at: value.updated_at, contract_version: value.contract_version,
    contract_state: value.contract_state,
    deliverables: { total: deliverableMap.total as number, ...deliverableCounts },
    payment: payment === null ? null : {
      total: paymentRecord!.total as number,
      funding_status_counts: fundingCounts!,
      submission_status_counts: submissionCounts!,
    },
  };
}

export async function getStaffCampaignDealInvestigation(
  client: SupabaseClient<Database>,
  input: { entityType: "campaign" | "deal"; entityId: string },
): Promise<StaffCampaignDealInvestigation> {
  const entityId = input.entityId.trim();
  if ((input.entityType !== "campaign" && input.entityType !== "deal") || !uuid.test(entityId)) {
    throw new StaffCampaignDealInvestigationError("invalid");
  }
  const { data, error } = await investigationClient(client).rpc("get_staff_campaign_deal_investigation", {
    p_entity_type: input.entityType,
    p_entity_id: entityId,
  });
  if (error) {
    throw new StaffCampaignDealInvestigationError(error.code === "42501"
      ? "denied"
      : error.code === "22023" ? "invalid" : "retryable");
  }
  const parsed = parseInvestigation(data);
  if (!parsed || parsed.entity_type !== input.entityType || parsed.entity_id !== entityId) {
    throw new StaffCampaignDealInvestigationError("retryable");
  }
  return parsed;
}
