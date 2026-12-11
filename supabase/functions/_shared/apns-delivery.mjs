const productionSupabaseHost = "hecmarjdbxnconcipnxp.supabase.co";
const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";

const copyByEvent = Object.freeze({
  private_message: ["New message", "You have a new message."],
  campaign_announcement: ["Campaign announcement", "A campaign update is waiting."],
  campaign_room_message: ["Campaign message", "There is a new campaign message."],
  application_accepted: ["Application accepted", "You have been selected for a campaign."],
  application_under_review: ["Application update", "A Brand is reviewing your application."],
  application_passed: ["Application update", "Your campaign application status changed."],
  campaign_outreach_response: ["Creator response", "A Creator replied to your outreach."],
  completion_submitted: ["Work marked complete", "A Creator marked the work complete."],
  completion_approved: ["Work approved", "The Brand approved your completed work."],
  new_application: ["New application", "A Creator applied to your campaign."],
  deliverable_submitted: ["Delivery submitted", "A Creator submitted work for review."],
  revision_requested: ["Revision requested", "A Brand requested changes to your work."],
  deliverable_approved: ["Delivery approved", "The Brand approved your work."],
  contract_for_review: ["Contract ready to review", "A campaign agreement is ready for your review."],
  creator_friend_message: ["New community message", "A friend sent you a message."],
  friend_request: ["Friend request", "A Creator wants to connect with you."],
  friend_accepted: ["Friend request accepted", "You’re now connected on Cosign."],
  circle_invite: ["Circle invitation", "You have been invited to a Circle."],
  circle_mention: ["Circle mention", "A Creator mentioned you in a Circle."],
  support_ticket_reply: ["Support replied", "There is a reply to your support request."],
});

// These notifications are intentionally not attached to a campaign or deal.
// Keep this list aligned with the database event/source constraints.
const campaignlessEventTypes = new Set([
  "creator_friend_message",
  "friend_request",
  "friend_accepted",
  "circle_invite",
  "circle_mention",
  "support_ticket_reply",
]);

export function isPushDeliveryTargetAllowed({
  enabled,
  backendEnvironment,
  supabaseURL,
  apnsEnvironment,
}) {
  if (enabled !== true || typeof backendEnvironment !== "string"
      || typeof apnsEnvironment !== "string" || typeof supabaseURL !== "string") return false;
  let parsed;
  try {
    parsed = new URL(supabaseURL);
  } catch {
    return false;
  }
  if (parsed.protocol !== "https:" || parsed.username || parsed.password
      || parsed.port || parsed.pathname !== "/" || parsed.search || parsed.hash) return false;
  if (backendEnvironment === "staging") {
    return parsed.hostname === stagingSupabaseHost && apnsEnvironment === "development";
  }
  return backendEnvironment === "production"
    && parsed.hostname === productionSupabaseHost
    && apnsEnvironment === "production";
}

export function buildGenericPushPayload({
  notificationID,
  eventType,
  targetPath,
  campaignID,
  dealID,
}) {
  const campaignless = campaignlessEventTypes.has(eventType);
  if (typeof notificationID !== "string"
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(notificationID)
      || (campaignless
        ? campaignID !== null || dealID !== null
        : typeof campaignID !== "string"
          || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(campaignID))
      || (dealID !== null && (typeof dealID !== "string"
        || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(dealID)))
      || typeof targetPath !== "string" || targetPath.length < 1 || targetPath.length > 512
      || !targetPath.startsWith("/") || targetPath.startsWith("//")
      || targetPath.includes("\\") || /[\u0000-\u001f\u007f]/.test(targetPath)
      || !Object.hasOwn(copyByEvent, eventType)) return null;
  let parsed;
  try {
    parsed = new URL(targetPath, "https://cosign.invalid");
  } catch {
    return null;
  }
  if (parsed.origin !== "https://cosign.invalid") return null;
  const [title, body] = copyByEvent[eventType];
  return {
    aps: { alert: { title, body }, sound: "default" },
    cosign: {
      notification_id: notificationID,
      event_type: eventType,
      campaign_id: campaignID,
      deal_id: dealID,
      target_path: `${parsed.pathname}${parsed.search}${parsed.hash}`,
    },
  };
}

export function classifyAPNsResponse(status, reason = null) {
  const normalizedReason = typeof reason === "string" ? reason : "";
  if (status === 200) return { outcome: "delivered", errorCode: null };
  if (status === 410 || ["Unregistered", "BadDeviceToken", "DeviceTokenNotForTopic"].includes(normalizedReason)) {
    return { outcome: "invalidated", errorCode: "device_unregistered" };
  }
  if (status === 408) return { outcome: "retry", errorCode: "timeout" };
  if (status === 429) return { outcome: "retry", errorCode: "rate_limited" };
  if (status >= 500 && status <= 599) {
    return { outcome: "retry", errorCode: "provider_unavailable" };
  }
  return { outcome: "failed", errorCode: "provider_rejected" };
}

function encodeBase64URL(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function decodeBase64(value) {
  const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
  const binary = atob(normalized);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

export async function importAPNsPrivateKey(pem) {
  if (typeof pem !== "string" || !pem.includes("BEGIN PRIVATE KEY")) {
    throw new Error("invalid_apns_private_key");
  }
  const encoded = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  if (!/^[A-Za-z0-9+/=]+$/.test(encoded)) throw new Error("invalid_apns_private_key");
  const key = await crypto.subtle.importKey(
    "pkcs8", decodeBase64(encoded), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"],
  );
  if (key.algorithm.namedCurve !== "P-256") throw new Error("invalid_apns_private_key");
  return key;
}

export async function createAPNsProviderToken({ privateKey, keyID, teamID, now = Date.now() }) {
  if (!privateKey || typeof keyID !== "string" || !/^[A-Z0-9]{10}$/.test(keyID)
      || typeof teamID !== "string" || !/^[A-Z0-9]{10}$/.test(teamID)
      || !Number.isFinite(now)) throw new Error("invalid_apns_provider_configuration");
  const header = encodeBase64URL(new TextEncoder().encode(JSON.stringify({ alg: "ES256", kid: keyID })));
  const payload = encodeBase64URL(new TextEncoder().encode(JSON.stringify({
    iss: teamID,
    iat: Math.floor(now / 1000),
  })));
  const unsigned = `${header}.${payload}`;
  const signature = new Uint8Array(await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" }, privateKey, new TextEncoder().encode(unsigned),
  ));
  if (signature.length !== 64) throw new Error("invalid_apns_signature");
  return `${unsigned}.${encodeBase64URL(signature)}`;
}

export function apnsHostForEnvironment(environment) {
  if (environment === "development") return "api.sandbox.push.apple.com";
  if (environment === "production") return "api.push.apple.com";
  return null;
}

export async function sendAPNsRequest({
  fetchImplementation = fetch,
  host,
  deviceToken,
  bundleID,
  payload,
  providerToken,
  notificationID,
}) {
  if (!host || !/^[0-9a-f]{64,512}$/i.test(deviceToken)
      || typeof bundleID !== "string" || !/^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$/.test(bundleID)
      || typeof providerToken !== "string" || !providerToken
      || typeof notificationID !== "string" || notificationID.length > 64) {
    return { outcome: "failed", errorCode: "provider_rejected" };
  }
  let response;
  try {
    response = await fetchImplementation(`https://${host}/3/device/${deviceToken}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${providerToken}`,
        "content-type": "application/json",
        "apns-topic": bundleID,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-collapse-id": notificationID,
      },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(10_000),
    });
  } catch (error) {
    const timedOut = error instanceof DOMException
      && (error.name === "TimeoutError" || error.name === "AbortError");
    return { outcome: "retry", errorCode: timedOut ? "timeout" : "network_error" };
  }
  let reason = null;
  if (!response.ok) {
    const body = await response.text().catch(() => "");
    if (body.length <= 4096) {
      try {
        const parsed = JSON.parse(body);
        if (typeof parsed.reason === "string") reason = parsed.reason;
      } catch {
        // Keep malformed provider response details out of logs and job rows.
      }
    }
  }
  return classifyAPNsResponse(response.status, reason);
}
