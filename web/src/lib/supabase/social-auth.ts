import { resolveEmailAuthReturnTo } from "./email-auth-routing.mjs";

export type SocialAuthProvider = "apple" | "google";

type OAuthClient = {
  auth: {
    signInWithOAuth: (input: {
      provider: SocialAuthProvider;
      options: { redirectTo: string };
    }) => Promise<{ error: unknown | null }>;
  };
};

function trustedAuthOrigin(siteOrigin: string): URL {
  let origin: URL;
  try {
    origin = new URL(siteOrigin);
  } catch {
    throw new Error("A valid Cosign website origin is required.");
  }
  const local = ["localhost", "127.0.0.1"].includes(origin.hostname);
  if ((origin.protocol !== "https:" && !(local
      && origin.protocol === "http:"
      && process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV === "development"))
      || origin.username || origin.password || origin.pathname !== "/"
      || origin.search || origin.hash) {
    throw new Error("The sign-in callback must use the configured Cosign website origin.");
  }
  return origin;
}

export function buildSocialAuthRedirect(
  siteOrigin: string,
  provider: SocialAuthProvider,
  returnTo = "/app",
): string {
  if (provider !== "apple" && provider !== "google") {
    throw new Error("Unsupported sign-in provider.");
  }

  const origin = trustedAuthOrigin(siteOrigin);

  const callback = new URL("/auth/callback", origin);
  callback.searchParams.set("flow", "oauth");
  callback.searchParams.set("provider", provider);
  callback.searchParams.set("next", resolveEmailAuthReturnTo(returnTo, "/app"));
  return callback.toString();
}

export function buildSocialAuthFailureRedirect(
  siteOrigin: string,
  returnTo = "/app",
): string {
  const destination = new URL("/auth", trustedAuthOrigin(siteOrigin));
  destination.searchParams.set("mode", "signin");
  destination.searchParams.set("error", "social_sign_in_failed");
  const safeReturnTo = resolveEmailAuthReturnTo(returnTo, "/app");
  if (safeReturnTo !== "/app") destination.searchParams.set("next", safeReturnTo);
  return destination.toString();
}

export async function startSocialAuth(
  client: OAuthClient,
  provider: SocialAuthProvider,
  siteOrigin: string,
  returnTo = "/app",
): Promise<void> {
  const redirectTo = buildSocialAuthRedirect(siteOrigin, provider, returnTo);
  const { error } = await client.auth.signInWithOAuth({
    provider,
    options: { redirectTo },
  });
  if (error) throw error;
}
