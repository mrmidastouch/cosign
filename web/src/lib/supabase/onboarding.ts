import type { SupabaseClient } from "@supabase/supabase-js";

type IdentityInput = {
  handle: string;
  displayName: string;
};

async function beginSignup(
  client: SupabaseClient,
  operation: "begin_creator_signup" | "begin_brand_signup",
  input: IdentityInput,
) {
  const { data, error } = await client.rpc(operation, {
    p_handle: input.handle.trim(),
    p_display_name: input.displayName.trim(),
  });

  if (error) throw error;
  if (typeof data !== "string") throw new Error("Signup did not return an identity ID.");
  return data;
}

export function beginCreatorSignup(client: SupabaseClient, input: IdentityInput) {
  return beginSignup(client, "begin_creator_signup", input);
}

export function beginBrandSignup(client: SupabaseClient, input: IdentityInput) {
  return beginSignup(client, "begin_brand_signup", input);
}
