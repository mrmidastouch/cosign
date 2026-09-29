import "server-only";
import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { emailAuthSignInHref } from "./email-auth-routing.mjs";

export async function redirectToSignIn(): Promise<never> {
  const requestHeaders = await headers();
  redirect(emailAuthSignInHref(requestHeaders.get("x-cosign-auth-return-to")));
}
