const localHosts = new Set(["localhost", "127.0.0.1"]);
const productionHost = "hecmarjdbxnconcipnxp.supabase.co";
const stagingHost = "uezrfdruqotvwzlzglqi.supabase.co";

export function accountLifecyclePreviewAllowed({
  enabled,
  backendEnvironment,
  siteOrigin,
  supabaseURL,
}) {
  if (enabled !== "true" || !siteOrigin || !supabaseURL) return false;

  let site;
  let supabase;
  try {
    site = new URL(siteOrigin);
    supabase = new URL(supabaseURL);
  } catch {
    return false;
  }

  if (supabase.hostname === productionHost
      || site.username || site.password || site.pathname !== "/"
      || site.search || site.hash) return false;

  const loopbackSite = localHosts.has(site.hostname)
    && ["http:", "https:"].includes(site.protocol);
  const localDevelopment = backendEnvironment === "development"
    && loopbackSite
    && localHosts.has(supabase.hostname)
    && ["http:", "https:"].includes(supabase.protocol);
  if (localDevelopment) return true;

  // The website calls owner-authorized lifecycle RPCs directly, so a local
  // QA server can exercise them against the exact non-production Staging
  // project without deploying the Edge Function or exposing a public origin.
  // Do not extend this to hosted Staging or any other Supabase project.
  const localStagingDevelopment = backendEnvironment === "development"
    && loopbackSite
    && supabase.protocol === "https:"
    && supabase.hostname === stagingHost;
  if (localStagingDevelopment) return true;

  return backendEnvironment === "staging"
    && site.protocol === "https:"
    && !localHosts.has(site.hostname)
    && supabase.protocol === "https:"
    && supabase.hostname === stagingHost;
}
