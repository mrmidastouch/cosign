import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import {
  isProductAnalyticsPreferenceChange,
  type ProductAnalyticsPreferenceChange,
  type ProductAnalyticsRole as SyncedProductAnalyticsRole,
} from "../product-analytics-preference-sync";

const preferenceChangeEvent = "cosign:product-analytics-preference";
const preferenceChangeChannel = "cosign-product-analytics-preference";

export type ProductAnalyticsRole = SyncedProductAnalyticsRole;
export type ProductAnalyticsEventName =
  | "workspace_page_viewed"
  | "campaign_application_submitted"
  | "campaign_application_accepted"
  | "campaign_published"
  | "brand_outreach_sent"
  | "deal_message_sent"
  | "campaign_room_message_sent"
  | "creator_circle_message_sent"
  | "deliverable_submitted"
  | "deliverable_approved"
  | "deliverable_revision_requested"
  | "notification_opened"
  | "profile_saved";

export type ProductAnalyticsRouteKey =
  | "creator_desk"
  | "creator_board"
  | "creator_campaign_detail"
  | "creator_deals"
  | "creator_deal_detail"
  | "creator_deal_messages"
  | "creator_campaign_room"
  | "creator_community"
  | "creator_friend_profile"
  | "creator_friend_messages"
  | "creator_notifications"
  | "creator_office"
  | "creator_profile_settings"
  | "creator_social_accounts"
  | "creator_training"
  | "brand_desk"
  | "brand_campaigns"
  | "brand_campaign_editor"
  | "brand_applicants"
  | "brand_creators"
  | "brand_inbox"
  | "brand_deal_messages"
  | "brand_campaign_room"
  | "brand_contracts"
  | "brand_billing"
  | "brand_profile_settings"
  | "brand_notifications";

export type ProductAnalyticsPreference = {
  enabled: boolean;
  version: number;
  updatedAt: string | null;
};

export type ProductAnalyticsSummaryRow = {
  role: ProductAnalyticsRole;
  eventName: ProductAnalyticsEventName;
  routeKey: ProductAnalyticsRouteKey;
  eventCount: number;
  contributingAccounts: number;
};

export async function loadMyProductAnalyticsPreference(
  client: SupabaseClient<Database>,
): Promise<ProductAnalyticsPreference> {
  const { data, error } = await client.rpc("get_my_product_analytics_preference");
  if (error) throw error;
  const row = data?.[0];
  if (!row) throw new Error("Product analytics preference is unavailable.");
  return { enabled: row.enabled, version: row.version, updatedAt: row.updated_at };
}

export async function saveMyProductAnalyticsPreference(
  client: SupabaseClient<Database>,
  input: { enabled: boolean; expectedVersion: number; requestId: string },
): Promise<ProductAnalyticsPreference> {
  const { data, error } = await client.rpc("save_my_product_analytics_preference_web", {
    p_enabled: input.enabled,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  const row = data?.[0];
  if (!row) throw new Error("Product analytics preference could not be confirmed.");
  return { enabled: row.enabled, version: row.version, updatedAt: row.updated_at };
}

/** Notify same-tab and same-account tabs after the server confirms a consent change. */
export function publishProductAnalyticsPreferenceChange(change: ProductAnalyticsPreferenceChange): void {
  if (typeof window === "undefined"
      || !isProductAnalyticsPreferenceChange(change, change.userId, change.role)) return;
  window.dispatchEvent(new CustomEvent(preferenceChangeEvent, { detail: change }));
  try {
    const channel = new BroadcastChannel(preferenceChangeChannel);
    channel.postMessage(change);
    channel.close();
  } catch {
    // The current tab still receives its event when BroadcastChannel is unavailable.
  }
}

export function subscribeToProductAnalyticsPreferenceChanges(
  userId: string,
  role: ProductAnalyticsRole,
  onChange: (enabled: boolean) => void,
): () => void {
  if (typeof window === "undefined") return () => {};
  const receive = (value: unknown) => {
    if (isProductAnalyticsPreferenceChange(value, userId, role)) onChange(value.enabled);
  };
  const onWindowEvent = (event: Event) => receive((event as CustomEvent<unknown>).detail);
  window.addEventListener(preferenceChangeEvent, onWindowEvent);
  let channel: BroadcastChannel | null = null;
  try {
    channel = new BroadcastChannel(preferenceChangeChannel);
    channel.addEventListener("message", (event: MessageEvent<unknown>) => receive(event.data));
  } catch {
    // Same-tab consent synchronization remains available without BroadcastChannel.
  }
  return () => {
    window.removeEventListener(preferenceChangeEvent, onWindowEvent);
    channel?.close();
  };
}

export async function recordMyProductAnalyticsEvent(
  client: SupabaseClient<Database>,
  input: {
    eventId: string;
    sessionId: string;
    role: ProductAnalyticsRole;
    eventName: ProductAnalyticsEventName;
    routeKey: ProductAnalyticsRouteKey;
  },
): Promise<boolean> {
  const { data, error } = await client.rpc("record_my_product_analytics_event", {
    p_event_id: input.eventId,
    p_session_id: input.sessionId,
    p_role: input.role,
    p_event_name: input.eventName,
    p_route_key: input.routeKey,
  });
  if (error) throw error;
  return data === true;
}

export async function loadProductAnalyticsSummary(
  client: SupabaseClient<Database>,
): Promise<ProductAnalyticsSummaryRow[]> {
  const { data, error } = await client.rpc("get_product_analytics_summary");
  if (error) throw error;
  return (data ?? []).map((row) => ({
    role: row.role as ProductAnalyticsRole,
    eventName: row.event_name as ProductAnalyticsEventName,
    routeKey: row.route_key as ProductAnalyticsRouteKey,
    eventCount: row.event_count,
    contributingAccounts: row.contributing_accounts,
  }));
}

export function productAnalyticsRouteKey(
  pathname: string,
  role: ProductAnalyticsRole,
): ProductAnalyticsRouteKey | null {
  if (role === "creator") {
    if (pathname === "/board") return "creator_board";
    if (/^\/board\/campaigns\/[^/]+$/.test(pathname)) return "creator_campaign_detail";
    if (pathname === "/deals") return "creator_deals";
    if (pathname === "/notifications") return "creator_notifications";
    if (/^\/deals\/[^/]+\/messages$/.test(pathname)) return "creator_deal_messages";
    if (/^\/deals\/[^/]+\/room$/.test(pathname)) return "creator_campaign_room";
    if (/^\/deals\/[^/]+$/.test(pathname)) return "creator_deal_detail";
    if (pathname === "/app/creator/desk") return "creator_desk";
    if (pathname === "/app/creator/training") return "creator_training";
    if (pathname === "/app/creator/profile/edit") return "creator_profile_settings";
    if (pathname === "/app/creator/profile/accounts") return "creator_social_accounts";
    if (pathname.startsWith("/app/creator/office")) return "creator_office";
    if (pathname.startsWith("/app/creator/community/friends/")
        && pathname.endsWith("/messages")) return "creator_friend_messages";
    if (pathname.startsWith("/app/creator/community/friends/")) return "creator_friend_profile";
    if (pathname.startsWith("/app/creator/community")) return "creator_community";
    return null;
  }
  if (pathname === "/brand/campaigns") return "brand_campaigns";
  if (/^\/brand\/campaigns\/[^/]+\/edit$/.test(pathname)) return "brand_campaign_editor";
  if (/^\/brand\/campaigns\/[^/]+\/applicants(?:\/[^/]+)?$/.test(pathname)) return "brand_applicants";
  if (pathname === "/brand/creators") return "brand_creators";
  if (pathname === "/brand/inbox") return "brand_inbox";
  if (/^\/brand\/inbox\/room\/[^/]+$/.test(pathname)) return "brand_campaign_room";
  if (/^\/brand\/inbox\/[^/]+$/.test(pathname)) return "brand_deal_messages";
  if (pathname === "/brand/contracts") return "brand_contracts";
  if (pathname === "/app/brand/billing") return "brand_billing";
  if (pathname === "/app/brand/profile/edit") return "brand_profile_settings";
  if (pathname === "/brand/notifications") return "brand_notifications";
  if (pathname === "/app/brand/desk") return "brand_desk";
  return null;
}
