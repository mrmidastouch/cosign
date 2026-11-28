import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { getSupabaseConfig } from "./config.ts";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export class OwnerSessionMismatchError extends Error {
  constructor() {
    super("session_owner_mismatch");
    this.name = "OwnerSessionMismatchError";
  }
}

/** Capture a bearer token only after the verified user and stored session match the route owner. */
export async function captureOwnerAccessToken(
  client: SupabaseClient<Database>, expectedUserId: string,
): Promise<string> {
  if (!uuid.test(expectedUserId)) throw new Error("session_owner_mismatch");
  const verified = await client.auth.getUser();
  if (verified.error || verified.data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
    throw new Error("session_owner_mismatch");
  }
  const { data, error } = await client.auth.getSession();
  if (error || data.session?.user.id.toLowerCase() !== expectedUserId.toLowerCase()
      || !data.session.access_token) {
    throw new Error("session_owner_mismatch");
  }
  return data.session.access_token;
}

/** An API-only client cannot silently adopt the browser's next signed-in session. */
export function createOwnerAccessClient(accessToken: string) {
  if (typeof accessToken !== "string" || accessToken.trim().length === 0) {
    throw new Error("session_owner_mismatch");
  }
  const { url, publishableKey } = getSupabaseConfig();
  return createClient<Database>(url, publishableKey, {
    auth: {
      autoRefreshToken: false,
      detectSessionInUrl: false,
      persistSession: false,
      // This client carries an explicitly captured owner token in its request
      // headers and never persists a session. Give its unused Auth client a
      // per-instance key so it cannot collide with the browser session client
      // or other short-lived owner-bound requests in the same tab.
      storageKey: `cosign-owner-access-${crypto.randomUUID()}`,
    },
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
  });
}

/** Dispatch with the verified owner's token, then reject a result after an account switch. */
export async function runWithOwnerAccess<T>(
  client: SupabaseClient<Database>,
  expectedUserId: string,
  request: (ownerClient: SupabaseClient<Database>, accessToken: string) => Promise<T>,
): Promise<T> {
  let accessToken: string;
  try {
    accessToken = await captureOwnerAccessToken(client, expectedUserId);
  } catch {
    throw new OwnerSessionMismatchError();
  }

  const result = await request(createOwnerAccessClient(accessToken), accessToken);
  const current = await client.auth.getUser();
  if (current.error
      || current.data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
    throw new OwnerSessionMismatchError();
  }
  return result;
}
