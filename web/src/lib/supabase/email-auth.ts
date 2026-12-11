import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { getSupabaseConfig } from "./config.ts";
import { resolveEmailSignupReturnTo, resolvePasswordRecoveryReturnTo } from "./email-auth-routing.mjs";
import { resolveSocialAuthOrigin } from "./social-auth.ts";
export {
  emailAuthSignInHref, isAuthenticatedReturnPath, resolveEmailAuthReturnTo,
} from "./email-auth-routing.mjs";

function trustedAuthOrigin(siteOrigin: string | null): string | null {
  if (!siteOrigin) return null;
  let trusted: URL;
  try {
    trusted = new URL(siteOrigin);
  } catch {
    return null;
  }
  const localDevelopmentOrigin = ["localhost", "127.0.0.1"].includes(trusted.hostname)
    && trusted.protocol === "http:"
    && process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV === "development";
  if ((trusted.protocol !== "https:" && !localDevelopmentOrigin)
      || trusted.username || trusted.password || trusted.pathname !== "/"
      || trusted.search || trusted.hash) {
    return null;
  }
  return trusted.origin;
}

function isSignupConfirmationRedirect(redirectTo: string, siteOrigin: string | null): boolean {
  const origin = trustedAuthOrigin(siteOrigin);
  if (!origin) return false;
  let target: URL;
  try {
    target = new URL(redirectTo);
  } catch {
    return false;
  }
  const query = [...target.searchParams.entries()];
  return target.origin === origin
    && target.pathname === "/auth/callback"
    && !target.username && !target.password && !target.hash
    && target.searchParams.get("flow") === null
    && query.every(([key, value]) => key === "next"
      && value !== "/onboarding" && resolveEmailSignupReturnTo(value) === value)
    && target.searchParams.getAll("next").length <= 1;
}

function isPasswordRecoveryRedirect(redirectTo: string, siteOrigin: string | null): boolean {
  if (!siteOrigin) return false;
  let target: URL;
  try {
    target = new URL(redirectTo);
    resolveSocialAuthOrigin(siteOrigin, target.origin);
  } catch {
    return false;
  }
  const query = [...target.searchParams.entries()];
  const next = target.searchParams.get("next");
  return target.pathname === "/auth/callback"
    && !target.username && !target.password && !target.hash
    && target.searchParams.getAll("flow").length === 1 && target.searchParams.get("flow") === "recovery"
    && target.searchParams.getAll("next").length <= 1
    && query.every(([key]) => key === "flow" || key === "next")
    && (next === null || resolvePasswordRecoveryReturnTo(next) === next);
}

export type EmailSignupOutcome =
  | { kind: "confirmation_required" }
  | { kind: "authenticated"; userId: string };

// The caller must supply a redirect URL registered with Supabase Auth. The
// website does not expose this operation until its callback route is ready.
export async function signUpWithEmail(
  client: SupabaseClient<Database>,
  email: string,
  password: string,
  redirectTo: string,
  siteOrigin: string | null,
  referralCode: string | null = null,
): Promise<EmailSignupOutcome> {
  if (!isSignupConfirmationRedirect(redirectTo, siteOrigin)) {
    throw new Error("Invalid signup confirmation request.");
  }
  const { data, error } = await client.auth.signUp({
    email: email.trim(),
    password,
    options: {
      emailRedirectTo: redirectTo,
      ...(referralCode && /^[A-Z0-9]{10}$/.test(referralCode)
        ? { data: { cosign_referral_code: referralCode } } : {}),
    },
  });
  if (error) throw error;
  if (!data.session) return { kind: "confirmation_required" };
  return { kind: "authenticated", userId: data.session.user.id };
}

export async function resendSignupConfirmation(
  client: SupabaseClient<Database>,
  email: string,
  redirectTo: string,
  siteOrigin: string | null,
): Promise<void> {
  const address = email.trim();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)
      || !isSignupConfirmationRedirect(redirectTo, siteOrigin)) {
    throw new Error("Invalid signup confirmation request.");
  }
  const { error } = await client.auth.resend({
    type: "signup",
    email: address,
    options: { emailRedirectTo: redirectTo },
  });
  if (error) throw error;
}

export async function signInWithEmail(
  client: SupabaseClient<Database>,
  email: string,
  password: string,
) {
  const { data, error } = await client.auth.signInWithPassword({
    email: email.trim(),
    password,
  });
  if (error) throw error;
  if (!data.session || !data.user || data.session.user.id !== data.user.id) {
    throw new Error("Email sign in was not confirmed by the server.");
  }
  return data.user.id;
}

export async function requestPasswordRecovery(
  client: SupabaseClient<Database>, email: string, redirectTo: string, siteOrigin: string | null,
): Promise<void> {
  const address = email.trim();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)
      || !isPasswordRecoveryRedirect(redirectTo, siteOrigin)) {
    throw new Error("Invalid password recovery request.");
  }
  const { error } = await client.auth.resetPasswordForEmail(address, { redirectTo });
  if (error) throw error;
}

export async function requestCurrentUserPasswordRecovery(
  client: SupabaseClient<Database>, redirectTo: string, siteOrigin: string | null,
): Promise<void> {
  const { data, error } = await client.auth.getUser();
  const email = data.user?.email;
  if (error || !email) throw new Error("A signed-in email account is required.");
  await requestPasswordRecovery(client, email, redirectTo, siteOrigin);
}

export class RecoverySessionOwnerChangedError extends Error {
  constructor() {
    super("password_recovery_session_owner_changed");
    this.name = "RecoverySessionOwnerChangedError";
  }
}

type RecoverySession = NonNullable<Awaited<ReturnType<SupabaseClient<Database>["auth"]["getSession"]>>["data"]["session"]>;
type RecoveryClientFactory = (session: RecoverySession) => SupabaseClient<Database>;

function createRecoveryOperationClient(_session: RecoverySession): SupabaseClient<Database> {
  const { url, publishableKey } = getSupabaseConfig();
  return createClient<Database>(url, publishableKey, {
    auth: {
      autoRefreshToken: false,
      detectSessionInUrl: false,
      persistSession: false,
    },
  });
}

export async function updateRecoveredPassword(
  client: SupabaseClient<Database>, password: string, expectedUserId: string,
  createOperationClient: RecoveryClientFactory = createRecoveryOperationClient,
): Promise<string> {
  if (password.length < 8) throw new Error("Password must have at least 8 characters.");

  const captured = await client.auth.getSession();
  const session = captured.data.session;
  if (captured.error || !session?.access_token || !session.refresh_token
      || session.user.id.toLowerCase() !== expectedUserId.toLowerCase()) {
    throw new RecoverySessionOwnerChangedError();
  }

  const operationClient = createOperationClient(session);
  try {
    const restored = await operationClient.auth.setSession({
      access_token: session.access_token,
      refresh_token: session.refresh_token,
    });
    if (restored.error || restored.data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
      throw new Error("Your recovery session has expired. Request a new link.");
    }

    const current = await operationClient.auth.getUser();
    if (current.error || current.data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
      throw new Error("Your recovery session has expired. Request a new link.");
    }

    const { data, error } = await operationClient.auth.updateUser({ password });
    if (error) throw error;
    if (!data.user || data.user.id.toLowerCase() !== expectedUserId.toLowerCase()) {
      throw new Error("Password update was not confirmed by the server.");
    }

    const active = await client.auth.getUser();
    if (active.error || active.data.user?.id.toLowerCase() !== expectedUserId.toLowerCase()) {
      throw new RecoverySessionOwnerChangedError();
    }
    return data.user.id;
  } finally {
    await operationClient.auth.signOut({ scope: "local" }).catch(() => undefined);
  }
}

export async function signOut(client: SupabaseClient<Database>) {
  const { error } = await client.auth.signOut();
  if (error) throw error;
}
