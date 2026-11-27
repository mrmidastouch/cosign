const stagingProjectHost = "uezrfdruqotvwzlzglqi.supabase.co";
const loopbackHosts = new Set(["localhost", "127.0.0.1"]);
const statePattern = /^[A-Za-z0-9_-]{43}$/;

export function tiktokConnectionPreviewAllowed({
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

export function parseTikTokWebAuthorizationURL(
  value,
  supabaseURL,
  now = Date.now(),
  requiredScopes = ["user.info.basic"],
) {
  if (!value || typeof value !== "object" || Array.isArray(value)
      || value.ok !== true || typeof value.state !== "string"
      || !statePattern.test(value.state) || typeof value.expires_at !== "string") return null;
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
  const expectedCallback = new URL("/functions/v1/tiktok-connection", project).href;
  const required = ["client_key", "response_type", "scope", "redirect_uri", "state", "disable_auto_auth"];
  const scopes = authorize?.searchParams.get("scope")?.split(",").filter(Boolean) ?? [];
  if (authorize.protocol !== "https:" || authorize.hostname !== "www.tiktok.com"
      || authorize.pathname !== "/v2/auth/authorize/" || authorize.username || authorize.password
      || authorize.hash || [...authorize.searchParams.keys()].some((key) => !required.includes(key))
      || required.some((key) => authorize.searchParams.getAll(key).length !== 1)
      || !authorize.searchParams.get("client_key")
      || authorize.searchParams.get("response_type") !== "code"
      || !Array.isArray(requiredScopes) || requiredScopes.length === 0
      || new Set(requiredScopes).size !== requiredScopes.length
      || scopes.length !== requiredScopes.length
      || scopes.some((scope, index) => scope !== requiredScopes[index])
      || authorize.searchParams.get("redirect_uri") !== expectedCallback
      || authorize.searchParams.get("state") !== value.state
      || authorize.searchParams.get("disable_auto_auth") !== "1") return null;
  return { authorizationURL: authorize.href, state: value.state, expiresAt };
}

export function parseTikTokConnectionCompletion(provider, result) {
  if (provider !== "tiktok") return null;
  if (["connected", "cancelled", "failed"].includes(result)) return result;
  return null;
}

export function parseTikTokDisconnectResponse(value, connectionID) {
  if (!value || typeof value !== "object" || Array.isArray(value) || value.ok !== true
      || !value.connection || typeof value.connection !== "object"
      || value.connection.id !== connectionID
      || !["disconnected", "revoked"].includes(value.connection.state)
      || !["complete", "pending", "not_required"].includes(value.provider_revocation)) return null;
  return {
    state: value.connection.state,
    providerRevocation: value.provider_revocation,
  };
}

export function tiktokConnectionErrorMessage(code) {
  switch (code) {
    case "auth_required": return "Sign in again before connecting TikTok.";
    case "provider_not_configured": return "TikTok linking isn’t enabled here yet.";
    case "origin_not_allowed": return "TikTok linking isn’t configured for this website address yet.";
    case "creator_required": return "Finish Creator setup before connecting TikTok.";
    case "rate_limited": return "Too many connection attempts. Wait a little and try again.";
    case "account_already_linked": return "That TikTok account is linked to another Cosign account.";
    case "revocation_pending": return "TikTok access is still being removed. Try again shortly.";
    case "authorization_expired": return "TikTok sign-in expired. Start again to connect your account.";
    case "permission_required": return "Allow video analytics in TikTok to see your performance here.";
    default: return "Cosign couldn’t confirm the TikTok change. Check your connection and try again.";
  }
}
