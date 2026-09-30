import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { File } from "node:buffer";
import { fileURLToPath } from "node:url";
import { createClient } from "@supabase/supabase-js";
import {
  createProfileMediaPreviewUrl,
  createProfileMediaUploadPlan,
  uploadAndRegisterProfileMedia,
} from "../src/lib/supabase/profile-media.ts";

const repoRoot = fileURLToPath(new URL("../../", import.meta.url));
const localApiPort = 54321;
const pngBytes = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lB8AAAAASUVORK5CYII=",
  "base64",
);
const userIds = [];
const mediaObjects = [];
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

function deleteSyntheticAuthRows(dockerEnv, ids) {
  const uniqueIds = [...new Set(ids)];
  if (uniqueIds.length === 0) return;
  for (const id of uniqueIds) {
    assert.match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
      "cleanup accepts only UUIDs returned by local Auth");
  }
  const idsSql = uniqueIds.map((id) => `'${id.toLowerCase()}'::uuid`).join(",");
  const idsTextSql = uniqueIds.map((id) => `'${id.toLowerCase()}'`).join(",");
  const sql = `begin;
    delete from public.profile_media_records where owner_user_id in (${idsSql});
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
      if exists (select 1 from public.profile_media_records where owner_user_id in (${idsSql})) then
        raise exception 'synthetic media record cleanup incomplete';
      end if;
      if exists (select 1 from storage.objects where owner_id::text in (${idsTextSql})) then
        raise exception 'synthetic Storage object cleanup incomplete';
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

function clientFor(url, key) {
  return createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  });
}

async function createConfirmedOwner(admin, url, publishableKey) {
  const suffix = randomUUID();
  const email = `cosign-local-media-${suffix}@example.test`;
  const password = `Cosign-${randomBytes(24).toString("base64url")}!7`;
  const { data, error } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
  });
  assert.ifError(error);
  assert.ok(data.user?.id, "local Auth must create the synthetic user");
  userIds.push(data.user.id);

  const client = clientFor(url, publishableKey);
  clients.push(client);
  const signIn = await client.auth.signInWithPassword({ email, password });
  assert.ifError(signIn.error);
  assert.equal(signIn.data.user?.id, data.user.id, "synthetic user must sign in through normal Auth");
  return { client, suffix: suffix.slice(0, 8) };
}

async function createIdentity(client, kind, suffix) {
  const handle = `media_${suffix}`;
  const displayName = kind === "creator" ? "Local Media Creator" : "Local Media Brand";
  const { data: signupId, error: signupError } = await client.rpc(
    kind === "creator" ? "begin_creator_signup" : "begin_brand_signup",
    { p_handle: handle, p_display_name: displayName },
  );
  assert.ifError(signupError);
  assert.equal(typeof signupId, "string", `${kind} signup must return an identity`);

  if (kind === "creator") return signupId;
  const { data, error } = await client.from("brand_workspaces")
    .select("id,profile_id")
    .eq("id", signupId)
    .single();
  assert.ifError(error);
  assert.equal(data?.id, signupId, "Brand owner must read the created workspace");
  assert.equal(typeof data.profile_id, "string", "Brand workspace must resolve its profile");
  return data.profile_id;
}

async function uploadForOwner(client, kind, suffix) {
  const profileId = await createIdentity(client, kind, suffix);
  const file = new File([pngBytes], "avatar.png", { type: "image/png" });
  const plan = createProfileMediaUploadPlan(profileId, kind, file);
  mediaObjects.push({ bucket: plan.bucketId, objectName: plan.objectName });

  const otherBucket = kind === "creator" ? "brand-public-media" : "public-profile-media";
  const crossRoleAttempt = await client.storage.from(otherBucket).upload(
    plan.objectName,
    file,
    { contentType: plan.contentType, upsert: false },
  );
  if (crossRoleAttempt.data?.path) {
    mediaObjects.push({ bucket: otherBucket, objectName: crossRoleAttempt.data.path });
  }
  assert.ok(crossRoleAttempt.error, `${kind} must not upload into the other role's bucket`);

  const storagePath = await uploadAndRegisterProfileMedia(client, plan, file);
  assert.equal(storagePath, `${plan.bucketId}/${plan.objectName}`);

  // The same plan and request ID must reconcile an already uploaded object
  // after a retry, rather than creating an orphan under a new object name.
  assert.equal(await uploadAndRegisterProfileMedia(client, plan, file), storagePath);

  const signedUrl = await createProfileMediaPreviewUrl(client, storagePath);
  const preview = await fetch(signedUrl);
  assert.equal(preview.status, 200, `${kind} owner must read the private image preview`);
  assert.deepEqual(Buffer.from(await preview.arrayBuffer()), pngBytes,
    `${kind} preview must return the exact uploaded image`);
  return { bucket: plan.bucketId, objectName: plan.objectName };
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
    const creatorOwner = await createConfirmedOwner(admin, apiOrigin, publishableKey);
    const creatorMedia = await uploadForOwner(creatorOwner.client, "creator", creatorOwner.suffix);
    console.log("PASS Creator uploads, registers, retries, and previews a private profile image");

    const unrelatedOwner = await createConfirmedOwner(admin, apiOrigin, publishableKey);
    await createIdentity(unrelatedOwner.client, "creator", unrelatedOwner.suffix);
    const outsiderRead = await unrelatedOwner.client.storage.from(creatorMedia.bucket)
      .createSignedUrl(creatorMedia.objectName, 60);
    assert.ok(outsiderRead.error, "another Creator must not sign a private profile image URL");
    console.log("PASS another account cannot read the private Creator image");

    const brandOwner = await createConfirmedOwner(admin, apiOrigin, publishableKey);
    await uploadForOwner(brandOwner.client, "brand", brandOwner.suffix);
    console.log("PASS Brand owner uploads, registers, retries, and previews a private logo");
  } finally {
    for (const client of clients) await client.auth.signOut().catch(() => {});
    const cleanupFailures = [];
    const adminCleanup = clientFor(apiOrigin, serviceRoleKey);
    for (const object of mediaObjects) {
      const { error } = await adminCleanup.storage.from(object.bucket).remove([object.objectName]);
      if (error) cleanupFailures.push(`storage ${error.status ?? "unknown"} ${error.name ?? "error"}`);
    }
    try {
      deleteSyntheticAuthRows(dockerEnv, userIds);
    } catch {
      cleanupFailures.push("local Auth/profile rows");
    }
    if (cleanupFailures.length > 0) {
      throw new Error(`Synthetic local cleanup failed: ${cleanupFailures.join(", ")}.`);
    }
  }
  console.log("CLEANED local synthetic users and images; no hosted account or data was used");
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
