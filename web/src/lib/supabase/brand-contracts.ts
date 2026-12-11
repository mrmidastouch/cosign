import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { runWithOwnerAccess } from "./owner-access.ts";
import { parseContractInstallments, type ContractInstallment } from "../contract-payment-plan.ts";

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
  paymentInstallments?: ContractInstallment[];
};
export type BrandContractTemplate = {
  template_id: string;
  name: string;
  campaign_kind: BrandContractCard["campaign_kind"];
  payment_schedule: ContractPaymentSchedule;
  additional_terms: string | null;
  version: number;
  created_at: string;
  updated_at: string;
};
export type BrandContractTemplateCursor = {
  updatedAt: string;
  templateId: string;
};
export type BrandContractTemplatePage = {
  templates: BrandContractTemplate[];
  nextCursor: BrandContractTemplateCursor | null;
};
export type BrandContractTemplateInput = {
  name: string;
  campaignKind: BrandContractCard["campaign_kind"];
  paymentSchedule: ContractPaymentSchedule;
  additionalTerms: string;
};

export type TemplateSaveAttempt = {
  templateId: string | null;
  expectedVersion: number;
  requestId: string;
  input: BrandContractTemplateInput;
};
type SendTemplateSave = (attempt: TemplateSaveAttempt) => Promise<BrandContractTemplate>;

type ContractSaveRow = {
  deal_id: string;
  contract_version: number;
  contract_state: "draft_generated";
  payment_schedule: ContractPaymentSchedule;
  additional_terms: string | null;
  payment_installments?: unknown;
};
type TemplatePageRow = BrandContractTemplate;
type TemplateSaveRow = BrandContractTemplate;

function withPendingContractAccess<T>(
  client: SupabaseClient<Database>, expectedUserId: string,
  request: (ownerClient: SupabaseClient<PendingDatabase>) => Promise<T>,
): Promise<T> {
  return runWithOwnerAccess(client, expectedUserId, (ownerClient) =>
    request(ownerClient as unknown as SupabaseClient<PendingDatabase>));
}

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "list_brand_contract_cards" | "get_brand_contract_card" | "save_brand_contract_draft_terms"
      | "save_brand_contract_draft_payment_plan" | "list_brand_contract_templates" | "save_brand_contract_template"> & {
      list_brand_contract_cards: {
        Args: {
          p_workspace_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: BrandContractCard[];
      };
      get_brand_contract_card: {
        Args: { p_workspace_id: string; p_deal_id: string };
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
      save_brand_contract_draft_payment_plan: {
        Args: {
          p_deal_id: string;
          p_expected_version: number;
          p_request_id: string;
          p_payment_schedule: ContractPaymentSchedule;
          p_payment_installments: ContractInstallment[];
          p_additional_terms: string;
        };
        Returns: ContractSaveRow[];
      };
      list_brand_contract_templates: {
        Args: {
          p_workspace_id: string;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: TemplatePageRow[];
      };
      save_brand_contract_template: {
        Args: {
          p_workspace_id: string;
          p_template_id: string | null;
          p_expected_version: number;
          p_request_id: string;
          p_name: string;
          p_campaign_kind: BrandContractTemplate["campaign_kind"];
          p_payment_schedule: ContractPaymentSchedule;
          p_additional_terms: string;
        };
        Returns: TemplateSaveRow[];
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
  value === null || (typeof value === "string" && Array.from(value).length <= maximum);

function isTemplateInput(value: unknown): value is BrandContractTemplateInput {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  if (typeof row.name !== "string" || typeof row.additionalTerms !== "string") return false;
  const name = row.name.trim();
  const additionalTerms = row.additionalTerms.trim();
  return Array.from(name).length >= 1 && Array.from(name).length <= 80
    && typeof row.campaignKind === "string" && kinds.has(row.campaignKind)
    && typeof row.paymentSchedule === "string" && schedules.has(row.paymentSchedule as ContractPaymentSchedule)
    && Array.from(additionalTerms).length <= 5000;
}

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

function isTemplate(value: unknown): value is BrandContractTemplate {
  if (typeof value !== "object" || value === null) return false;
  const row = value as Record<string, unknown>;
  return typeof row.template_id === "string" && uuid.test(row.template_id)
    && typeof row.name === "string" && row.name === row.name.trim()
    && Array.from(row.name).length >= 1 && Array.from(row.name).length <= 80
    && typeof row.campaign_kind === "string" && kinds.has(row.campaign_kind)
    && typeof row.payment_schedule === "string"
    && schedules.has(row.payment_schedule as ContractPaymentSchedule)
    && nullableText(row.additional_terms, 5000)
    && Number.isInteger(row.version) && (row.version as number) > 0
    && typeof row.created_at === "string" && Number.isFinite(Date.parse(row.created_at))
    && typeof row.updated_at === "string" && Number.isFinite(Date.parse(row.updated_at));
}

export async function listBrandContractTemplates(
  client: SupabaseClient<Database>,
  expectedUserId: string,
  workspaceId: string,
  before: BrandContractTemplateCursor | null = null,
  limit = 20,
): Promise<BrandContractTemplatePage> {
  if (!uuid.test(workspaceId) || !Number.isInteger(limit)
      || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.templateId)
        || !Number.isFinite(Date.parse(before.updatedAt))))) {
    throw new Error("Invalid Brand contract template page request.");
  }
  return withPendingContractAccess(client, expectedUserId, async (pendingClient) => {
    const { data, error } = await pendingClient.rpc("list_brand_contract_templates", {
      p_workspace_id: workspaceId.toLowerCase(),
      p_before_at: before?.updatedAt ?? null,
      p_before_id: before?.templateId.toLowerCase() ?? null,
      p_limit: limit + 1,
    });
    if (error) throw error;
    if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) => !isTemplate(row))) {
      throw new Error("Brand contract templates were not confirmed by the server.");
    }
    const templates = data.slice(0, limit);
    const last = templates.at(-1);
    return {
      templates,
      nextCursor: data.length > limit && last
        ? { updatedAt: last.updated_at, templateId: last.template_id }
        : null,
    };
  });
}

export async function saveBrandContractTemplate(
  client: SupabaseClient<Database>,
  expectedUserId: string,
  workspaceId: string,
  attempt: TemplateSaveAttempt,
): Promise<BrandContractTemplate> {
  if (!attempt || typeof attempt !== "object" || !isTemplateInput(attempt.input)) {
    throw new Error("Invalid Brand contract template.");
  }
  const name = attempt.input.name.trim();
  const additionalTerms = attempt.input.additionalTerms.trim();
  if (!uuid.test(workspaceId) || !uuid.test(attempt.requestId)
      || (attempt.templateId !== null && !uuid.test(attempt.templateId))
      || !Number.isInteger(attempt.expectedVersion) || attempt.expectedVersion < 0
      || ((attempt.templateId === null) !== (attempt.expectedVersion === 0))
      || Array.from(name).length < 1 || Array.from(name).length > 80
      || !kinds.has(attempt.input.campaignKind)
      || !schedules.has(attempt.input.paymentSchedule)
      || Array.from(additionalTerms).length > 5000) {
    throw new Error("Invalid Brand contract template.");
  }
  return withPendingContractAccess(client, expectedUserId, async (pendingClient) => {
    const { data, error } = await pendingClient.rpc("save_brand_contract_template", {
      p_workspace_id: workspaceId.toLowerCase(),
      p_template_id: attempt.templateId?.toLowerCase() ?? null,
      p_expected_version: attempt.expectedVersion,
      p_request_id: attempt.requestId.toLowerCase(),
      p_name: name,
      p_campaign_kind: attempt.input.campaignKind,
      p_payment_schedule: attempt.input.paymentSchedule,
      p_additional_terms: additionalTerms,
    });
    if (error) throw error;
    if (!Array.isArray(data) || data.length !== 1 || !isTemplate(data[0])) {
      throw new Error("Brand contract template save was not confirmed by the server.");
    }
    const template = data[0];
    if (template.template_id.toLowerCase() !== (attempt.templateId ?? template.template_id).toLowerCase()
        || template.version !== attempt.expectedVersion + 1
        || template.name !== name
        || template.campaign_kind !== attempt.input.campaignKind
        || template.payment_schedule !== attempt.input.paymentSchedule
        || template.additional_terms !== (additionalTerms || null)) {
      throw new Error("Brand contract template save was not confirmed by the server.");
    }
    return template;
  });
}

const definitiveTemplateCodes = new Set([
  "22023", "23505", "23514", "40001", "42501", "55000", "28000",
]);

function templateSaveWasRejected(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveTemplateCodes.has(cause.code);
}

export class BrandContractTemplateSaveSession {
  private templateId: string | null;
  private version: number;
  private pending: TemplateSaveAttempt | null = null;
  private saving = false;
  private readonly send: SendTemplateSave;
  private readonly makeRequestId: () => string;

  constructor(
    templateId: string | null,
    initialVersion: number,
    send: SendTemplateSave,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    if ((templateId === null && initialVersion !== 0)
        || (templateId !== null && (!uuid.test(templateId)
          || !Number.isInteger(initialVersion) || initialVersion < 1))) {
      throw new Error("Brand contract template version is invalid.");
    }
    this.templateId = templateId?.toLowerCase() ?? null;
    this.version = initialVersion;
    this.send = send;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }
  get isSaving(): boolean { return this.saving; }

  async save(input: BrandContractTemplateInput): Promise<BrandContractTemplate> {
    if (this.pending || this.saving) {
      throw new Error("Resolve the previous template save before saving new changes.");
    }
    if (!isTemplateInput(input)) throw new Error("Invalid Brand contract template.");
    const requestId = this.makeRequestId();
    if (!uuid.test(requestId)) throw new Error("Invalid Brand contract template request ID.");
    this.pending = {
      templateId: this.templateId,
      expectedVersion: this.version,
      requestId,
      input: structuredClone(input),
    };
    return this.sendPending();
  }

  async retryPending(): Promise<BrandContractTemplate> {
    if (!this.pending) throw new Error("There is no template save to retry.");
    if (this.saving) throw new Error("Template save is already in progress.");
    return this.sendPending();
  }

  private async sendPending(): Promise<BrandContractTemplate> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no template save to send.");
    this.saving = true;
    try {
      const saved = await this.send(attempt);
      if (saved.version !== attempt.expectedVersion + 1
          || (attempt.templateId !== null
            && saved.template_id.toLowerCase() !== attempt.templateId)) {
        throw new Error("Template save returned an unexpected version.");
      }
      this.templateId = saved.template_id.toLowerCase();
      this.version = saved.version;
      this.pending = null;
      return saved;
    } catch (cause) {
      if (templateSaveWasRejected(cause)) this.pending = null;
      throw cause;
    } finally {
      this.saving = false;
    }
  }
}

export async function listBrandContractCards(
  client: SupabaseClient<Database>,
  expectedUserId: string,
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
  return withPendingContractAccess(client, expectedUserId, async (pendingClient) => {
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
  });
}

export async function getBrandContractCard(
  client: SupabaseClient<Database>, expectedUserId: string, workspaceId: string, dealId: string,
): Promise<BrandContractCard | null> {
  if (!uuid.test(workspaceId) || !uuid.test(dealId)) {
    throw new Error("Invalid Brand contract request.");
  }
  const requestedDealId = dealId.toLowerCase();
  return withPendingContractAccess(client, expectedUserId, async (pendingClient) => {
    const { data, error } = await pendingClient.rpc("get_brand_contract_card", {
      p_workspace_id: workspaceId.toLowerCase(), p_deal_id: requestedDealId,
    });
    if (error) throw error;
    if (!Array.isArray(data) || data.length > 1 || data.some((row) =>
      !isCard(row) || row.deal_id.toLowerCase() !== requestedDealId)) {
      throw new Error("Brand contract card was not confirmed by the server.");
    }
    return data[0] ?? null;
  });
}

export async function saveBrandContractDraftTerms(
  client: SupabaseClient<Database>,
  expectedUserId: string,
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
  const installments = input.paymentInstallments === undefined ? undefined
    : parseContractInstallments(input.paymentInstallments);
  if (installments === null || (installments !== undefined &&
      (input.paymentSchedule === "on_completion" ? installments.length !== 0 : installments.length < 2))) {
    throw Object.assign(new Error("Invalid Brand contract payment plan."), { code: "22023" });
  }
  return withPendingContractAccess(client, expectedUserId, async (pendingClient) => {
    const args = {
      p_deal_id: dealId.toLowerCase(),
      p_expected_version: expectedVersion,
      p_request_id: requestId.toLowerCase(),
      p_payment_schedule: input.paymentSchedule,
      p_additional_terms: additionalTerms,
    };
    const { data, error } = installments?.length
      ? await pendingClient.rpc("save_brand_contract_draft_payment_plan", { ...args, p_payment_installments: installments })
      : await pendingClient.rpc("save_brand_contract_draft_terms", args);
    if (error?.code === "PGRST202" && installments?.length) {
      throw Object.assign(new Error("Installment drafts are unavailable on this backend."), {
        code: "22023", details: "installment_plan_unavailable",
      });
    }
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
        || row.additional_terms !== (additionalTerms || null)
        || (installments?.length && JSON.stringify(parseContractInstallments(row.payment_installments))
          !== JSON.stringify(installments))) {
      throw new Error("Brand contract draft save was not confirmed by the server.");
    }
    return row.contract_version;
  });
}
