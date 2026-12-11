import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { createOwnerAccessClient, OwnerSessionMismatchError } from "./owner-access.ts";

export type StaffSessionStatus = "checking" | "ready" | "changed";
export type StaffSession = { userId: string; sessionId: string };

export async function readStaffSession(
  client: SupabaseClient<Database>, token?: string,
): Promise<StaffSession | null> {
  const { data, error } = await client.auth.getClaims(token);
  const claims = data?.claims;
  if (error || claims?.aal !== "aal2" || typeof claims.sub !== "string"
      || typeof claims.session_id !== "string" || !claims.session_id) return null;
  return { userId: claims.sub, sessionId: claims.session_id };
}

function sameStaffSession(session: StaffSession | null, expected: StaffSession): boolean {
  return session?.userId === expected.userId && session.sessionId === expected.sessionId;
}

export async function runWithStaffSession<T>(
  client: SupabaseClient<Database>, expected: StaffSession | null,
  request: (staffClient: SupabaseClient<Database>) => Promise<T>,
): Promise<T> {
  const { data, error } = await client.auth.getSession();
  const token = data.session?.access_token;
  if (error || !token || !expected || !sameStaffSession(await readStaffSession(client, token), expected)) {
    throw new OwnerSessionMismatchError();
  }
  const result = await request(createOwnerAccessClient(token));
  if (!sameStaffSession(await readStaffSession(client), expected)) throw new OwnerSessionMismatchError();
  return result;
}

/** Follow the exact browser session used by a mounted MFA-gated Staff route. */
export function observeStaffSession(
  client: SupabaseClient<Database>,
  expectedUserId: string,
  onStatus: (status: StaffSessionStatus) => void,
  expectedSession?: StaffSession,
): () => void {
  const ownerId = expectedUserId.toLowerCase();
  let active = true;
  let currentToken: string | null = null;
  let status: StaffSessionStatus = "checking";

  function publish(next: StaffSessionStatus) {
    if (status === next) return;
    status = next;
    onStatus(next);
  }

  const { data: { subscription } } = client.auth.onAuthStateChange((event, session) => {
    if (!active) return;
    const token = session?.user.id.toLowerCase() === ownerId ? session.access_token : null;
    if (!token) {
      currentToken = null;
      publish("changed");
      return;
    }
    if (currentToken === token) return;
    currentToken = token;
    // A regular refresh can keep the mounted view while its token is checked.
    // A new sign-in hides it before asking Auth to confirm the new session.
    if (event !== "TOKEN_REFRESHED" || status !== "ready") publish("checking");
    const authorized = expectedSession
      ? readStaffSession(client, token).then((current) => sameStaffSession(current, expectedSession))
      : client.auth.mfa.getAuthenticatorAssuranceLevel(token)
        .then(({ data, error }) => !error && data?.currentLevel === "aal2");
    void authorized.then((ready) => {
      if (!active || currentToken !== token) return;
      publish(ready ? "ready" : "changed");
    }).catch(() => {
      if (active && currentToken === token) publish("changed");
    });
  });
  return () => {
    active = false;
    subscription.unsubscribe();
  };
}
