import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type BrandContractStage =
  | "accepted_or_outreach" | "contract_pending" | "signed_pre_start"
  | "in_progress" | "creator_marked_complete" | "brand_dispute"
  | "approved" | "payment_due" | "payment_in_progress" | "completed"
  | "read_only_archive";
export type BrandContractState =
  | "draft_generated" | "brand_review" | "sent" | "creator_review"
  | "negotiating" | "superseded" | "signed" | "withdrawn_pre_start"
  | "voided" | "completed_archive";
export type ContractPaymentSchedule =
  | "weekly" | "biweekly" | "monthly" | "on_completion";
export type BrandContractCard = {
  deal_id: string;
  creator_profile_id: string;
  creator_handle: string;
  creator_display_name: string;
  campaign_kind: "tiktok_shop" | "ugc" | "meta_ads";
  campaign_title: string | null;
  flat_pay_minor: number | null;
  currency_code: string | null;
  commission_terms: string | null;
  deliverables_summary: string | null;
  due_at: string | null;
  deal_stage: BrandContractStage;
  contract_version: number;
  contract_state: BrandContractState;
  payment_schedule: ContractPaymentSchedule | null;
  additional_terms: string | null;
  accepted_at: string;
};
export type BrandContractCursor = { acceptedAt: string; dealId: string };
export type BrandContractPage = {
  contracts: BrandContractCard[];
  nextCursor: BrandContractCursor | null;
};
export type BrandContractDraftInput = {
  paymentSchedule: ContractPaymentSchedule;
  additionalTerms: string;
};

type ContractSaveRow = {
  deal_id: string;
  contract_version: number;
  contract_state: "draft_generated";
  payment_schedule: ContractPaymentSchedule;
  additional_terms: string | null;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "list_brand_contract_cards" | "save_brand_contract_draft_terms"> & {
      list_brand_contract_cards: {
        Args: {
          p_workspace_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: BrandContractCard[];
      };
      save_brand_contract_draft_terms: {
        Args: {
          p_deal_id: string;
          p_expected_version: number;
          p_request_id: string;
          p_payment_schedule: ContractPaymentSchedule;
          p_additional_terms: string;
        };
        Returns: ContractSaveRow[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const kinds = new Set(["tiktok_shop", "ugc", "meta_ads"]);
const stages = new Set<BrandContractStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start",
  "in_progress", "creator_marked_complete", "brand_dispute", "approved",
  "payment_due", "payment_in_progress", "completed", "read_only_archive",
]);
const states = new Set<BrandContractState>([
  "draft_generated", "brand_review", "sent", "creator_review",
  "negotiating", "superseded", "signed", "withdrawn_pre_start",
  "voided", "completed_archive",
]);
const schedules = new Set<ContractPaymentSchedule>([
  "weekly", "biweekly", "monthly", "on_completion",
]);
const nullableText = (value: unknown, maximum: number): value is string | null =>
  value === null || (typeof value === "string" && value.length <= maximum);

function isCard(value: unknown): value is BrandContractCard {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  return typeof row.deal_id === "string" && uuid.test(row.deal_id)
    && typeof row.creator_profile_id === "string" && uuid.test(row.creator_profile_id)
    && typeof row.creator_handle === "string" && row.creator_handle.length <= 64
    && typeof row.creator_display_name === "string" && row.creator_display_name.length <= 120
    && typeof row.campaign_kind === "string" && kinds.has(row.campaign_kind)
    && nullableText(row.campaign_title, 160)
    && (row.flat_pay_minor === null || (Number.isSafeInteger(row.flat_pay_minor)
      && (row.flat_pay_minor as number) >= 0))
    && nullableText(row.currency_code, 3)
    && (row.currency_code === null || /^[A-Z]{3}$/.test(row.currency_code))
    && nullableText(row.commission_terms, 4000)
    && nullableText(row.deliverables_summary, 4000)
    && (row.due_at === null || (typeof row.due_at === "string"
      && Number.isFinite(Date.parse(row.due_at))))
    && typeof row.deal_stage === "string" && stages.has(row.deal_stage as BrandContractStage)
    && Number.isInteger(row.contract_version) && (row.contract_version as number) > 0
    && typeof row.contract_state === "string" && states.has(row.contract_state as BrandContractState)
    && (row.payment_schedule === null
      || (typeof row.payment_schedule === "string"
        && schedules.has(row.payment_schedule as ContractPaymentSchedule)))
    && nullableText(row.additional_terms, 5000)
    && typeof row.accepted_at === "string" && Number.isFinite(Date.parse(row.accepted_at));
}

export async function listBrandContractCards(
  client: SupabaseClient<Database>,
  workspaceId: string,
  before: BrandContractCursor | null = null,
  limit = 20,
): Promise<BrandContractPage> {
  if (!uuid.test(workspaceId) || !Number.isInteger(limit)
      || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.dealId)
        || !Number.isFinite(Date.parse(before.acceptedAt))))) {
    throw new Error("Invalid Brand contracts page request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_contract_cards", {
    p_workspace_id: workspaceId.toLowerCase(),
    p_before_at: before?.acceptedAt ?? null,
    p_before_id: before?.dealId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) => !isCard(row))) {
    throw new Error("Brand contract cards were not confirmed by the server.");
  }
  const contracts = data.slice(0, limit);
  const last = contracts.at(-1);
  return {
    contracts,
    nextCursor: data.length > limit && last
      ? { acceptedAt: last.accepted_at, dealId: last.deal_id }
      : null,
  };
}

export async function saveBrandContractDraftTerms(
  client: SupabaseClient<Database>,
  dealId: string,
  expectedVersion: number,
  requestId: string,
  input: BrandContractDraftInput,
): Promise<number> {
  if (!input || typeof input.paymentSchedule !== "string"
      || typeof input.additionalTerms !== "string") {
    throw new Error("Invalid Brand contract draft.");
  }
  const additionalTerms = input.additionalTerms.trim();
  if (!uuid.test(dealId) || !uuid.test(requestId)
      || !Number.isInteger(expectedVersion) || expectedVersion < 1
      || !schedules.has(input.paymentSchedule)
      || Array.from(additionalTerms).length > 5000) {
    throw new Error("Invalid Brand contract draft.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("save_brand_contract_draft_terms", {
    p_deal_id: dealId.toLowerCase(),
    p_expected_version: expectedVersion,
    p_request_id: requestId.toLowerCase(),
    p_payment_schedule: input.paymentSchedule,
    p_additional_terms: additionalTerms,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length !== 1) {
    throw new Error("Brand contract draft save was not confirmed by the server.");
  }
  const candidate: unknown = data[0];
  if (typeof candidate !== "object" || candidate === null || Array.isArray(candidate)) {
    throw new Error("Brand contract draft save was not confirmed by the server.");
  }
  const row = candidate as ContractSaveRow;
  if (typeof row.deal_id !== "string"
      || row.deal_id.toLowerCase() !== dealId.toLowerCase()
      || !Number.isInteger(row.contract_version)
      || row.contract_version !== expectedVersion + 1
      || row.contract_state !== "draft_generated"
      || row.payment_schedule !== input.paymentSchedule
      || row.additional_terms !== (additionalTerms || null)) {
    throw new Error("Brand contract draft save was not confirmed by the server.");
  }
  return row.contract_version;
}
