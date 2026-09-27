import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
export { resolveEmailAuthReturnTo } from "./email-auth-routing.mjs";

const signupConfirmationCallbackPaths = new Set([
  "/app/support",
  "/app/support?mode=bug",
]);

function isSignupConfirmationRedirect(redirectTo: string): boolean {
  let target: URL;
  try {
    target = new URL(redirectTo);
  } catch {
    return false;
  }
  const localDevelopmentOrigin = ["localhost", "127.0.0.1"].includes(target.hostname)
    && target.protocol === "http:"
    && process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV === "development";
  const query = [...target.searchParams.entries()];
  return (target.protocol === "https:" || localDevelopmentOrigin)
    && target.pathname === "/auth/callback"
    && !target.username && !target.password && !target.hash
    && target.searchParams.get("flow") === null
    && query.every(([key, value]) => key === "next" && signupConfirmationCallbackPaths.has(value))
    && target.searchParams.getAll("next").length <= 1;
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
): Promise<EmailSignupOutcome> {
  const { data, error } = await client.auth.signUp({
    email: email.trim(),
    password,
    options: { emailRedirectTo: redirectTo },
  });
  if (error) throw error;
  if (!data.session) return { kind: "confirmation_required" };
  return { kind: "authenticated", userId: data.session.user.id };
}

export async function resendSignupConfirmation(
  client: SupabaseClient<Database>,
  email: string,
  redirectTo: string,
): Promise<void> {
  const address = email.trim();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)
      || !isSignupConfirmationRedirect(redirectTo)) {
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
  client: SupabaseClient<Database>, email: string, redirectTo: string,
): Promise<void> {
  const address = email.trim();
  const target = new URL(redirectTo);
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)
      || !["https:", "http:"].includes(target.protocol)
      || target.pathname !== "/auth/callback"
      || target.searchParams.get("flow") !== "recovery") {
    throw new Error("Invalid password recovery request.");
  }
  const { error } = await client.auth.resetPasswordForEmail(address, { redirectTo });
  if (error) throw error;
}

export async function updateRecoveredPassword(
  client: SupabaseClient<Database>, password: string,
): Promise<string> {
  if (password.length < 8) throw new Error("Password must have at least 8 characters.");
  const current = await client.auth.getUser();
  if (current.error || !current.data.user) {
    throw new Error("Your recovery session has expired. Request a new link.");
  }
  const { data, error } = await client.auth.updateUser({ password });
  if (error) throw error;
  if (!data.user || data.user.id !== current.data.user.id) {
    throw new Error("Password update was not confirmed by the server.");
  }
  return data.user.id;
}

export async function signOut(client: SupabaseClient<Database>) {
  const { error } = await client.auth.signOut();
  if (error) throw error;
}
