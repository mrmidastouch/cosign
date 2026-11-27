const stagingProjectHost = "uezrfdruqotvwzlzglqi.supabase.co";
const loopbackHosts = new Set(["localhost", "127.0.0.1"]);
const statePattern = /^[A-Za-z0-9_-]{43}$/;

export function instagramConnectionPreviewAllowed({
  enabled,
  backendEnvironment,
  siteOrigin,
  supabaseURL,
}) {
  if (enabled !== "true" || !["development", "staging"].includes(backendEnvironment)) return false;
  let site;
  let supabase;
  try {
    site = new URL(siteOrigin);
    supabase = new URL(supabaseURL);
  } catch {
    return false;
  }
  if (site.username || site.password || site.pathname !== "/" || site.search || site.hash
      || supabase.username || supabase.password || supabase.pathname !== "/"
      || supabase.search || supabase.hash || supabase.protocol !== "https:"
      || supabase.hostname !== stagingProjectHost) return false;
  const loopbackSite = loopbackHosts.has(site.hostname) && site.protocol === "http:";
  if (backendEnvironment === "development") return loopbackSite;
  return site.protocol === "https:" && !loopbackHosts.has(site.hostname);
}

export function parseInstagramWebAuthorizationURL(value, supabaseURL, now = Date.now()) {
  if (!value || typeof value !== "object" || Array.isArray(value)
      || value.ok !== true || value.completion_surface !== "web"
      || typeof value.state !== "string" || !statePattern.test(value.state)
      || typeof value.expires_at !== "string") return null;
  const expiresAt = Date.parse(value.expires_at);
  if (!Number.isFinite(expiresAt) || expiresAt <= now || expiresAt > now + 11 * 60_000) return null;

  let authorize;
  let project;
  try {
    authorize = new URL(value.authorization_url);
    project = new URL(supabaseURL);
  } catch {
    return null;
  }
  const expectedCallback = new URL("/functions/v1/instagram-connection/callback", project).href;
  const required = ["client_id", "redirect_uri", "response_type", "scope", "state", "enable_fb_login"];
  if (authorize.protocol !== "https:" || authorize.hostname !== "www.instagram.com"
      || authorize.pathname !== "/oauth/authorize" || authorize.username || authorize.password
      || authorize.hash || [...authorize.searchParams.keys()].some((key) => !required.includes(key))
      || required.some((key) => authorize.searchParams.getAll(key).length !== 1)
      || !/^\d{1,32}$/.test(authorize.searchParams.get("client_id") ?? "")
      || authorize.searchParams.get("redirect_uri") !== expectedCallback
      || authorize.searchParams.get("response_type") !== "code"
      || authorize.searchParams.get("scope") !== "instagram_business_basic"
      || authorize.searchParams.get("state") !== value.state
      || authorize.searchParams.get("enable_fb_login") !== "false") return null;
  return { authorizationURL: authorize.href, state: value.state, expiresAt };
}

export function parseInstagramConnectionCompletion(provider, result) {
  if (provider !== "instagram") return null;
  if (["connected", "cancelled", "failed"].includes(result)) return result;
  return null;
}

export function parseInstagramDisconnectResponse(value, connectionID) {
  if (!value || typeof value !== "object" || Array.isArray(value) || value.ok !== true
      || !value.connection || typeof value.connection !== "object"
      || value.connection.id !== connectionID
      || !["disconnected", "revoked"].includes(value.connection.state)
      || value.provider_revocation !== "user_action_required") return null;
  return { state: value.connection.state, providerRevocation: value.provider_revocation };
}

export function instagramConnectionErrorMessage(code) {
  switch (code) {
    case "auth_required": return "Sign in again before connecting Instagram.";
    case "provider_not_configured": return "Instagram linking isn’t enabled here yet.";
    case "origin_not_allowed": return "Instagram linking isn’t configured for this website address yet.";
    case "creator_required": return "Finish Creator setup before connecting Instagram.";
    case "rate_limited": return "Too many connection attempts. Wait a little and try again.";
    case "account_already_linked": return "That Instagram account is linked to another Cosign account.";
    case "authorization_expired": return "Instagram sign-in expired. Start again to connect your account.";
    case "connection_unavailable": return "Cosign couldn’t confirm the Instagram change. Try again.";
    default: return "Cosign couldn’t confirm the Instagram change. Check your connection and try again.";
  }
}
