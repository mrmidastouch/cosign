const statePattern = /^[A-Za-z0-9_-]{43}$/;
const challengePattern = /^[A-Za-z0-9_-]{43}$/;
const requiredScopes = [
  "https://www.googleapis.com/auth/youtube.readonly",
  "https://www.googleapis.com/auth/yt-analytics.readonly",
];

export function parseYouTubeWebAuthorization(value, supabaseURL, now = Date.now()) {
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
  const expectedRedirect = new URL("/functions/v1/youtube-connection/callback", project).href;
  const params = ["client_id", "redirect_uri", "response_type", "scope", "state",
    "code_challenge", "code_challenge_method", "access_type", "prompt", "include_granted_scopes"];
  const scopes = authorize.searchParams.get("scope")?.split(" ") ?? [];
  if (authorize.protocol !== "https:" || authorize.hostname !== "accounts.google.com"
      || authorize.pathname !== "/o/oauth2/v2/auth" || authorize.username || authorize.password
      || authorize.port || authorize.hash
      || [...authorize.searchParams.keys()].some((key) => !params.includes(key))
      || params.some((key) => authorize.searchParams.getAll(key).length !== 1)
      || !(authorize.searchParams.get("client_id") ?? "").endsWith(".apps.googleusercontent.com")
      || authorize.searchParams.get("redirect_uri") !== expectedRedirect
      || authorize.searchParams.get("response_type") !== "code"
      || authorize.searchParams.get("state") !== value.state
      || scopes.length !== requiredScopes.length
      || requiredScopes.some((scope) => !scopes.includes(scope))
      || authorize.searchParams.get("code_challenge_method") !== "S256"
      || !challengePattern.test(authorize.searchParams.get("code_challenge") ?? "")
      || authorize.searchParams.get("access_type") !== "offline"
      || !["consent", "consent select_account"].includes(authorize.searchParams.get("prompt"))
      || authorize.searchParams.get("include_granted_scopes") !== "false") return null;
  return { authorizationURL: authorize.href, state: value.state, expiresAt };
}

export function parseYouTubeWebCompletion(value, expectedState) {
  if (!value || typeof value !== "object" || Array.isArray(value)
      || value.ok !== true || !value.connection || typeof value.connection !== "object"
      || value.connection.platform !== "youtube"
      || !["connected", "sync_pending", "healthy", "permission_limited"].includes(value.connection.state)
      || typeof value.connection.id !== "string"
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value.connection.id)
      || typeof value.connection.ownership_verified_at !== "string"
      || !Number.isFinite(Date.parse(value.connection.ownership_verified_at))
      || typeof expectedState !== "string" || !statePattern.test(expectedState)) return null;
  return { connectionID: value.connection.id };
}

export function parseYouTubeChannelOptions(value) {
  if (!value || value.ok !== true || !Array.isArray(value.channels)
      || value.channels.length < 2 || value.channels.length > 200) return null;
  const ids = new Set();
  for (const channel of value.channels) {
    if (!channel || typeof channel.channel_id !== "string"
        || !/^[A-Za-z0-9_-]{1,64}$/.test(channel.channel_id)
        || typeof channel.display_name !== "string"
        || !channel.display_name.trim() || channel.display_name.length > 120
        || ids.has(channel.channel_id)) return null;
    ids.add(channel.channel_id);
  }
  return value.channels.map(({ channel_id, display_name }) => ({ id: channel_id, name: display_name.trim() }));
}
