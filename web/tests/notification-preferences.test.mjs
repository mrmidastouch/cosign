import test from "node:test";
import assert from "node:assert/strict";
import {
  notificationPreferencesBackHref,
  notificationPreferencesHref,
} from "../src/lib/notification-preferences-route.ts";
import {
  isValidNotificationCategoryPreferences,
  loadMyNotificationPreferences,
  notificationPreferenceCategories,
  parseNotificationPreferenceRow,
  saveMyNotificationPreferences,
} from "../src/lib/supabase/notification-preferences.ts";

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
  data = [row], error = null, user = { id: "signed-in-user" },
} = {}) {
  const calls = [];
  return {
    calls,
    auth: { getUser: async () => ({ data: { user }, error: null }) },
    rpc: async (...args) => {
      calls.push(args);
      return { data, error };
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
    version: 0, updatedAt: null,
  });
  assert.deepEqual(parseNotificationPreferenceRow("brand", {
    push_enabled: true, category_preferences: brandCategories,
    version: 2, updated_at: savedAt,
  }), {
    role: "brand", pushEnabled: true, categories: brandCategories,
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
  assert.deepEqual(client.calls, [["get_my_notification_preferences", {
    p_role: "creator",
  }]]);
  await assert.rejects(loadMyNotificationPreferences(clientWith({ data: [] }), "creator"),
    /not confirmed/);
  await assert.rejects(loadMyNotificationPreferences(clientWith({
    data: [{}, {}],
  }), "creator"), /not confirmed/);
  await assert.rejects(loadMyNotificationPreferences(clientWith({ user: null }), "creator"),
    /Sign in/);
});

test("saves a validated request with its exact retry identity and version", async () => {
  const client = clientWith({ row: {
    push_enabled: true, category_preferences: creatorCategories,
    version: 3, updated_at: savedAt,
  } });
  const preferences = await saveMyNotificationPreferences(client, {
    role: "creator", pushEnabled: true, categories: creatorCategories,
    expectedVersion: 2, requestId: "e4000000-0000-0000-0000-000000000001",
  });
  assert.equal(preferences.version, 3);
  assert.deepEqual(client.calls, [["save_my_notification_preferences", {
    p_role: "creator",
    p_push_enabled: true,
    p_category_preferences: creatorCategories,
    p_expected_version: 2,
    p_request_id: "e4000000-0000-0000-0000-000000000001",
  }]]);
});

test("rejects invalid saves before contacting the server", async () => {
  const client = clientWith();
  await assert.rejects(saveMyNotificationPreferences(client, {
    role: "creator", pushEnabled: true, categories: brandCategories,
    expectedVersion: 0, requestId: "e4000000-0000-0000-0000-000000000001",
  }), /Invalid notification preference update/);
  await assert.rejects(saveMyNotificationPreferences(client, {
    role: "creator", pushEnabled: true, categories: creatorCategories,
    expectedVersion: -1, requestId: "e4000000-0000-0000-0000-000000000001",
  }), /Invalid notification preference update/);
  assert.equal(client.calls.length, 0);
});
