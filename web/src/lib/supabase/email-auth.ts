import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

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

export async function signOut(client: SupabaseClient<Database>) {
  const { error } = await client.auth.signOut();
  if (error) throw error;
}
