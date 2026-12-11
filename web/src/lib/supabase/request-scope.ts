import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type AuthResponse = Awaited<ReturnType<SupabaseClient<Database>["auth"]["getUser"]>>;

const authResponses = new WeakMap<object, Promise<AuthResponse>>();

/**
 * Share verified auth reads only while a server request uses the same client.
 * Browser calls deliberately bypass this cache so an account switch is visible
 * immediately. Server clients are created through React's request-scoped cache.
 */
export function getRequestAuthResponse(
  client: SupabaseClient<Database>,
): Promise<AuthResponse> {
  if (typeof window !== "undefined") return client.auth.getUser();

  const cached = authResponses.get(client);
  if (cached) return cached;

  const request = client.auth.getUser();
  authResponses.set(client, request);
  void request.catch(() => {
    if (authResponses.get(client) === request) authResponses.delete(client);
  });
  return request;
}

/** Public pages can be read anonymously, but a failed account check is not a sign-out. */
export async function getPublicAuthState(client: SupabaseClient<Database>, timeoutMs = 15000) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    const { data, error } = await Promise.race([
      getRequestAuthResponse(client),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new Error("public_auth_timeout")), timeoutMs);
      }),
    ]);
    if (error) {
      return error.status === 401 || error.name === "AuthSessionMissingError"
        ? { status: "anonymous" as const, user: null }
        : { status: "unavailable" as const, user: null };
    }
    return data.user
      ? { status: "authenticated" as const, user: data.user }
      : { status: "anonymous" as const, user: null };
  } catch {
    return { status: "unavailable" as const, user: null };
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

/** Cache one server-only read for the lifetime of this request's client. */
export function memoizeRequestValue<T>(
  client: object,
  cache: WeakMap<object, Promise<T>>,
  load: () => Promise<T>,
): Promise<T> {
  if (typeof window !== "undefined") return load();

  const cached = cache.get(client);
  if (cached) return cached;

  const request = load();
  cache.set(client, request);
  void request.catch(() => {
    if (cache.get(client) === request) cache.delete(client);
  });
  return request;
}
