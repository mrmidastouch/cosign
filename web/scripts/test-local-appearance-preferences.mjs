import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import { createClient } from "@supabase/supabase-js";
import { loadAppearance, saveAppearance } from "../src/lib/supabase/appearance.ts";

const repoRoot = fileURLToPath(new URL("../../", import.meta.url));
const localApiPort = 54321;
const userIds = [];
const clients = [];

function localApiOrigin(value) {
  let api;
  try {
    api = new URL(value);
  } catch {
    throw new Error("Local Supabase is unavailable. Start the Cosign local stack first.");
  }
  assert.equal(api.protocol, "http:", "Supabase API must use local HTTP");
  assert.ok(["127.0.0.1", "localhost"].includes(api.hostname), "Supabase API must be loopback");
  assert.equal(api.port, String(localApiPort), "Supabase API must use local port 54321");
  return api.origin;
}

function localSupabaseValues() {
  let dockerHost = "";
  try {
    dockerHost = execFileSync("docker", [
      "context", "inspect", "colima-cosign", "--format",
      '{{(index .Endpoints "docker").Host}}',
    ], { cwd: repoRoot, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    // A default local Docker socket is supported when Colima is not installed.
  }

  const env = { ...process.env };
  if (dockerHost) env.DOCKER_HOST = dockerHost;
  let status;
  try {
    status = execFileSync("supabase", ["--workdir", repoRoot, "status", "--output", "env"], {
      cwd: repoRoot,
      env,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch {
    throw new Error("Could not read local Supabase status. Start the local stack first.");
  }

  const values = new Map();
  for (const line of status.split(/\r?\n/)) {
    const match = line.match(/^(?:export\s+)?([A-Z][A-Z0-9_]*)=(.*)$/);
    if (!match) continue;
    let value = match[2].trim();
    if ((value.startsWith("'") && value.endsWith("'"))
        || (value.startsWith('"') && value.endsWith('"'))) {
      value = value.slice(1, -1);
    }
    values.set(match[1], value);
  }
  return { values, dockerEnv: env };
}

function clientFor(url, key) {
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  });
}

async function createConfirmedAccount(admin, url, publishableKey, role) {
  const suffix = randomUUID();
  const email = `cosign-local-appearance-${suffix}@example.test`;
  const password = `Cosign-${randomBytes(24).toString("base64url")}!7`;
  const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
  assert.ifError(error);
  assert.ok(data.user?.id, "local Auth must create the synthetic user");
  userIds.push(data.user.id);

  const client = clientFor(url, publishableKey);
  clients.push(client);
  const signIn = await client.auth.signInWithPassword({ email, password });
  assert.ifError(signIn.error);
  assert.equal(signIn.data.user?.id, data.user.id, "synthetic account must sign in through Auth");

  const { error: identityError } = await client.rpc(
    role === "creator" ? "begin_creator_signup" : "begin_brand_signup",
    { p_handle: `appearance_${suffix.slice(0, 12)}`, p_display_name: `Local ${role} appearance test` },
  );
  assert.ifError(identityError);
  return { client, email, password, userId: data.user.id };
}

async function freshClientFor(account, url, publishableKey) {
  const client = clientFor(url, publishableKey);
  clients.push(client);
  const { error } = await client.auth.signInWithPassword({
    email: account.email,
    password: account.password,
  });
  assert.ifError(error);
  return client;
}

function deleteSyntheticAuthRows(dockerEnv, ids) {
  const uniqueIds = [...new Set(ids)];
  if (uniqueIds.length === 0) return;
  for (const id of uniqueIds) {
    assert.match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
      "cleanup accepts only UUIDs returned by local Auth");
  }
  const idsSql = uniqueIds.map((id) => `'${id.toLowerCase()}'::uuid`).join(",");
  const sql = `begin;
    delete from public.brand_memberships where user_id in (${idsSql});
    delete from public.brand_workspaces where created_by_user_id in (${idsSql});
    delete from public.creator_accounts where user_id in (${idsSql});
    delete from public.profiles where owner_user_id in (${idsSql});
    delete from auth.users where id in (${idsSql});
    commit;
    do $$ begin
      if exists (select 1 from auth.users where id in (${idsSql})) then
        raise exception 'synthetic Auth cleanup incomplete';
      end if;
      if exists (select 1 from public.user_preferences where user_id in (${idsSql})) then
        raise exception 'synthetic preference cleanup incomplete';
      end if;
      if exists (select 1 from public.profiles where owner_user_id in (${idsSql})) then
        raise exception 'synthetic profile cleanup incomplete';
      end if;
    end $$;`;
  try {
    execFileSync("docker", [
      "exec", "supabase_db_cosign", "psql", "-U", "postgres", "-d", "postgres",
      "-v", "ON_ERROR_STOP=1", "-c", sql,
    ], {
      cwd: repoRoot,
      env: dockerEnv,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch {
    throw new Error("Could not remove the synthetic identities from the local database.");
  }
}

async function main() {
  const { values, dockerEnv } = localSupabaseValues();
  const apiOrigin = localApiOrigin(values.get("API_URL"));
  const publishableKey = values.get("PUBLISHABLE_KEY") ?? values.get("ANON_KEY");
  const serviceRoleKey = values.get("SERVICE_ROLE_KEY");
  assert.ok(publishableKey, "local Supabase publishable key is unavailable");
  assert.ok(serviceRoleKey, "local Supabase admin key is unavailable for cleanup");

  const admin = clientFor(apiOrigin, serviceRoleKey);
  const health = await fetch(new URL("/auth/v1/health", apiOrigin));
  assert.equal(health.status, 200, "local Supabase Auth must be healthy");

  try {
    const creator = await createConfirmedAccount(admin, apiOrigin, publishableKey, "creator");
    const brand = await createConfirmedAccount(admin, apiOrigin, publishableKey, "brand");

    assert.equal(await saveAppearance(creator.client, "dark"), "dark");
    assert.equal(await saveAppearance(brand.client, "light"), "light");
    console.log("PASS Creator and Brand accounts save separate appearance settings through authenticated clients");

    await creator.client.auth.signOut();
    await brand.client.auth.signOut();
    const creatorOnFreshSession = await freshClientFor(creator, apiOrigin, publishableKey);
    const brandOnFreshSession = await freshClientFor(brand, apiOrigin, publishableKey);
    assert.equal(await loadAppearance(creatorOnFreshSession), "dark");
    assert.equal(await loadAppearance(brandOnFreshSession), "light");
    console.log("PASS appearance survives sign-out and a fresh authenticated session");

    const privateRead = await creatorOnFreshSession.from("user_preferences")
      .select("appearance").eq("user_id", brand.userId).maybeSingle();
    assert.ifError(privateRead.error);
    assert.equal(privateRead.data, null, "Creator must not read Brand's setting");

    const foreignInsert = await creatorOnFreshSession.from("user_preferences")
      .insert({ user_id: brand.userId, appearance: "dark" }).select("appearance").single();
    assert.ok(foreignInsert.error, "Creator must not create another account's setting");

    const foreignUpdate = await creatorOnFreshSession.from("user_preferences")
      .update({ appearance: "dark" }).eq("user_id", brand.userId).select("appearance");
    assert.ifError(foreignUpdate.error);
    assert.deepEqual(foreignUpdate.data, [], "Creator must not update Brand's setting");
    assert.equal(await loadAppearance(brandOnFreshSession), "light");
    console.log("PASS row-level security blocks cross-account appearance reads and writes");
  } finally {
    for (const client of clients) await client.auth.signOut().catch(() => {});
    deleteSyntheticAuthRows(dockerEnv, userIds);
  }
  console.log("CLEANED local synthetic users and settings; no hosted account or data was used");
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
