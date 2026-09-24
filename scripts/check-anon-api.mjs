const baseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;

if (!baseUrl || !publishableKey) {
  throw new Error("Set NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY");
}

async function get(table, columns) {
  const url = new URL(`/rest/v1/${table}`, baseUrl);
  url.searchParams.set("select", columns);
  url.searchParams.set("limit", "1");
  const response = await fetch(url, {
    headers: { apikey: publishableKey, Accept: "application/json" },
  });
  if (response.status === 200) {
    return { status: response.status, body: await response.json() };
  }
  const error = await response.json();
  return { status: response.status, code: error.code };
}

function assertAllowed(label, result) {
  if (result.status !== 200 || !Array.isArray(result.body)) {
    throw new Error(`${label}: expected a readable list, got HTTP ${result.status}`);
  }
  console.log(`${label}: allowed`);
}

function assertDenied(label, result) {
  if (![401, 403].includes(result.status) || result.code !== "42501") {
    throw new Error(`${label}: expected permission denial, got HTTP ${result.status}`);
  }
  console.log(`${label}: denied`);
}

assertAllowed(
  "Public profile columns",
  await get("profiles", "id,kind,handle,display_name,avatar_path,bio,published_at,created_at,updated_at"),
);
assertDenied("Profile select=*", await get("profiles", "*"));
assertDenied("Audit events", await get("audit_events", "id"));
assertDenied("Brand workspaces", await get("brand_workspaces", "id"));
