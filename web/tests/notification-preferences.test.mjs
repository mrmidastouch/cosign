import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  notificationPreferencesBackHref,
  notificationPreferencesHref,
} from "../src/lib/notification-preferences-route.ts";
import {
  CombinedNotificationSaveUnavailable,
  isValidNotificationCategoryPreferences,
  loadNotificationPreferencesForOwner,
  loadMyNotificationPreferences,
  notificationPreferenceCategories,
  parseNotificationPreferenceRow,
  saveNotificationPreferencesForOwner,
  saveMyNotificationPreferences,
} from "../src/lib/supabase/notification-preferences.ts";

const settingsUI = readFileSync(new URL(
  "../src/components/settings/notification-preferences.tsx", import.meta.url,
), "utf8");
const settingsRoute = readFileSync(new URL(
  "../src/app/settings/notifications/page.tsx", import.meta.url,
), "utf8");

test("notification settings distinguish available in-app alerts from pending push delivery", () => {
  assert.match(settingsUI, /In-app notifications are available\./);
  assert.match(settingsUI, /Email and push delivery aren’t set up yet\./);
  assert.match(settingsUI, /Email won’t be sent until the sender and delivery worker are configured\./);
  assert.match(settingsUI, /Push won’t be delivered until APNs is configured and this device is registered\./);
  assert.match(settingsUI, /Saving your preference doesn’t enable delivery yet\./);
  assert.match(settingsUI, /In-app notifications remain available\./);
  assert.doesNotMatch(settingsUI, /Push delivery starts after a device is registered/);
});

test("a combined save retains its exact owner-scoped attempt after reload", () => {
  assert.match(settingsUI, /notification-settings:v1:\$\{expectedUserId\.toLowerCase\(\)\}:\$\{role\}/);
  assert.match(settingsUI, /setAttempt\(saveAttempt\)/);
  assert.match(settingsUI, /sessionStorage\.setItem\(attemptKey, JSON\.stringify\(saveAttempt\)\)[\s\S]+await services\.save\(\{ \.\.\.saveAttempt, role \}\)/);
  assert.match(settingsUI, /const pending = restoreAttempt \? stored : null;\s*showDraft\(pending \?\? next\);\s*setAttempt\(pending\);/);
  assert.match(settingsUI, /newestKnown\.version > confirmed\.version/);
});

test("notification settings bind the form and async work to the routed account", () => {
  assert.match(settingsRoute, /key=\{`\$\{user\.id\}:\$\{role\}`\}/);
  assert.match(settingsRoute, /expectedUserId=\{user\.id\}/);
  assert.match(settingsUI, /captureOwnerAccessToken\(client, expectedUserId\)/);
  assert.match(settingsUI, /createOwnerAccessClient\(/);
  assert.match(settingsUI, /new AuthenticatedOwnerFence\(\)/);
  assert.match(settingsUI, /userId\?\.toLowerCase\(\) === expectedUserId\.toLowerCase\(\)/);
  assert.match(settingsUI, /ownerFence\.isCurrent\(read, expectedUserId\)/);
  assert.match(settingsUI, /setAttempt\(null\)/);
});

const creatorCategories = {
  campaigns: true,
  deals: true,
  payments: false,
  community: true,
  progression: false,
  support: true,
};
const brandCategories = {
  campaigns: true,
  deals: false,
  payments: true,
  support: true,
};
const savedAt = "2026-09-26T12:00:00.000Z";

test("Brand notification Preferences keeps the selected workspace on entry and return", () => {
  const workspaceId = "e4000000-0000-0000-0000-000000000002";
  assert.equal(notificationPreferencesHref("brand", workspaceId),
    `/settings/notifications?role=brand&workspace=${workspaceId}`);
  assert.equal(notificationPreferencesBackHref("brand", workspaceId),
    `/brand/notifications?workspace=${workspaceId}`);
  assert.equal(notificationPreferencesBackHref("creator", workspaceId), "/notifications");
  assert.equal(notificationPreferencesHref("brand", "/attacker.example"),
    "/settings/notifications?role=brand");
  assert.equal(notificationPreferencesBackHref("brand", "/attacker.example"),
    "/brand/notifications");
});

function clientWith({
  row = { push_enabled: false, category_preferences: creatorCategories,
    version: 0, updated_at: null },
  data = [row], emailData = [{ email_enabled: false,
    version: row.version, updated_at: row.updated_at }],
  error = null, emailError = null, legacy = false,
  user = { id: "e1000000-0000-0000-0000-000000000001" },
} = {}) {
  const calls = [];
  return {
    calls,
    auth: { getUser: async () => ({ data: { user }, error: null }) },
    rpc: async (name, args) => {
      calls.push([name, args]);
      if (name === "get_my_notification_settings" || name === "save_my_notification_settings_for_owner") {
        if (legacy) return { data: null, error: { code: "PGRST202" } };
        return { data: Array.isArray(data) ? data.map((record) =>
          ({ email_enabled: emailData[0]?.email_enabled, ...record })) : data, error };
      }
      return name === "get_my_notification_email_preference"
        || name === "save_my_notification_email_preference_for_owner"
        ? { data: emailData, error: emailError }
        : { data, error };
    },
  };
}

test("role category definitions match the server's exact preference shapes", () => {
  assert.deepEqual(notificationPreferenceCategories.creator.map(({ key }) => key),
    ["campaigns", "deals", "payments", "community", "progression", "support"]);
  assert.deepEqual(notificationPreferenceCategories.brand.map(({ key }) => key),
    ["campaigns", "deals", "payments", "support"]);
  assert.equal(isValidNotificationCategoryPreferences("creator", creatorCategories), true);
  assert.equal(isValidNotificationCategoryPreferences("brand", brandCategories), true);
  assert.equal(isValidNotificationCategoryPreferences("brand", creatorCategories), false);
  assert.equal(isValidNotificationCategoryPreferences("creator", {
    ...creatorCategories, unknown: true,
  }), false);
  assert.equal(isValidNotificationCategoryPreferences("creator", {
    ...creatorCategories, deals: "yes",
  }), false);
});

test("accepts the unconfigured, opted-out state and a versioned saved state", () => {
  assert.deepEqual(parseNotificationPreferenceRow("creator", {
    push_enabled: false, category_preferences: creatorCategories,
    version: 0, updated_at: null,
  }), {
    role: "creator", pushEnabled: false, categories: creatorCategories,
    emailEnabled: false, version: 0, updatedAt: null,
  });
  assert.deepEqual(parseNotificationPreferenceRow("brand", {
    push_enabled: true, category_preferences: brandCategories,
    version: 2, updated_at: savedAt,
  }, true), {
    role: "brand", pushEnabled: true, emailEnabled: true, categories: brandCategories,
    version: 2, updatedAt: savedAt,
  });
});

test("rejects malformed preference rows, versions, and category data", () => {
  assert.throws(() => parseNotificationPreferenceRow("creator", {
    push_enabled: true, category_preferences: { campaigns: true },
    version: 1, updated_at: savedAt,
  }), /not confirmed/);
  assert.throws(() => parseNotificationPreferenceRow("creator", {
    push_enabled: true,
    category_preferences: { ...creatorCategories, payments: 1 },
    version: 1, updated_at: savedAt,
  }), /not confirmed/);
  assert.throws(() => parseNotificationPreferenceRow("creator", {
    push_enabled: true, category_preferences: creatorCategories,
    version: 0, updated_at: savedAt,
  }), /version was not confirmed/);
  assert.throws(() => parseNotificationPreferenceRow("creator", {
    push_enabled: true, category_preferences: creatorCategories,
    version: 1, updated_at: null,
  }), /version was not confirmed/);
});

test("loads exactly one server-confirmed, role-scoped preference row", async () => {
  const client = clientWith();
  const preferences = await loadMyNotificationPreferences(client, "creator");
  assert.equal(preferences.version, 0);
  assert.equal(preferences.emailEnabled, false);
  assert.deepEqual(client.calls, [["get_my_notification_settings", { p_role: "creator" }]]);
  await assert.rejects(loadMyNotificationPreferences(clientWith({ data: [] }), "creator"), /not confirmed/);
  await assert.rejects(loadMyNotificationPreferences(clientWith({ data: [{}, {}] }), "creator"), /not confirmed/);
  await assert.rejects(loadMyNotificationPreferences(clientWith({ user: null }), "creator"), /Sign in/);
});

const ownerId = "e1000000-0000-0000-0000-000000000001";
const saveInput = {
  role: "creator", pushEnabled: true, emailEnabled: true, categories: creatorCategories,
  expectedVersion: 2, requestId: "e4000000-0000-0000-0000-000000000001", legacyChange: "both",
};
const updatedRow = { push_enabled: true, category_preferences: creatorCategories, version: 3, updated_at: savedAt };
const updatedEmail = [{ email_enabled: true, version: 3, updated_at: savedAt }];
const saveArgs = {
  p_expected_user_id: ownerId, p_role: "creator", p_push_enabled: true, p_email_enabled: true,
  p_category_preferences: creatorCategories, p_expected_version: 2, p_request_id: saveInput.requestId,
};

test("combined preferences save and retry send all fields with one owner and request ID", async () => {
  const client = clientWith({ row: updatedRow, emailData: updatedEmail });
  const confirmed = await saveMyNotificationPreferences(client, saveInput);
  assert.deepEqual(await saveMyNotificationPreferences(client, saveInput), confirmed);
  assert.deepEqual(client.calls, [
    ["save_my_notification_settings_for_owner", saveArgs],
    ["save_my_notification_settings_for_owner", saveArgs],
  ]);
  assert.equal(confirmed.version, 3);
  assert.equal(confirmed.emailEnabled, true);

  client.calls.length = 0;
  await assert.rejects(loadNotificationPreferencesForOwner(client, "creator", "not-a-user"), /session owner changed/);
  await assert.rejects(saveNotificationPreferencesForOwner(client, saveInput, "not-a-user"), /session owner changed/);
  assert.equal(client.calls.length, 0);
});

test("older backends accept independent changes and decline combined changes before a write", async () => {
  const client = clientWith({ legacy: true, row: updatedRow, emailData: updatedEmail });
  await assert.rejects(saveNotificationPreferencesForOwner(client, saveInput, ownerId), CombinedNotificationSaveUnavailable);
  assert.deepEqual(client.calls, [["save_my_notification_settings_for_owner", saveArgs]]);
  for (const [legacyChange, legacyRpc] of [
    ["email", "save_my_notification_email_preference_for_owner"],
    ["other", "save_my_notification_preferences_for_owner"],
  ]) {
    client.calls.length = 0;
    const result = await saveMyNotificationPreferences(client, { ...saveInput, legacyChange });
    assert.deepEqual(client.calls.map(([name]) => name), [
      "save_my_notification_settings_for_owner", legacyRpc, "get_my_notification_settings",
      "get_my_notification_preferences", "get_my_notification_email_preference",
    ]);
    assert.equal(client.calls[1][1].p_expected_user_id, ownerId);
    assert.equal(client.calls[1][1].p_request_id, saveInput.requestId);
    assert.equal(result.version, 3);
    assert.equal(result.emailEnabled, true);
  }
  const denied = clientWith({ error: { code: "42501" } });
  await assert.rejects(saveMyNotificationPreferences(denied, { ...saveInput, legacyChange: "email" }), { code: "42501" });
  assert.equal(denied.calls.length, 1);
});

test("rejects invalid saves before contacting the server", async () => {
  const client = clientWith();
  for (const override of [
    { categories: brandCategories }, { expectedVersion: -1 }, { requestId: "unknown" }, { legacyChange: "unknown" },
  ]) {
    await assert.rejects(saveMyNotificationPreferences(client, { ...saveInput, ...override }), /Invalid notification preference update/);
  }
  assert.equal(client.calls.length, 0);
});
