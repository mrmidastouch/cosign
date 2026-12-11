import test from "node:test";
import assert from "node:assert/strict";
import {
  apnsHostForEnvironment,
  buildGenericPushPayload,
  classifyAPNsResponse,
  createAPNsProviderToken,
  importAPNsPrivateKey,
  isPushDeliveryTargetAllowed,
  sendAPNsRequest,
} from "../../_shared/apns-delivery.mjs";

const notificationID = "d1000000-0000-4000-8000-000000000001";
const campaignID = "d2000000-0000-4000-8000-000000000001";
const dealID = "d3000000-0000-4000-8000-000000000001";
const productionProject = "https://hecmarjdbxnconcipnxp.supabase.co";
const stagingProject = "https://uezrfdruqotvwzlzglqi.supabase.co";

test("push delivery is pinned to the matching Supabase and APNs environments", () => {
  const allowed = (enabled, backendEnvironment, supabaseURL, apnsEnvironment) =>
    isPushDeliveryTargetAllowed({ enabled, backendEnvironment, supabaseURL, apnsEnvironment });
  assert.equal(allowed(true, "staging", stagingProject, "development"), true);
  assert.equal(allowed(true, "staging", stagingProject, "production"), false);
  assert.equal(allowed(true, "staging", productionProject, "development"), false);
  assert.equal(allowed(true, "staging", "https://other-project.supabase.co", "development"), false);
  assert.equal(allowed(true, "production", productionProject, "production"), true);
  assert.equal(allowed(true, "production", productionProject, "development"), false);
  assert.equal(allowed(true, "production", stagingProject, "production"), false);
  assert.equal(allowed(false, "production", productionProject, "production"), false);
  assert.equal(allowed(true, "staging", "http://uezrfdruqotvwzlzglqi.supabase.co", "development"), false);
  assert.equal(allowed(true, "staging", "https://user:pass@uezrfdruqotvwzlzglqi.supabase.co", "development"), false);
  assert.equal(allowed(true, "staging", "https://uezrfdruqotvwzlzglqi.supabase.co:8443", "development"), false);
  assert.equal(allowed(true, "staging", "https://uezrfdruqotvwzlzglqi.supabase.co/other", "development"), false);
  assert.equal(allowed(true, "production", "https://hecmarjdbxnconcipnxp.supabase.co:8443", "production"), false);
});

test("push payload preserves exact internal route while keeping copy generic", () => {
  const payload = buildGenericPushPayload({
    notificationID,
    eventType: "private_message",
    targetPath: "/deals/9d000000-0000-4000-8000-000000000001/messages",
    campaignID,
    dealID,
  });
  assert.deepEqual(payload, {
    aps: { alert: { title: "New message", body: "You have a new message." }, sound: "default" },
    cosign: {
      notification_id: notificationID,
      event_type: "private_message",
      campaign_id: campaignID,
      deal_id: dealID,
      target_path: "/deals/9d000000-0000-4000-8000-000000000001/messages",
    },
  });
  const allEvents = [
    "private_message", "campaign_announcement", "campaign_room_message",
    "application_accepted", "application_under_review", "application_passed",
    "campaign_outreach_response",
    "completion_submitted", "completion_approved", "new_application", "deliverable_submitted",
    "revision_requested", "deliverable_approved", "contract_for_review", "creator_friend_message",
    "circle_invite", "support_ticket_reply",
  ];
  const campaignlessEvents = new Set([
    "creator_friend_message", "circle_invite", "support_ticket_reply",
  ]);
  for (const eventType of allEvents) {
    assert.ok(buildGenericPushPayload({
      notificationID, eventType, targetPath: "/app",
      campaignID: campaignlessEvents.has(eventType) ? null : campaignID,
      dealID: null,
    }));
  }
  for (const eventType of campaignlessEvents) {
    assert.deepEqual(buildGenericPushPayload({
      notificationID, eventType, targetPath: "/app",
      campaignID: null, dealID: null,
    }).cosign, {
      notification_id: notificationID,
      event_type: eventType,
      campaign_id: null,
      deal_id: null,
      target_path: "/app",
    });
    assert.equal(buildGenericPushPayload({
      notificationID, eventType, targetPath: "/app", campaignID, dealID: null,
    }), null, `${eventType} must not be attached to campaign/deal metadata`);
  }
  assert.equal(buildGenericPushPayload({
    notificationID, eventType: "private_message", targetPath: "/app",
    campaignID: null, dealID,
  }), null, "Campaign notifications still require their campaign identifier");
  const passedApplication = buildGenericPushPayload({
    notificationID, eventType: "application_passed", targetPath: "/app",
    campaignID, dealID: null,
  });
  assert.deepEqual(passedApplication.aps.alert, {
    title: "Application update",
    body: "Your campaign application status changed.",
  });
  for (const invalidPath of [
    "https://attacker.example/app", "//attacker.example/app", "/\\attacker",
    "/app\nAuthorization: Bearer secret", "/" + "x".repeat(512),
  ]) {
    assert.equal(buildGenericPushPayload({ notificationID, eventType: "private_message", targetPath: invalidPath, campaignID, dealID }), null);
  }
  assert.equal(buildGenericPushPayload({ notificationID, eventType: "unknown", targetPath: "/app", campaignID, dealID }), null);
  assert.equal(buildGenericPushPayload({ notificationID, eventType: "toString", targetPath: "/app", campaignID, dealID }), null);
  assert.equal(buildGenericPushPayload({ notificationID: "bad-id", eventType: "private_message", targetPath: "/app", campaignID, dealID }), null);
  assert.equal(buildGenericPushPayload({ notificationID, eventType: "private_message", targetPath: "/app", campaignID: "bad-id", dealID }), null);
  assert.equal(buildGenericPushPayload({ notificationID, eventType: "private_message", targetPath: "/app", campaignID, dealID: "bad-id" }), null);
});

test("APNs response mapping retries transient failures and invalidates dead tokens", () => {
  assert.deepEqual(classifyAPNsResponse(200), { outcome: "delivered", errorCode: null });
  assert.deepEqual(classifyAPNsResponse(410, "Unregistered"), { outcome: "invalidated", errorCode: "device_unregistered" });
  assert.deepEqual(classifyAPNsResponse(400, "BadDeviceToken"), { outcome: "invalidated", errorCode: "device_unregistered" });
  assert.deepEqual(classifyAPNsResponse(400, "DeviceTokenNotForTopic"), { outcome: "invalidated", errorCode: "device_unregistered" });
  assert.deepEqual(classifyAPNsResponse(429), { outcome: "retry", errorCode: "rate_limited" });
  assert.deepEqual(classifyAPNsResponse(503), { outcome: "retry", errorCode: "provider_unavailable" });
  assert.deepEqual(classifyAPNsResponse(403, "InvalidProviderToken"), { outcome: "failed", errorCode: "provider_rejected" });
});

test("APNs request uses the correct topic and collapse identifier and handles token invalidation", async () => {
  let sentRequest;
  const fetchImplementation = async (url, options) => {
    sentRequest = { url, options };
    return new Response(JSON.stringify({ reason: "Unregistered" }), {
      status: 410, headers: { "content-type": "application/json" },
    });
  };
  const result = await sendAPNsRequest({
    fetchImplementation,
    host: "api.sandbox.push.apple.com",
    deviceToken: "a".repeat(64),
    bundleID: "com.join-cosign.ios",
    payload: { aps: { alert: "Update" } },
    providerToken: "signed-provider-token",
    notificationID,
  });
  assert.equal(sentRequest.url, `https://api.sandbox.push.apple.com/3/device/${"a".repeat(64)}`);
  assert.equal(sentRequest.options.headers["apns-topic"], "com.join-cosign.ios");
  assert.equal(sentRequest.options.headers["apns-push-type"], "alert");
  assert.equal(sentRequest.options.headers["apns-priority"], "10");
  assert.equal(sentRequest.options.headers["apns-collapse-id"], notificationID);
  assert.deepEqual(result, { outcome: "invalidated", errorCode: "device_unregistered" });
});

test("APNs provider token is an ES256 JWT signed by the imported P-256 key", async () => {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"],
  );
  const exported = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pemBody = Buffer.from(exported).toString("base64").match(/.{1,64}/g).join("\n");
  const imported = await importAPNsPrivateKey(
    `-----BEGIN PRIVATE KEY-----\n${pemBody}\n-----END PRIVATE KEY-----`,
  );
  const now = Date.UTC(2026, 9, 23, 12, 0, 0);
  const jwt = await createAPNsProviderToken({
    privateKey: imported, keyID: "ABCDEFGHIJ", teamID: "1234567890", now,
  });
  const [headerPart, payloadPart, signaturePart] = jwt.split(".");
  const decodePart = (part) => JSON.parse(Buffer.from(part.replace(/-/g, "+").replace(/_/g, "/"), "base64").toString());
  assert.deepEqual(decodePart(headerPart), { alg: "ES256", kid: "ABCDEFGHIJ" });
  assert.deepEqual(decodePart(payloadPart), { iss: "1234567890", iat: Math.floor(now / 1000) });
  assert.equal(Buffer.from(signaturePart.replace(/-/g, "+").replace(/_/g, "/"), "base64").length, 64);
  assert.equal(await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" }, pair.publicKey,
    Buffer.from(signaturePart.replace(/-/g, "+").replace(/_/g, "/"), "base64"),
    new TextEncoder().encode(`${headerPart}.${payloadPart}`),
  ), true);
});

test("APNs hosts are selected by registered token environment", () => {
  assert.equal(apnsHostForEnvironment("development"), "api.sandbox.push.apple.com");
  assert.equal(apnsHostForEnvironment("production"), "api.push.apple.com");
  assert.equal(apnsHostForEnvironment("unknown"), null);
});
