import { resolveEmailAuthReturnTo } from "./email-auth-routing.mjs";

export type SocialAuthProvider = "apple" | "google";

type OAuthClient = {
  auth: {
    signInWithOAuth: (input: {
      provider: SocialAuthProvider;
      options: {
        redirectTo: string;
        scopes: string;
        queryParams?: Record<string, string>;
      };
    }) => Promise<{ error: unknown | null }>;
  };
};

function trustedAuthOrigin(siteOrigin: string, environment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV): URL {
  let origin: URL;
  try {
    origin = new URL(siteOrigin);
  } catch {
    throw new Error("A valid Cosign website origin is required.");
  }
  const local = ["localhost", "127.0.0.1"].includes(origin.hostname);
  if ((origin.protocol !== "https:" && !(local
      && origin.protocol === "http:"
      && environment === "development"))
      || origin.username || origin.password || origin.pathname !== "/"
      || origin.search || origin.hash) {
    throw new Error("The sign-in callback must use the configured Cosign website origin.");
  }
  return origin;
}

/**
 * Supabase JS stores its PKCE verifier on the page's origin. In local
 * development the founder may open the same server as either localhost or
 * 127.0.0.1, so the OAuth callback must use the active loopback alias or the
 * callback lands in a different browser storage origin. Hosted environments
 * always use the explicitly configured origin.
 */
export function resolveSocialAuthOrigin(
  configuredOrigin: string,
  activeOrigin: string,
  environment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
): string {
  const configured = trustedAuthOrigin(configuredOrigin, environment);
  const active = trustedAuthOrigin(activeOrigin, environment);
  if (configured.origin === active.origin) return configured.origin;

  const isLoopback = (origin: URL) => ["localhost", "127.0.0.1"].includes(origin.hostname)
    && origin.protocol === "http:";
  if (environment === "development" && isLoopback(configured) && isLoopback(active)
      && configured.port === active.port) {
    return active.origin;
  }

  throw new Error("Sign-in must begin from the configured Cosign website origin.");
}

export function buildSocialAuthRedirect(
  siteOrigin: string,
  provider: SocialAuthProvider,
  returnTo = "/app",
  referralCode: string | null = null,
): string {
  if (provider !== "apple" && provider !== "google") {
    throw new Error("Unsupported sign-in provider.");
  }

  const origin = trustedAuthOrigin(siteOrigin);

  const callback = new URL("/auth/callback", origin);
  callback.searchParams.set("flow", "oauth");
  callback.searchParams.set("provider", provider);
  callback.searchParams.set("next", resolveEmailAuthReturnTo(returnTo, "/app"));
  if (referralCode && /^[A-Z0-9]{10}$/.test(referralCode)) {
    callback.searchParams.set("ref", referralCode);
  }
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
  forceReauthentication = false,
  referralCode: string | null = null,
): Promise<void> {
  const redirectTo = buildSocialAuthRedirect(siteOrigin, provider, returnTo, referralCode);
  const { error } = await client.auth.signInWithOAuth({
    provider,
    // Keep Google sign-in limited to the identity claims Supabase needs. Since
    // this explicit scope list replaces the provider defaults, include email
    // and profile as well as OpenID Connect; requesting only `openid` can
    // complete Google's handoff without the email claim Supabase needs.
    options: {
      redirectTo,
      scopes: provider === "google" ? "openid email profile" : "email name",
      ...(forceReauthentication ? { queryParams: { prompt: "login" } } : {}),
    },
  });
  if (error) throw error;
}
