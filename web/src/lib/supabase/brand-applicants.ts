import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { ApplicationState, SocialConnectionState, SocialPlatform } from "./applications";
import type { ApplicationPassAttempt } from "../application-pass-session";
import type { ApplicationAcceptAttempt } from "../application-accept-session";

export type ApplicantFilter = "all" | "to_review" | ApplicationState;
export type ApplicantAccountEvidence = {
  position: number;
  platform: SocialPlatform;
  display_handle: string | null;
  state: SocialConnectionState;
  ownership_verified_at: string | null;
  last_synced_at: string | null;
};
export type BrandApplicant = {
  application_id: string;
  campaign_id: string;
  campaign_version: number;
  application_state: ApplicationState;
  pitch: string | null;
  submitted_at: string;
  creator_profile_id: string;
  creator_handle: string | null;
  creator_display_name: string | null;
  creator_avatar_path: string | null;
  creator_bio: string | null;
  creator_experience: string | null;
  creator_niches: string[] | null;
  creator_signature: string[] | null;
  creator_work_example_urls: string[] | null;
  selected_accounts: ApplicantAccountEvidence[];
};
export type ApplicantCursor = { submittedAt: string; applicationId: string };
export type ApplicantPage = { applicants: BrandApplicant[]; nextCursor: ApplicantCursor | null };

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_brand_applicant" | "list_brand_applicants" | "pass_campaign_application" | "accept_campaign_application"> & {
      get_brand_applicant: {
        Args: { p_application_id: string; p_campaign_id: string };
        Returns: BrandApplicant[];
      };
      list_brand_applicants: {
        Args: {
          p_campaign_id: string;
          p_campaign_version?: number | null;
          p_filter?: ApplicantFilter;
          p_search?: string | null;
          p_before_at?: string | null;
          p_before_id?: string | null;
          p_limit?: number;
        };
        Returns: BrandApplicant[];
      };
      pass_campaign_application: {
        Args: {
          p_application_id: string;
          p_expected_state: ApplicationPassAttempt["expectedState"];
          p_request_id: string;
        };
        Returns: ApplicationState;
      };
      accept_campaign_application: {
        Args: {
          p_application_id: string;
          p_expected_state: ApplicationAcceptAttempt["expectedState"];
          p_request_id: string;
        };
        Returns: string;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const filters = new Set<ApplicantFilter>([
  "all", "to_review", "submitted", "under_review", "accepted", "passed",
  "withdrawn_by_creator", "campaign_closed",
]);
const platforms = new Set<SocialPlatform>([
  "tiktok", "tiktok_shop", "instagram", "facebook", "youtube",
]);
const applicationStates = new Set<ApplicationState>([
  "submitted", "under_review", "accepted", "passed", "withdrawn_by_creator", "campaign_closed",
]);
const connectionStates = new Set<SocialConnectionState>([
  "authorization_pending", "connected", "sync_pending", "healthy",
  "permission_limited", "disconnected", "revoked", "provider_unavailable",
]);

function validApplicant(
  row: BrandApplicant, campaignId: string, version: number | null,
): boolean {
  return uuid.test(row.application_id) && row.campaign_id === campaignId
    && uuid.test(row.creator_profile_id)
    && Number.isInteger(row.campaign_version) && row.campaign_version > 0
    && (version === null || row.campaign_version === version)
    && applicationStates.has(row.application_state)
    && Number.isFinite(Date.parse(row.submitted_at))
    && Array.isArray(row.selected_accounts) && row.selected_accounts.length <= 10
    && row.selected_accounts.every((account) =>
      Number.isInteger(account.position) && account.position > 0
      && platforms.has(account.platform) && connectionStates.has(account.state));
}

// Migration twenty-two is hosted. The server checks active Brand
// membership before returning any row, including selected account evidence.
export async function listBrandApplicantPage(
  client: SupabaseClient<Database>,
  campaignId: string,
  options: {
    version?: number | null;
    filter?: ApplicantFilter;
    search?: string;
    before?: ApplicantCursor | null;
    limit?: number;
  } = {},
): Promise<ApplicantPage> {
  const version = options.version ?? null;
  const filter = options.filter ?? "all";
  const search = options.search ?? "";
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!uuid.test(campaignId) || !filters.has(filter)
      || (version !== null && (!Number.isInteger(version) || version < 1))
      || search.length > 80 || search !== search.trim() || /[\x00-\x1f]/.test(search)
      || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.applicationId)
        || !Number.isFinite(Date.parse(before.submittedAt))))) {
    throw new Error("Invalid Brand applicant page request.");
  }
  const normalizedId = campaignId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("list_brand_applicants", {
    p_campaign_id: normalizedId,
    p_campaign_version: version,
    p_filter: filter,
    p_search: search || null,
    p_before_at: before?.submittedAt ?? null,
    p_before_id: before?.applicationId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) =>
    !validApplicant(row, normalizedId, version))) {
    throw new Error("Brand applicant page was not confirmed by the server.");
  }
  const applicants = data.slice(0, limit);
  const last = applicants.at(-1);
  return {
    applicants,
    nextCursor: data.length > limit && last
      ? { submittedAt: last.submitted_at, applicationId: last.application_id }
      : null,
  };
}

// Migration thirty-four is hosted. An active Brand member can resolve one
// exact application without walking an arbitrarily long applicant queue.
export async function getBrandApplicantDetail(
  client: SupabaseClient<Database>, campaignId: string, applicationId: string,
): Promise<BrandApplicant | null> {
  if (!uuid.test(campaignId) || !uuid.test(applicationId)) {
    throw new Error("Invalid Brand applicant detail request.");
  }
  const normalizedCampaign = campaignId.toLowerCase();
  const normalizedApplication = applicationId.toLowerCase();
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("get_brand_applicant", {
    p_application_id: normalizedApplication,
    p_campaign_id: normalizedCampaign,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1 || data.some((row) =>
    row.application_id !== normalizedApplication
    || !validApplicant(row, normalizedCampaign, null))) {
    throw new Error("Brand applicant detail was not confirmed by the server.");
  }
  return data[0] ?? null;
}

export async function signApplicantAvatar(
  client: SupabaseClient<Database>, applicant: BrandApplicant,
): Promise<string | null> {
  const path = applicant.creator_avatar_path;
  const prefix = `public-profile-media/${applicant.creator_profile_id}/`;
  if (!applicant.creator_handle || !path?.startsWith(prefix)) return null;
  const name = path.slice("public-profile-media/".length);
  if (!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(name)) return null;
  try {
    const { data, error } = await client.storage.from("public-profile-media")
      .createSignedUrl(name, 300);
    return error ? null : data?.signedUrl ?? null;
  } catch { return null; }
}

// Migration twenty-four is hosted. The server verifies current Brand
// membership and the expected state before it records an audited private Pass.
export async function passBrandApplication(
  client: SupabaseClient<Database>, attempt: ApplicationPassAttempt,
): Promise<"passed"> {
  if (!uuid.test(attempt.applicationId) || !uuid.test(attempt.requestId)
      || !["submitted", "under_review"].includes(attempt.expectedState)) {
    throw new Error("Invalid application decision request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("pass_campaign_application", {
    p_application_id: attempt.applicationId.toLowerCase(),
    p_expected_state: attempt.expectedState,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (data !== "passed") throw new Error("The Pass decision was not confirmed by the server.");
  return "passed";
}

// Migration twenty-five is hosted. Acceptance creates one shared deal and
// an unsent Brand commercial draft; this return value is the canonical deal ID.
export async function acceptBrandApplication(
  client: SupabaseClient<Database>, attempt: ApplicationAcceptAttempt,
): Promise<string> {
  if (!uuid.test(attempt.applicationId) || !uuid.test(attempt.requestId)
      || !["submitted", "under_review"].includes(attempt.expectedState)) {
    throw new Error("Invalid application decision request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("accept_campaign_application", {
    p_application_id: attempt.applicationId.toLowerCase(),
    p_expected_state: attempt.expectedState,
    p_request_id: attempt.requestId.toLowerCase(),
  });
  if (error) throw error;
  if (typeof data !== "string" || !uuid.test(data)) {
    throw new Error("The Accept decision was not confirmed by the server.");
  }
  return data.toLowerCase();
}

export async function loadBrandApplicationState(
  client: SupabaseClient<Database>, applicationId: string,
  campaignId: string, version: number,
): Promise<ApplicationState | null> {
  if (!uuid.test(applicationId) || !uuid.test(campaignId) ||
      !Number.isInteger(version) || version < 1) {
    throw new Error("Invalid application status request.");
  }
  const { data, error } = await client.from("campaign_applications")
    .select("campaign_id,campaign_version,state")
    .eq("id", applicationId).maybeSingle();
  if (error) throw error;
  if (!data) return null;
  if (data.campaign_id !== campaignId.toLowerCase()
      || data.campaign_version !== version || !applicationStates.has(data.state)) {
    throw new Error("Application status was not confirmed by the server.");
  }
  return data.state;
}
