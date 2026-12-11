const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const confirmationPhrase = "DELETE MY COSIGN ACCOUNT";
const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";

export function parseAccountLifecycleBody(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const { action, request_id: requestID, confirmation } = value;
  if (action === "deletion-status") {
    return Object.keys(value).length === 1 ? { action } : null;
  }
  if (!["export", "request-deletion", "confirm-deletion", "cancel-deletion"].includes(action)) {
    return null;
  }
  if (typeof requestID !== "string" || !uuidPattern.test(requestID)) return null;
  if (action === "confirm-deletion") {
    if (confirmation !== confirmationPhrase || Object.keys(value).length !== 3) return null;
    return { action, request_id: requestID, confirmation };
  }
  if (Object.keys(value).length !== 2) return null;
  return { action, request_id: requestID };
}

export function configuredAccountLifecycleOrigin(value) {
  if (!value) return null;
  try {
    const parsed = new URL(value);
    const loopback = ["localhost", "127.0.0.1"].includes(parsed.hostname);
    if ((!loopback && parsed.protocol !== "https:")
      || (loopback && !["http:", "https:"].includes(parsed.protocol))
      || parsed.username || parsed.password || parsed.pathname !== "/"
      || parsed.search || parsed.hash) return null;
    return parsed.origin;
  } catch {
    return null;
  }
}

export function accountLifecycleEnvironmentAllowed({
  backendEnvironment,
  siteOrigin,
  supabaseURL,
  featureEnabled,
}) {
  if (featureEnabled !== "true" || !siteOrigin || !supabaseURL) return false;
  let site;
  let supabase;
  try {
    site = new URL(siteOrigin);
    supabase = new URL(supabaseURL);
  } catch {
    return false;
  }
  if (supabase.hostname === "hecmarjdbxnconcipnxp.supabase.co") return false;
  const localPair = backendEnvironment === "development"
    && ["localhost", "127.0.0.1"].includes(site.hostname)
    && ["localhost", "127.0.0.1"].includes(supabase.hostname);
  const stagingPair = backendEnvironment === "staging"
    && site.protocol === "https:"
    && !["localhost", "127.0.0.1"].includes(site.hostname)
    && supabase.protocol === "https:"
    && supabase.hostname === stagingSupabaseHost;
  return localPair || stagingPair;
}

export function accountLifecycleErrorResponse(message) {
  if (message === "authentication_required" || message === "auth_invalid") {
    return { code: "auth_required", status: 401 };
  }
  if (message === "invalid_export_request" || message === "invalid_deletion_request"
    || message === "invalid_deletion_confirmation") {
    return { code: "invalid_request", status: 400 };
  }
  if (message === "account_deletion_reauthentication_required") {
    return { code: "reauthentication_required", status: 403 };
  }
  if (message === "active_deletion_request_exists") {
    return { code: "active_request_exists", status: 409 };
  }
  if (message === "deletion_request_cancelled") {
    return { code: "request_cancelled", status: 409 };
  }
  if (message === "account_deletion_cancellation_window_closed") {
    return { code: "cancellation_window_closed", status: 409 };
  }
  if (message === "deletion_request_unavailable") {
    return { code: "request_unavailable", status: 404 };
  }
  if (message === "export_request_unavailable") {
    return { code: "request_unavailable", status: 404 };
  }
  return { code: "account_lifecycle_unavailable", status: 503 };
}

export const accountLifecycleConfirmationPhrase = confirmationPhrase;
