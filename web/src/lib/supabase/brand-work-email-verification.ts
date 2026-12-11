import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type FunctionSuccessResult =
  | { status: "sent"; expires_in_seconds: number }
  | { status: "verified" };

type FunctionResponse = FunctionSuccessResult | { error: BrandWorkEmailVerificationErrorCode };

export type BrandWorkEmailVerificationErrorCode =
  | "auth_required"
  | "provider_not_configured"
  | "rate_limited"
  | "email_changed"
  | "already_verified"
  | "invalid_challenge"
  | "delivery_failed"
  | "verification_unavailable";

export class BrandWorkEmailVerificationError extends Error {
  readonly code: BrandWorkEmailVerificationErrorCode;

  constructor(code: BrandWorkEmailVerificationErrorCode) {
    super(code);
    this.name = "BrandWorkEmailVerificationError";
    this.code = code;
  }
}

const BRAND_WORK_EMAIL_STAGING_SUPABASE_URL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const BRAND_WORK_EMAIL_PRODUCTION_SUPABASE_URL = "https://hecmarjdbxnconcipnxp.supabase.co";
const LOCAL_SUPABASE_HOSTS = new Set(["localhost", "127.0.0.1"]);

// Both the server page gate and the browser action use this target check. The
// preview must never accept an arbitrary remote Supabase project just because
// the backend label says "staging".
export function brandWorkEmailVerificationTargetAllowed(
  backendEnvironment: string | undefined,
  supabaseURL: string,
): boolean {
  if (backendEnvironment === "staging") {
    // Deliberately require the exact canonical Staging URL. This also rejects
    // credentials, explicit ports (including :443), path, query, and fragment.
    return supabaseURL === BRAND_WORK_EMAIL_STAGING_SUPABASE_URL;
  }
  if (backendEnvironment === "production") {
    return supabaseURL === BRAND_WORK_EMAIL_PRODUCTION_SUPABASE_URL;
  }
  if (backendEnvironment !== "development" || supabaseURL !== supabaseURL.trim()) return false;

  try {
    const parsedURL = new URL(supabaseURL);
    const schemeEnd = supabaseURL.indexOf("://");
    const authority = schemeEnd < 0
      ? ""
      : supabaseURL.slice(schemeEnd + 3).split(/[/?#]/, 1)[0];
    return LOCAL_SUPABASE_HOSTS.has(parsedURL.hostname)
      && parsedURL.port === "54321"
      && (parsedURL.protocol === "http:" || parsedURL.protocol === "https:")
      && parsedURL.username === ""
      && parsedURL.password === ""
      && !authority.includes("@")
      && parsedURL.pathname === "/"
      && !supabaseURL.includes("?")
      && !supabaseURL.includes("#");
  } catch {
    return false;
  }
}

// Production is default-off: the server-side COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION
// flag must be "true". That variable is not exposed to browsers, so the browser
// action relies on the server gate (which hides the UI) plus the public preview flag.
export function brandWorkEmailVerificationEnvironmentAllowed(
  backendEnvironment: string | undefined,
): boolean {
  if (backendEnvironment === "development" || backendEnvironment === "staging") return true;
  if (backendEnvironment !== "production") return false;
  return typeof window !== "undefined"
    || process.env.COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION === "true";
}

async function responseErrorCode(error: unknown): Promise<BrandWorkEmailVerificationErrorCode> {
  const context = (error as { context?: unknown } | null)?.context;
  if (context instanceof Response) {
    try {
      const payload = await context.clone().json() as { error?: unknown };
      if (typeof payload.error === "string" && [
        "auth_required", "provider_not_configured", "rate_limited", "email_changed",
        "already_verified", "invalid_challenge", "delivery_failed", "verification_unavailable",
      ].includes(payload.error)) {
        return payload.error as BrandWorkEmailVerificationErrorCode;
      }
    } catch {
      // The caller receives the same safe fallback for an unknown transport response.
    }
  }
  return "verification_unavailable";
}

async function invoke(
  client: SupabaseClient<Database>,
  body: { action: "send"; profile_id: string } | { action: "verify"; token: string },
): Promise<FunctionSuccessResult> {
  const backendEnvironment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
  const previewEnabled = process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW === "true";
  if (!previewEnabled || !brandWorkEmailVerificationEnvironmentAllowed(backendEnvironment)) {
    throw new BrandWorkEmailVerificationError("provider_not_configured");
  }
  if (!brandWorkEmailVerificationTargetAllowed(
    backendEnvironment,
    process.env.NEXT_PUBLIC_SUPABASE_URL ?? "",
  )) {
    throw new BrandWorkEmailVerificationError("provider_not_configured");
  }
  const { data, error } = await client.functions.invoke<FunctionResponse>(
    "brand-work-email-verification",
    { body },
  );
  if (error) throw new BrandWorkEmailVerificationError(await responseErrorCode(error));
  if (data && "error" in data) throw new BrandWorkEmailVerificationError(data.error);
  if (!data || !("status" in data)) {
    throw new BrandWorkEmailVerificationError("verification_unavailable");
  }
  return data;
}

export async function requestBrandWorkEmailVerification(
  client: SupabaseClient<Database>,
  profileID: string,
): Promise<void> {
  const result = await invoke(client, { action: "send", profile_id: profileID });
  if (result.status !== "sent") {
    throw new BrandWorkEmailVerificationError("verification_unavailable");
  }
}

export async function consumeBrandWorkEmailVerification(
  client: SupabaseClient<Database>,
  token: string,
): Promise<void> {
  const result = await invoke(client, { action: "verify", token });
  if (result.status !== "verified") {
    throw new BrandWorkEmailVerificationError("invalid_challenge");
  }
}

export function brandWorkEmailVerificationMessage(
  code: BrandWorkEmailVerificationErrorCode,
): string {
  switch (code) {
    case "auth_required":
      return "Sign in to the Cosign account that requested this email, then retry. The verification link does not change your current session.";
    case "provider_not_configured":
      return "Work-email delivery is not configured for this environment. Your saved Brand setup is unchanged.";
    case "rate_limited":
      return "Too many verification requests were made. Wait a little while before requesting another link.";
    case "email_changed":
      return "The saved work email changed. Review your Brand details and request a new link.";
    case "already_verified":
      return "This work email is already verified. Return to Brand setup to finish.";
    case "invalid_challenge":
      return "This verification link is invalid, expired, or has already been used. Request a new link from Brand setup.";
    case "delivery_failed":
      return "The verification email could not be delivered. Your saved Brand setup is unchanged; try again later.";
    case "verification_unavailable":
      return "Work-email verification is temporarily unavailable. Your saved Brand setup is unchanged; try again later.";
  }
}

export function brandWorkEmailVerificationErrorCode(
  error: unknown,
): BrandWorkEmailVerificationErrorCode {
  return error instanceof BrandWorkEmailVerificationError
    ? error.code
    : "verification_unavailable";
}

