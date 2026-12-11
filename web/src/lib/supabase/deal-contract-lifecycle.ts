import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "./owner-access.ts";

export type ContractLifecycleBlocker =
  | "legal_approval_required"
  | "agreement_not_sent"
  | "lifecycle_transition_unavailable"
  | "draft_terms_incomplete"
  | null;
export type ContractLifecycleState =
  | "draft_generated" | "brand_review" | "sent" | "creator_review"
  | "negotiating" | "superseded" | "signed" | "withdrawn_pre_start"
  | "voided" | "completed_archive";
export type ContractLifecycleStage =
  | "accepted_or_outreach" | "contract_pending" | "signed_pre_start"
  | "in_progress" | "creator_marked_complete" | "brand_dispute"
  | "approved" | "payment_due" | "payment_in_progress" | "completed"
  | "read_only_archive";
export type DealContractLifecycleStatus = {
  deal_id: string;
  contract_version: number;
  contract_state: ContractLifecycleState;
  deal_stage: ContractLifecycleStage;
  lifecycle_enabled: boolean;
  blocker_code: ContractLifecycleBlocker;
  can_send: boolean;
  can_review: boolean;
  can_sign: boolean;
  can_start: boolean;
  commercial_terms: Record<string, unknown> | null;
  legal_template_version: string | null;
  legal_template: string | null;
  legal_template_sha256: string | null;
  signing_policy_version: string | null;
  consent_statement: string | null;
  consent_statement_sha256: string | null;
  signature_kind: "typed_name" | "initials" | null;
  retention_policy_version: string | null;
  terms_sha256: string | null;
};

type LifecycleResult = {
  deal_id: string;
  contract_version: number;
  contract_state: ContractLifecycleState;
  deal_stage: ContractLifecycleStage;
  policy_version: string;
  signed_at?: string;
  terms_sha256?: string;
};

type ContractActionConfirmation = LifecycleResult | "confirmed_by_receipt";

type ContractLifecycleReceiptArgs = {
  p_operation: DealContractAction;
  p_deal_id: string;
  p_expected_contract_version: number;
  p_expected_policy_version: string;
  p_request_id: string;
  p_expected_terms_sha256?: string;
  p_expected_template_sha256?: string;
  p_signature_kind?: "typed_name" | "initials";
  p_signature_value?: string;
  p_consent_accepted?: boolean;
};

type LifecycleDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      | "get_deal_contract_lifecycle_status"
      | "send_and_sign_deal_contract_for_creator_review"
      | "mark_creator_deal_contract_reviewed"
      | "sign_current_deal_contract"
      | "get_my_deal_contract_lifecycle_receipt"
      | "start_signed_deal"> & {
      get_deal_contract_lifecycle_status: {
        Args: { p_deal_id: string };
        Returns: DealContractLifecycleStatus[];
      };
      send_and_sign_deal_contract_for_creator_review: {
        Args: {
          p_deal_id: string;
          p_expected_contract_version: number;
          p_expected_policy_version: string;
          p_expected_terms_sha256: string;
          p_signature_kind: string;
          p_signature_value: string;
          p_consent_accepted: boolean;
          p_request_id: string;
        };
        Returns: LifecycleResult[];
      };
      mark_creator_deal_contract_reviewed: {
        Args: {
          p_deal_id: string;
          p_expected_contract_version: number;
          p_expected_policy_version: string;
          p_request_id: string;
        };
        Returns: LifecycleResult[];
      };
      sign_current_deal_contract: {
        Args: {
          p_deal_id: string;
          p_expected_contract_version: number;
          p_expected_policy_version: string;
          p_expected_terms_sha256: string;
          p_expected_template_sha256: string;
          p_signature_kind: string;
          p_signature_value: string;
          p_consent_accepted: boolean;
          p_request_id: string;
        };
        Returns: LifecycleResult[];
      };
      start_signed_deal: {
        Args: {
          p_deal_id: string;
          p_expected_contract_version: number;
          p_expected_policy_version: string;
          p_expected_stage: "signed_pre_start";
          p_request_id: string;
        };
        Returns: LifecycleResult[];
      };
      get_my_deal_contract_lifecycle_receipt: {
        Args: ContractLifecycleReceiptArgs;
        Returns: boolean;
      };
    };
  };
};

export type DealContractLifecycleErrorCode =
  | "invalid_request"
  | "unavailable"
  | "legal_approval_required"
  | "stale"
  | "conflict"
  | "retryable";

export class DealContractLifecycleError extends Error {
  readonly code: DealContractLifecycleErrorCode;

  constructor(code: DealContractLifecycleErrorCode) {
    const messages: Record<DealContractLifecycleErrorCode, string> = {
      invalid_request: "This contract action is not available.",
      unavailable: "This deal is no longer available.",
      legal_approval_required: "Agreement actions are unavailable.",
      stale: "This contract changed. Refresh the deal and try again.",
      conflict: "This action conflicts with a previous request.",
      retryable: "The action could not be confirmed. Retry the same action to check its result.",
    };
    super(messages[code]);
    this.code = code;
    this.name = "DealContractLifecycleError";
  }
}

export function contractConsentKey(status: DealContractLifecycleStatus | null): string | null {
  if (!status?.signing_policy_version || !status.terms_sha256
      || !status.legal_template_sha256 || !status.consent_statement_sha256
      || !status.consent_statement || !status.signature_kind) return null;
  return JSON.stringify([
    status.deal_id, status.contract_version, status.signing_policy_version,
    status.terms_sha256, status.legal_template_sha256,
    status.consent_statement_sha256, status.signature_kind,
  ]);
}

export type DealContractAction = "send" | "review" | "sign" | "start";

export function contractActionKey(status: DealContractLifecycleStatus | null, action: DealContractAction): string | null {
  if (!status?.signing_policy_version || !status[`can_${action}`]) return null;
  return action === "send" || action === "sign" ? contractConsentKey(status)
    : JSON.stringify([status.deal_id, status.contract_version, status.signing_policy_version]);
}

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const sha256 = /^[0-9a-f]{64}$/;
const states = new Set<ContractLifecycleState>([
  "draft_generated", "brand_review", "sent", "creator_review", "negotiating",
  "superseded", "signed", "withdrawn_pre_start", "voided", "completed_archive",
]);
const stages = new Set<ContractLifecycleStage>([
  "accepted_or_outreach", "contract_pending", "signed_pre_start", "in_progress",
  "creator_marked_complete", "brand_dispute", "approved", "payment_due",
  "payment_in_progress", "completed", "read_only_archive",
]);
const blockers = new Set<Exclude<ContractLifecycleBlocker, null>>([
  "legal_approval_required", "agreement_not_sent", "lifecycle_transition_unavailable",
  "draft_terms_incomplete",
]);
const nullableString = (value: unknown): value is string | null =>
  value === null || typeof value === "string";

function isStatus(value: unknown, dealId: string): value is DealContractLifecycleStatus {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const row = value as Record<string, unknown>;
  const terms = row.commercial_terms;
  return row.deal_id === dealId && Number.isInteger(row.contract_version)
    && Number(row.contract_version) > 0
    && typeof row.contract_state === "string" && states.has(row.contract_state as ContractLifecycleState)
    && typeof row.deal_stage === "string" && stages.has(row.deal_stage as ContractLifecycleStage)
    && typeof row.lifecycle_enabled === "boolean"
    && (row.blocker_code === null || (typeof row.blocker_code === "string"
      && blockers.has(row.blocker_code as Exclude<ContractLifecycleBlocker, null>)))
    && [row.can_send, row.can_review, row.can_sign, row.can_start].every((item) => typeof item === "boolean")
    && (terms === null || (typeof terms === "object" && !Array.isArray(terms)))
    && nullableString(row.legal_template_version) && nullableString(row.legal_template)
    && nullableString(row.legal_template_sha256)
    && (row.legal_template_sha256 === null || sha256.test(row.legal_template_sha256 as string))
    && nullableString(row.signing_policy_version) && nullableString(row.consent_statement)
    && nullableString(row.consent_statement_sha256)
    && (row.consent_statement_sha256 === null || sha256.test(row.consent_statement_sha256 as string))
    && (row.signature_kind === null || row.signature_kind === "typed_name" || row.signature_kind === "initials")
    && nullableString(row.retention_policy_version) && nullableString(row.terms_sha256)
    && (row.terms_sha256 === null || sha256.test(row.terms_sha256 as string));
}

function isResult(value: unknown, args: ContractActionArgs): value is LifecycleResult {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const row = value as Record<string, unknown>;
  return row.deal_id === args.p_deal_id && row.contract_version === args.p_expected_contract_version
    && typeof row.contract_state === "string" && states.has(row.contract_state as ContractLifecycleState)
    && typeof row.deal_stage === "string" && stages.has(row.deal_stage as ContractLifecycleStage)
    && row.policy_version === args.p_expected_policy_version
    && (row.signed_at === undefined || (typeof row.signed_at === "string"
      && Number.isFinite(Date.parse(row.signed_at))))
    && (row.terms_sha256 === undefined || (typeof row.terms_sha256 === "string"
      && sha256.test(row.terms_sha256)));
}

function mappedError(error: unknown): DealContractLifecycleError {
  if (error instanceof DealContractLifecycleError) return error;
  if (error instanceof OwnerSessionMismatchError) {
    return new DealContractLifecycleError("unavailable");
  }
  const code = typeof error === "object" && error !== null && "code" in error
    && typeof error.code === "string" ? error.code : "";
  if (code === "22023") return new DealContractLifecycleError("invalid_request");
  if (code === "42501" || code === "28000") return new DealContractLifecycleError("unavailable");
  if (code === "55000" && typeof error === "object" && error !== null
      && "message" in error) {
    const message = String(error.message);
    if (message.includes("legal_approval_required")) {
      return new DealContractLifecycleError("legal_approval_required");
    }
    if (message === "contract_lifecycle_transition_unavailable") {
      return new DealContractLifecycleError("stale");
    }
  }
  if (code === "40001") return new DealContractLifecycleError("stale");
  if (code === "23505") return new DealContractLifecycleError("conflict");
  return new DealContractLifecycleError("retryable");
}

function requireUUID(value: string): string {
  if (!uuid.test(value)) throw new DealContractLifecycleError("invalid_request");
  return value.toLowerCase();
}

const contractRpcOperations = {
  send_and_sign_deal_contract_for_creator_review: "send",
  mark_creator_deal_contract_reviewed: "review",
  sign_current_deal_contract: "sign",
  start_signed_deal: "start",
} as const;

type ContractActionRpc = keyof typeof contractRpcOperations;
type ContractActionArgs = Omit<ContractLifecycleReceiptArgs, "p_operation"> & {
  p_expected_stage?: "signed_pre_start";
};

async function runAction(
  client: SupabaseClient<Database>,
  expectedUserId: string,
  name: ContractActionRpc,
  args: ContractActionArgs,
): Promise<ContractActionConfirmation> {
  try {
    return await runWithOwnerAccess(client, expectedUserId, async (ownerClient) => {
      const pendingClient = ownerClient as unknown as SupabaseClient<LifecycleDatabase>;
      try {
        const { data, error } = await pendingClient.rpc(name, args as never);
        if (error) throw error;
        if (Array.isArray(data) && data.length === 1 && isResult(data[0], args)) return data[0];
      } catch (cause) {
        const error = mappedError(cause);
        if (error.code !== "retryable") throw error;
      }

      // The receipt binds this owner to the original request even if the agreement advanced again.
      const { p_expected_stage: _expectedStage, ...receiptArgs } = args;
      const { data, error } = await pendingClient.rpc("get_my_deal_contract_lifecycle_receipt", {
        ...receiptArgs, p_operation: contractRpcOperations[name],
      });
      if (!error && data === true) return "confirmed_by_receipt";
      throw new DealContractLifecycleError("retryable");
    });
  } catch (error) {
    throw mappedError(error);
  }
}

export async function getDealContractLifecycleStatus(
  client: SupabaseClient<Database>, expectedUserId: string, dealIdInput: string,
): Promise<DealContractLifecycleStatus> {
  const dealId = requireUUID(dealIdInput);
  try {
    const data = await runWithOwnerAccess(client, expectedUserId, async (ownerClient) => {
      const pendingClient = ownerClient as unknown as SupabaseClient<LifecycleDatabase>;
      const { data, error } = await pendingClient.rpc("get_deal_contract_lifecycle_status", {
        p_deal_id: dealId,
      });
      if (error) throw error;
      return data;
    });
    if (!Array.isArray(data) || data.length !== 1 || !isStatus(data[0], dealId)) {
      throw new DealContractLifecycleError("retryable");
    }
    return data[0];
  } catch (error) {
    throw mappedError(error);
  }
}

export async function sendDealContractForCreatorReview(
  client: SupabaseClient<Database>, input: {
    expectedUserId: string;
    dealId: string; expectedVersion: number; policyVersion: string;
    termsSha256: string; signatureKind: "typed_name" | "initials";
    signatureValue: string; consentAccepted: boolean; requestId: string;
  },
): Promise<ContractActionConfirmation> {
  const dealId = requireUUID(input.dealId);
  const requestId = requireUUID(input.requestId);
  const signatureValue = input.signatureValue.trim();
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 1
      || !input.policyVersion.trim() || !sha256.test(input.termsSha256)
      || !["typed_name", "initials"].includes(input.signatureKind)
      || !signatureValue || Array.from(signatureValue).length > 120
      || !input.consentAccepted) {
    throw new DealContractLifecycleError("invalid_request");
  }
  return runAction(client, input.expectedUserId, "send_and_sign_deal_contract_for_creator_review", {
    p_deal_id: dealId, p_expected_contract_version: input.expectedVersion,
    p_expected_policy_version: input.policyVersion,
    p_expected_terms_sha256: input.termsSha256,
    p_signature_kind: input.signatureKind,
    p_signature_value: signatureValue,
    p_consent_accepted: input.consentAccepted,
    p_request_id: requestId,
  });
}

export async function markCreatorDealContractReviewed(
  client: SupabaseClient<Database>, input: {
    expectedUserId: string;
    dealId: string; expectedVersion: number; policyVersion: string; requestId: string;
  },
): Promise<ContractActionConfirmation> {
  const dealId = requireUUID(input.dealId);
  const requestId = requireUUID(input.requestId);
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 1
      || !input.policyVersion.trim()) throw new DealContractLifecycleError("invalid_request");
  return runAction(client, input.expectedUserId, "mark_creator_deal_contract_reviewed", {
    p_deal_id: dealId, p_expected_contract_version: input.expectedVersion,
    p_expected_policy_version: input.policyVersion, p_request_id: requestId,
  });
}

export async function signCurrentDealContract(
  client: SupabaseClient<Database>, input: {
    expectedUserId: string;
    dealId: string; expectedVersion: number; policyVersion: string;
    termsSha256: string; templateSha256: string;
    signatureKind: "typed_name" | "initials"; signatureValue: string;
    consentAccepted: boolean; requestId: string;
  },
): Promise<ContractActionConfirmation> {
  const dealId = requireUUID(input.dealId);
  const requestId = requireUUID(input.requestId);
  const signatureValue = input.signatureValue.trim();
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 1
      || !input.policyVersion.trim() || !sha256.test(input.termsSha256)
      || !sha256.test(input.templateSha256) || !signatureValue
      || Array.from(signatureValue).length > 120 || !input.consentAccepted) {
    throw new DealContractLifecycleError("invalid_request");
  }
  return runAction(client, input.expectedUserId, "sign_current_deal_contract", {
    p_deal_id: dealId, p_expected_contract_version: input.expectedVersion,
    p_expected_policy_version: input.policyVersion,
    p_expected_terms_sha256: input.termsSha256,
    p_expected_template_sha256: input.templateSha256,
    p_signature_kind: input.signatureKind,
    p_signature_value: signatureValue,
    p_consent_accepted: input.consentAccepted,
    p_request_id: requestId,
  });
}

export async function startSignedDeal(
  client: SupabaseClient<Database>, input: {
    expectedUserId: string;
    dealId: string; expectedVersion: number; policyVersion: string; requestId: string;
  },
): Promise<ContractActionConfirmation> {
  const dealId = requireUUID(input.dealId);
  const requestId = requireUUID(input.requestId);
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 1
      || !input.policyVersion.trim()) throw new DealContractLifecycleError("invalid_request");
  return runAction(client, input.expectedUserId, "start_signed_deal", {
    p_deal_id: dealId, p_expected_contract_version: input.expectedVersion,
    p_expected_policy_version: input.policyVersion,
    p_expected_stage: "signed_pre_start", p_request_id: requestId,
  });
}
