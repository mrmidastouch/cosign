import "server-only";
import { notFound, redirect } from "next/navigation";
import type { CosignWorkspaceSection } from "./account-role";
import { accountRoleAllowsSection } from "./account-role";
import { loadAccountSignupIdentities } from "./onboarding";
import { redirectToSignIn } from "./redirect-to-sign-in";
import { getRequestAuthResponse } from "./request-scope";
import { createServerSupabaseClient } from "./server";

export async function requireAccountSection(section: CosignWorkspaceSection) {
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();

  const identities = await loadAccountSignupIdentities(client);
  if (identities.role === "unassigned") redirect("/onboarding");
  if (!accountRoleAllowsSection(identities.role, section)) notFound();

  return { client, user: data.user, identities };
}
