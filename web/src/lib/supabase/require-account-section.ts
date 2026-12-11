import "server-only";
import { notFound, redirect } from "next/navigation";
import type { CosignWorkspaceSection } from "./account-role";
import { accountRoleAllowsSection } from "./account-role";
import { loadAccountSignupIdentities } from "./onboarding";
import { redirectToSignIn } from "./redirect-to-sign-in";
import { getPublicAuthState } from "./request-scope";
import { createServerSupabaseClient } from "./server";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

export async function requireAccountSection(section: CosignWorkspaceSection) {
  const client = await createServerSupabaseClient();
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") return redirectToSignIn();
  if (auth.status !== "authenticated") throw new Error("Account verification unavailable");

  const identities = await withBoardReadTimeout(loadAccountSignupIdentities(client));
  if (identities.role === "unassigned") redirect("/onboarding");
  if (!accountRoleAllowsSection(identities.role, section)) notFound();

  return { client, user: auth.user, identities };
}
