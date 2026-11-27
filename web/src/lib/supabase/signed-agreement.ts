import { createHash } from "node:crypto";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type SignedAgreementRecord = {
  deal_id: string;
  contract_version: number;
  contract_state: "signed" | "completed_archive" | "withdrawn_pre_start";
  signing_policy_version: string;
  legal_template_version: string;
  legal_template: string;
  legal_template_sha256: string;
  consent_statement: string;
  consent_statement_sha256: string;
  commercial_terms_json: string;
  terms_sha256: string;
  brand_signature_kind: "typed_name" | "initials";
  brand_signature_value: string;
  brand_signature_sha256: string;
  brand_signed_at: string;
  creator_signature_kind: "typed_name" | "initials";
  creator_signature_value: string;
  creator_signature_sha256: string;
  creator_signed_at: string;
};

type SignedAgreementDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      get_signed_deal_contract_record: {
        Args: { p_deal_id: string };
        Returns: SignedAgreementRecord[];
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const sha256 = /^[0-9a-f]{64}$/;
const zonedTime = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/;

export function parseSignedAgreementTarget(id: string, version: string) {
  if (!uuid.test(id) || !/^[1-9][0-9]{0,9}$/.test(version)) return null;
  const contractVersion = Number(version);
  if (contractVersion > 2_147_483_647) return null;
  return { dealId: id.toLowerCase(), contractVersion };
}

function boundedText(value: unknown, limit: number): value is string {
  return typeof value === "string" && value.length <= limit * 2
    && value.trim().length > 0 && Array.from(value).length <= limit;
}

function isHash(value: unknown): value is string {
  return typeof value === "string" && sha256.test(value);
}

function matchesHash(value: unknown, digest: unknown, limit: number) {
  return boundedText(value, limit) && isHash(digest)
    && createHash("sha256").update(value, "utf8").digest("hex") === digest;
}

function hasSigner(kind: unknown, value: unknown, time: unknown, digest: unknown) {
  return (kind === "typed_name" || kind === "initials")
    && boundedText(value, 120) && value === value.trim()
    && value !== "[redacted after account deletion]" && isHash(digest)
    && typeof time === "string" && zonedTime.test(time) && Number.isFinite(Date.parse(time));
}

export function readVerifiedSignedAgreement(
  row: unknown,
  target: NonNullable<ReturnType<typeof parseSignedAgreementTarget>>,
): SignedAgreementRecord | null {
  if (!row || typeof row !== "object" || Array.isArray(row)) return null;
  const record = row as Record<string, unknown>;
  if (record.deal_id !== target.dealId || record.contract_version !== target.contractVersion
    || (record.contract_state !== "signed" && record.contract_state !== "completed_archive"
      && record.contract_state !== "withdrawn_pre_start")
    || !boundedText(record.signing_policy_version, 160)
    || !boundedText(record.legal_template_version, 160)
    || !matchesHash(record.legal_template, record.legal_template_sha256, 30_000)
    || !matchesHash(record.consent_statement, record.consent_statement_sha256, 2_000)
    || !matchesHash(record.commercial_terms_json, record.terms_sha256, 200_000)
    || !hasSigner(record.brand_signature_kind, record.brand_signature_value, record.brand_signed_at, record.brand_signature_sha256)
    || !hasSigner(record.creator_signature_kind, record.creator_signature_value, record.creator_signed_at, record.creator_signature_sha256)) return null;

  // The RPC verifies both composite signature digests. Its JSONB text is
  // canonical for the terms digest, so retain it byte for byte for the copy.
  try {
    const terms: unknown = JSON.parse(record.commercial_terms_json as string);
    if (!terms || typeof terms !== "object" || Array.isArray(terms)) return null;
  } catch {
    return null;
  }
  return record as SignedAgreementRecord;
}

export async function loadSignedAgreementRecord(
  client: SupabaseClient<Database>,
  target: NonNullable<ReturnType<typeof parseSignedAgreementTarget>>,
): Promise<
  | { kind: "verified"; record: SignedAgreementRecord }
  | { kind: "denied" | "unavailable" | "retry" }
> {
  const agreementClient = client as unknown as SupabaseClient<SignedAgreementDatabase>;
  try {
    const { data, error } = await agreementClient.rpc("get_signed_deal_contract_record", {
      p_deal_id: target.dealId,
    });
    if (error?.code === "42501" || error?.code === "28000") return { kind: "denied" };
    if (error?.code === "55000") return { kind: "unavailable" };
    if (error) return { kind: "retry" };
    const record = Array.isArray(data) && data.length === 1
      ? readVerifiedSignedAgreement(data[0], target)
      : null;
    return record ? { kind: "verified", record } : { kind: "unavailable" };
  } catch {
    return { kind: "retry" };
  }
}
