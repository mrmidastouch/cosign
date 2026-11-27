function isLoopbackOrigin(value: string) {
  const url = new URL(value);
  return url.protocol === "http:" && ["127.0.0.1", "localhost"].includes(url.hostname)
    && !url.username && !url.password && url.pathname === "/" && !url.search && !url.hash;
}

export function creatorWalletWithdrawalPreviewAllowed(
  enabled: string | undefined, environment: string | undefined, siteOrigin: string, supabaseURL: string,
) {
  if (enabled !== "true" || environment !== "development") return false;
  try {
    return isLoopbackOrigin(siteOrigin) && isLoopbackOrigin(supabaseURL);
  } catch {
    return false;
  }
}
