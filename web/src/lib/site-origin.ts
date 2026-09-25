// Use one configured origin for outgoing Auth links and callback redirects.
// In particular, never derive the post-login destination from a request Host.
export function getSiteOrigin(): string {
  const configured = process.env.COSIGN_SITE_ORIGIN;
  if (!configured) throw new Error("Cosign site origin is missing.");

  let parsed: URL;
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
