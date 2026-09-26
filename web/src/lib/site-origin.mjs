// Use one configured origin for outgoing Auth links and callback redirects.
// In particular, never derive the post-login destination from a request Host.
/** @returns {string} */
export function getSiteOrigin() {
  const configured = process.env.COSIGN_SITE_ORIGIN;
  if (!configured) throw new Error("Cosign site origin is missing.");

  let parsed;
  try {
    parsed = new URL(configured);
  } catch {
    throw new Error("Cosign site origin is invalid.");
  }
  const local = ["localhost", "127.0.0.1"].includes(parsed.hostname);
  if ((parsed.protocol !== "https:" && !(local && parsed.protocol === "http:"))
      || (local && process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV !== "development")
      || parsed.username || parsed.password || parsed.pathname !== "/"
      || parsed.search || parsed.hash) {
    throw new Error("Cosign site origin must be a trusted HTTPS origin or local development URL.");
  }
  return parsed.origin;
}

// SEO metadata can be built before the founder selects a production host.
// Keep that state explicit, while still rejecting any configured invalid URL.
/** @returns {string | null} */
export function getOptionalSiteOrigin() {
  if (!process.env.COSIGN_SITE_ORIGIN) return null;
  return getSiteOrigin();
}
