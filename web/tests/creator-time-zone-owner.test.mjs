import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { createCreatorStreakOwnerClient } from "../src/lib/supabase/creator-streak-owner-client.ts";

const route = await readFile(new URL(
  "../src/app/app/creator/office/time-zone/page.tsx", import.meta.url,
), "utf8");
const setting = await readFile(new URL(
  "../src/components/desks/creator-time-zone-setting.tsx", import.meta.url,
), "utf8");
test("the time-zone route passes only its authenticated Creator identity", () => {
  assert.match(route, /const \[\{ data: auth, error: authError \}[\s\S]*?getRequestAuthResponse\(client\)/);
  assert.match(route, /if \(authError \|\| !auth\.user\) return redirectToSignIn\(\);/);
  assert.match(route, /<CreatorTimeZoneSetting userId=\{auth\.user\.id\}/);
});

test("saved time-zone reads wait for the matching initial session", () => {
  assert.match(setting, /const authMatchesRef = useRef\(false\)/);
  assert.match(setting, /if \(event === "INITIAL_SESSION"\) \{[\s\S]*?if \(!matchesOwner\)[\s\S]*?invalidateOwner\(\);[\s\S]*?authMatchesRef\.current = true;[\s\S]*?void load\(\);/);
  assert.match(setting, /captureCreatorStreakAccessToken\(client, userId\)/);
  assert.match(setting, /createCreatorStreakOwnerClient\(accessToken\)/);
  assert.match(setting, /if \(!active \|\| !authMatchesRef\.current \|\| request !== ownerGeneration\.current\) return;/);
});

test("time-zone saves recheck the owner and use a token-pinned API client", () => {
  const save = setting.match(/async function save\(event: FormEvent<HTMLFormElement>\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(save, /!authMatchesRef\.current/);
  assert.match(save, /captureCreatorStreakAccessToken\(client, userId\)/);
  assert.match(save, /if \(!authMatchesRef\.current \|\| generation !== ownerGeneration\.current\) return;/);
  assert.match(save, /const ownerClient = createCreatorStreakOwnerClient\(accessToken\)/);
  assert.match(save, /setMyCreatorTimeZone\(ownerClient, selected\.trim\(\)\)/);
});

test("the time-zone client uses the captured token on every request", async (t) => {
  const values = {
    NEXT_PUBLIC_SUPABASE_URL: "https://cosign-qa.invalid",
    NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test",
    NEXT_PUBLIC_COSIGN_BACKEND_ENV: "staging",
  };
  const original = Object.fromEntries(Object.keys(values).map((key) => [key, process.env[key]]));
  Object.assign(process.env, values);
  t.after(() => {
    for (const [key, value] of Object.entries(original)) {
      if (value === undefined) delete process.env[key];
      else process.env[key] = value;
    }
  });

  const request = t.mock.method(globalThis, "fetch", async (url) =>
    Response.json(url.endsWith("/auth/v1/user") ? { id: "owner-a" } : { time_zone: "America/New_York" }),
  );
  const client = createCreatorStreakOwnerClient("captured-owner-a");
  assert.deepEqual((await client.auth.getUser()).data, { user: { id: "owner-a" } });
  const params = { p_time_zone: "America/New_York" };
  assert.deepEqual(await client.rpc("set_my_creator_time_zone", params), {
    data: { time_zone: "America/New_York" }, error: null,
  });
  assert.deepEqual(request.mock.calls.map(({ arguments: [url, options] }) => ({
    url, method: options.method, token: options.headers.Authorization, cache: options.cache,
  })), [
    { url: "https://cosign-qa.invalid/auth/v1/user", method: "GET", token: "Bearer captured-owner-a", cache: "no-store" },
    { url: "https://cosign-qa.invalid/rest/v1/rpc/set_my_creator_time_zone", method: "POST", token: "Bearer captured-owner-a", cache: "no-store" },
  ]);
  assert.deepEqual(JSON.parse(request.mock.calls[1].arguments[1].body), params);
  assert.deepEqual(await client.rpc("unrelated_rpc"), {
    data: null, error: { message: "creator_streak_rpc_unavailable" },
  });
  assert.equal(request.mock.callCount(), 2);
});
