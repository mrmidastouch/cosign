import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const route = readFileSync(new URL("../src/app/app/creator/community/friends/[profileId]/analytics/page.tsx", import.meta.url), "utf8");
const profile = readFileSync(new URL("../src/components/community/creator-community.tsx", import.meta.url), "utf8");
const screen = readFileSync(new URL("../src/components/community/creator-friend-shared-analytics.tsx", import.meta.url), "utf8");
const native = readFileSync(new URL("../../ios/Cosign/Sources/CreatorCommunityView.swift", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

test("shared analytics route is private and only reads consent for accepted friends", () => {
  assert.match(route, /export const dynamic = "force-dynamic";/);
  assert.match(route, /robots: \{ index: false, follow: false \}/);
  assert.match(route, /if \(!creatorCommunityPreviewReady\(\)\) notFound\(\);/);
  assert.match(route, /if \(auth\.status === "anonymous"\) return redirectToSignIn\(\)/);
  assert.match(route, /if \(auth\.status !== "authenticated"\) return failure\(\)/);
  assert.match(route, /resume\.kind !== "creator_ready"/);
  assert.match(route, /CreatorFriendProfileOwnerGate userId=\{auth\.user\.id\}/);
  assert.match(route, /if \(profile\.friendship_state === "friends"\) \{/);
  assert.match(route, /sharing\.shared_with_me \? "consented_unavailable" : "not_shared"/);
});

test("friend profiles link to a consent-aware state and never invent metric values", () => {
  assert.match(profile, /\/analytics`}>\s*View shared analytics/);
  assert.match(screen, /Only metrics this Creator shares can appear here\./);
  assert.match(screen, /This Creator hasn’t shared analytics with you\./);
  assert.match(screen, /Sharing is on, but shared metrics aren’t available here yet\./);
  assert.match(screen, /state === "load_error"/);
  assert.match(screen, /Campaigns, deals, payments, and connected accounts stay private\./);
  assert.match(screen, /href=\{analyticsHref\}>Reload sharing permission/);
  assert.match(screen, /state === "sharing_error"/);
  assert.match(css, /\.community-shared-analytics__state\s*\{[^}]*background:\s*var\(--desk-subtle-surface\)/);
});

test("native profile exposes the same shared analytics states", () => {
  assert.match(native, /CreatorFriendSharedAnalyticsView\(profileID: profile\.profile_id\)/);
  assert.match(native, /sharing\.shared_with_me/);
  assert.match(native, /Text\("Shared with you"\)/);
  assert.match(native, /No verified metrics yet/);
  assert.match(native, /No verified metrics are available to show yet\./);
  assert.match(native, /This Creator hasn’t shared analytics with you\./);
  assert.match(native, /Only accepted friends can view this page\. No metrics are shown\./);
  assert.match(native, /Only metrics this Creator shares can appear here\./);
  assert.match(native, /Campaigns, deals, payments, and connected accounts stay private\./);
});
