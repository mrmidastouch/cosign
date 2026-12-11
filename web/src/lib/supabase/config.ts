export function getSupabaseConfig() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  const environment = process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;

  if (!url || !publishableKey || !environment) {
    throw new Error("Supabase public client configuration is missing.");
  }

  if (!["development", "staging", "production"].includes(environment)) {
    throw new Error("Choose a valid Cosign backend environment.");
  }

  let parsedURL: URL;
  try {
    parsedURL = new URL(url);
  } catch {
    throw new Error("Supabase URL is invalid.");
  }
  const isLocal = ["localhost", "127.0.0.1"].includes(parsedURL.hostname);
  if (isLocal && environment !== "development") {
    throw new Error("Only development may use a local Supabase URL.");
  }
  if (!isLocal && parsedURL.protocol !== "https:") {
    throw new Error("Remote Supabase URL must use HTTPS.");
  }

  const host = parsedURL.hostname.toLowerCase();
  const productionHosts = new Set([
    "hecmarjdbxnconcipnxp.supabase.co",
    "auth.join-cosign.com",
  ]);
  const stagingCustomHost = "auth-staging.join-cosign.com";
  const isProductionHost = productionHosts.has(host);
  const hostMatchesEnvironment = isProductionHost
    ? environment === "production"
    : host === stagingCustomHost
      ? environment === "staging"
      : environment !== "production";
  if (!hostMatchesEnvironment) {
    throw new Error("Supabase project and Cosign backend environment do not match.");
  }
  if (environment === "production" && parsedURL.protocol !== "https:") {
    throw new Error("Production Supabase URL must use HTTPS.");
  }
  if (!publishableKey.startsWith("sb_publishable_")) {
    throw new Error("Use a Supabase publishable key for the public client.");
  }

  return { url, publishableKey };
}
