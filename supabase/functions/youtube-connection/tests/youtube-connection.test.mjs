import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import {
  createYouTubeConnectionHandler,
  youtubeConnectionInternals,
} from "../../_shared/youtube-connection.mjs";
import { parseYouTubeWebAuthorization } from "../../../../web/src/lib/youtube-web-connection.mjs";
import { parseYouTubeChannelOptions, parseYouTubeWebCompletion } from "../../../../web/src/lib/youtube-web-connection.mjs";

const fetchChannels = youtubeConnectionInternals.fetchChannels;

function channel(id, title) {
  return { id, snippet: { title } };
}

test("YouTube identity lookup lists and sorts channels owned by the authorized Google account", async () => {
  let requestedURL;
  const channels = await fetchChannels({
    accessToken: "access-token",
    fetcher: async (input) => {
      requestedURL = new URL(input);
      return Response.json({ items: [
        channel("UC456", "Second channel"),
        channel("UC123", "Cosign QA Channel"),
      ] });
    },
  });

  assert.equal(requestedURL.searchParams.get("mine"), "true");
  assert.equal(requestedURL.searchParams.get("maxResults"), "50");
  assert.deepEqual(channels, [
    { channelID: "UC123", displayName: "Cosign QA Channel" },
    { channelID: "UC456", displayName: "Second channel" },
  ]);
});

test("YouTube identity lookup follows Google pagination to include every owned channel", async () => {
  const requested = [];
  const channels = await fetchChannels({
    accessToken: "access-token",
    fetcher: async (input) => {
      const url = new URL(input);
      requested.push(url.searchParams.get("pageToken"));
      return requested.length === 1
        ? Response.json({ items: [channel("UC123", "First channel")], nextPageToken: "page-two" })
        : Response.json({ items: [channel("UC456", "Second channel")] });
    },
  });

  assert.deepEqual(requested, [null, "page-two"]);
  assert.equal(channels.length, 2);
});

test("YouTube identity lookup distinguishes an account with no channel", async () => {
  await assert.rejects(
    fetchChannels({
      accessToken: "access-token",
      fetcher: async () => Response.json({ items: [] }),
    }),
    { message: "channel_required" },
  );
});

test("YouTube identity lookup fails closed when an owned channel identity is malformed", async () => {
  await assert.rejects(
    fetchChannels({
      accessToken: "access-token",
      fetcher: async () => Response.json({
        items: [channel("UC123", "First channel"), channel("bad id", "Invalid channel")],
      }),
    }),
    { message: "identity_unavailable" },
  );
});

test("OAuth callback rejects a token containing previously granted identity scopes", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const calls = [];
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname.endsWith("/claim_youtube_oauth_attempt")) {
        calls.push("claim");
        return Response.json({
          creator_user_id: "b9ea6d5c-4f27-4a9d-8e71-20f68f855771",
          code_verifier: "V".repeat(43), redirect_uri: callbackURL, completion_surface: "ios",
        });
      }
      if (url.href === "https://oauth2.googleapis.com/token") {
        calls.push("token");
        return Response.json({ access_token: "access-token", refresh_token: "refresh-token",
          token_type: "Bearer", expires_in: 3600,
          scope: [...youtubeConnectionInternals.requiredScopes, "openid", "email"].join(" ") });
      }
      if (url.pathname.endsWith("/fail_youtube_oauth_attempt")) {
        calls.push("fail");
        assert.equal(JSON.parse(init.body).p_failure_code, "scope_unavailable");
        return Response.json(true);
      }
      throw new Error(`Unexpected request: ${url.origin}${url.pathname}`);
    },
  });
  const callback = new URL(`${projectURL}/youtube-connection/callback`);
  callback.search = new URLSearchParams({ state, code: "oauth-code" }).toString();
  const response = await handler(new Request(callback));
  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "failed");
  assert.deepEqual(calls, ["claim", "token", "fail"]);
});

test("OAuth callback stores encrypted choices and never selects an arbitrary channel", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const scopes = [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ];
  const rpcCalls = [];
  let revoked = false;
  let savedOptions;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname.endsWith("/claim_youtube_oauth_attempt")) {
        rpcCalls.push(["claim", JSON.parse(init.body)]);
        return Response.json({
          creator_user_id: ownerID,
          code_verifier: "V".repeat(43),
          redirect_uri: callbackURL,
          completion_surface: "ios",
        });
      }
      if (url.href === "https://oauth2.googleapis.com/token") {
        return Response.json({
          access_token: "short-lived-access-token",
          refresh_token: "long-lived-refresh-token",
          token_type: "Bearer",
          expires_in: 3600,
          scope: scopes.join(" "),
        });
      }
      if (url.href.startsWith("https://www.googleapis.com/youtube/v3/channels?")) {
        assert.equal(url.searchParams.get("maxResults"), "50");
        return Response.json({
          items: [channel("UC123", "First channel"), channel("UC456", "Second channel")],
        });
      }
      if (url.pathname.endsWith("/save_youtube_oauth_channel_selection")) {
        savedOptions = JSON.parse(init.body);
        rpcCalls.push(["save", savedOptions]);
        return Response.json(true);
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        revoked = true;
        assert.equal(new URLSearchParams(init.body).get("token"), "long-lived-refresh-token");
        return new Response(null, { status: 200 });
      }
      if (url.pathname.endsWith("/fail_youtube_oauth_attempt")) {
        rpcCalls.push(["fail", JSON.parse(init.body)]);
        return Response.json(true);
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });

  const callbackURLWithGoogleMetadata = new URL(callbackURL);
  // Supabase Edge Runtime removes the /functions/v1 gateway prefix before Deno.serve.
  callbackURLWithGoogleMetadata.pathname = "/youtube-connection/callback";
  callbackURLWithGoogleMetadata.search = new URLSearchParams({
    state,
    code: "oauth-code",
    scope: scopes.join(" "),
    authuser: "0",
    prompt: "consent",
    iss: "https://accounts.google.com",
  }).toString();
  const response = await handler(new Request(callbackURLWithGoogleMetadata));
  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "multiple_channels");
  assert.equal(revoked, false);
  assert.deepEqual(rpcCalls.map(([name]) => name), ["claim", "save"]);
  assert.deepEqual(savedOptions.p_channel_options, [
    { channel_id: "UC123", display_name: "First channel" },
    { channel_id: "UC456", display_name: "Second channel" },
  ]);
  assert.notEqual(savedOptions.p_encrypted_tokens, "long-lived-refresh-token");
  assert.equal(youtubeConnectionInternals.callbackQuery(new URL(
    `${callbackURL}?state=${state}&code=oauth-code&unexpected=value`,
  )), null);
  const wrongIssuerURL = new URL(callbackURL);
  wrongIssuerURL.search = new URLSearchParams({
    state,
    code: "oauth-code",
    iss: "https://attacker.example",
  }).toString();
  assert.equal(youtubeConnectionInternals.callbackQuery(wrongIssuerURL), null);
});

test("OAuth callback explains that a YouTube channel is required and revokes the unused grant", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const scopes = [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ];
  const rpcCalls = [];
  let revoked = false;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname.endsWith("/claim_youtube_oauth_attempt")) {
        rpcCalls.push(["claim", JSON.parse(init.body)]);
        return Response.json({
          creator_user_id: ownerID,
          code_verifier: "V".repeat(43),
          redirect_uri: callbackURL,
          completion_surface: "ios",
        });
      }
      if (url.href === "https://oauth2.googleapis.com/token") {
        return Response.json({
          access_token: "short-lived-access-token",
          refresh_token: "unused-refresh-token",
          token_type: "Bearer",
          expires_in: 3600,
          scope: scopes.join(" "),
        });
      }
      if (url.href.startsWith("https://www.googleapis.com/youtube/v3/channels?")) {
        return Response.json({ items: [] });
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        revoked = true;
        assert.equal(new URLSearchParams(init.body).get("token"), "unused-refresh-token");
        return new Response(null, { status: 200 });
      }
      if (url.pathname.endsWith("/fail_youtube_oauth_attempt")) {
        rpcCalls.push(["fail", JSON.parse(init.body)]);
        return Response.json(true);
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });

  const response = await handler(new Request(`${callbackURL}?state=${state}&code=oauth-code`));
  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "channel_required");
  assert.equal(revoked, true);
  assert.deepEqual(rpcCalls.map(([name]) => name), ["claim", "fail"]);
  assert.equal(rpcCalls[1][1].p_failure_code, "identity_unavailable");
});

test("channel selection returns only owner-authorized channel metadata", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  let selectionRequest;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/get_youtube_oauth_channel_options")) {
        selectionRequest = JSON.parse(init.body);
        return Response.json({
          status: "ready",
          channels: [
            { channel_id: "UC123", display_name: "Brand channel" },
            { channel_id: "UC456", display_name: "Personal channel" },
          ],
        });
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request("https://project.supabase.co/functions/v1/youtube-connection", {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "list_channels", state }),
  }));

  assert.equal(response.status, 200);
  assert.equal(selectionRequest.p_creator_user_id, ownerID);
  assert.equal(selectionRequest.p_state_hash.length, 64);
  assert.deepEqual((await response.json()).channels.map((value) => value.channel_id), ["UC123", "UC456"]);
});

test("web callback preserves multiple owned channels for explicit selection", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const origin = "https://staging.example.com";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const scopes = ["https://www.googleapis.com/auth/youtube.readonly", "https://www.googleapis.com/auth/yt-analytics.readonly"];
  let saved;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL, SUPABASE_PUBLISHABLE_KEY: "public-key", SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com", COSIGN_YOUTUBE_CLIENT_SECRET: "secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL, COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS: origin, COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname.endsWith("/claim_youtube_oauth_attempt")) return Response.json({
        creator_user_id: "b9ea6d5c-4f27-4a9d-8e71-20f68f855771", code_verifier: "V".repeat(43),
        redirect_uri: callbackURL, completion_surface: "web", completion_web_origin: origin,
      });
      if (url.href === "https://oauth2.googleapis.com/token") return Response.json({
        access_token: "access-token", refresh_token: "refresh-token", token_type: "Bearer", expires_in: 3600, scope: scopes.join(" "),
      });
      if (url.href.startsWith("https://www.googleapis.com/youtube/v3/channels?")) return Response.json({
        items: [channel("UC123", "First"), channel("UC456", "Second")],
      });
      if (url.pathname.endsWith("/save_youtube_oauth_channel_selection")) { saved = JSON.parse(init.body); return Response.json(true); }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(`${callbackURL}?state=${state}&code=oauth-code`));
  const destination = new URL(response.headers.get("location"));
  assert.equal(response.status, 303);
  assert.equal(destination.origin, origin);
  assert.equal(destination.searchParams.get("youtube_result"), "multiple_channels");
  assert.equal(destination.searchParams.get("youtube_state"), state);
  assert.deepEqual(parseYouTubeChannelOptions({ ok: true, channels: saved.p_channel_options }), [
    { id: "UC123", name: "First" }, { id: "UC456", name: "Second" },
  ]);
  assert.equal(JSON.stringify(saved).includes("refresh-token"), false);
  assert.equal(parseYouTubeChannelOptions({ ok: true, channels: [saved.p_channel_options[0], saved.p_channel_options[0]] }), null);
});

test("channel selection re-encrypts tokens for the selected channel and never returns credentials", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(state));
  const stateHash = [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const scopes = [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ];
  const config = youtubeConnectionInternals.configuration({
    SUPABASE_URL: projectURL,
    SUPABASE_PUBLISHABLE_KEY: "public-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
    COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
    COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ENABLED: "true",
  });
  const pending = await youtubeConnectionInternals.encryptPendingTokenBundle(
    config, ownerID, stateHash, {
      access_token: "short-lived-access-token",
      refresh_token: "long-lived-refresh-token",
      granted_scopes: scopes,
    },
  );
  let stored;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/get_youtube_oauth_channel_selection_material")) {
        assert.equal(JSON.parse(init.body).p_channel_id, "UC456");
        return Response.json({
          state_hash: stateHash,
          creator_user_id: ownerID,
          channel_id: "UC456",
          display_name: "Personal channel",
          encrypted_tokens: pending.encrypted_tokens,
          nonce: pending.nonce,
          access_expires_at: new Date(Date.now() + 30 * 60_000).toISOString(),
          granted_scopes: scopes,
        });
      }
      if (url.pathname.endsWith("/store_youtube_oauth_connection")) {
        stored = JSON.parse(init.body);
        return Response.json({
          id: "40ec8490-33e1-40ca-9716-918d14e4af8c",
          platform: "youtube",
          state: "connected",
          ownership_verified_at: new Date().toISOString(),
        });
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request("https://project.supabase.co/functions/v1/youtube-connection", {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "select_channel", state, channel_id: "UC456" }),
  }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.equal(body.connection.platform, "youtube");
  assert.equal(JSON.stringify(body).includes("long-lived-refresh-token"), false);
  assert.notEqual(stored.p_encrypted_tokens, pending.encrypted_tokens);
  const storedBundle = await youtubeConnectionInternals.decryptTokenBundle(
    config, ownerID, "UC456", stored.p_encrypted_tokens, stored.p_nonce,
  );
  assert.equal(storedBundle.refresh_token, "long-lived-refresh-token");
});

test("expired channel selection clears the pending grant and revokes Google access", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(state));
  const stateHash = [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const env = {
    SUPABASE_URL: projectURL,
    SUPABASE_PUBLISHABLE_KEY: "public-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
    COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
    COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ENABLED: "true",
  };
  const config = youtubeConnectionInternals.configuration(env);
  const pending = await youtubeConnectionInternals.encryptPendingTokenBundle(
    config, ownerID, stateHash, {
      access_token: "short-lived-access-token",
      refresh_token: "expired-selection-refresh-token",
      granted_scopes: [
        "https://www.googleapis.com/auth/youtube.readonly",
        "https://www.googleapis.com/auth/yt-analytics.readonly",
      ],
    },
  );
  let revoked = false;
  const handler = createYouTubeConnectionHandler({
    env,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/get_youtube_oauth_channel_selection_material")) return Response.json(null);
      if (url.pathname.endsWith("/get_youtube_oauth_channel_options")) {
        return Response.json({ status: "expired" });
      }
      if (url.pathname.endsWith("/cancel_youtube_oauth_channel_selection")) {
        return Response.json({
          ok: true,
          state_hash: stateHash,
          creator_user_id: ownerID,
          encrypted_tokens: pending.encrypted_tokens,
          nonce: pending.nonce,
        });
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        revoked = true;
        assert.equal(new URLSearchParams(init.body).get("token"), "expired-selection-refresh-token");
        return new Response(null, { status: 200 });
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "select_channel", state, channel_id: "UC456" }),
  }));

  assert.equal(response.status, 410);
  assert.equal((await response.json()).error, "channel_selection_expired");
  assert.equal(revoked, true);
});

test("ambiguous selection save recovers the owner-scoped completed connection without revoking it", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(state));
  const stateHash = [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const scopes = [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ];
  const env = {
    SUPABASE_URL: projectURL,
    SUPABASE_PUBLISHABLE_KEY: "public-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
    COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
    COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ENABLED: "true",
  };
  const config = youtubeConnectionInternals.configuration(env);
  const pending = await youtubeConnectionInternals.encryptPendingTokenBundle(
    config, ownerID, stateHash, {
      access_token: "short-lived-access-token",
      refresh_token: "saved-connection-refresh-token",
      granted_scopes: scopes,
    },
  );
  let revoked = false;
  let cancellationAttempted = false;
  const handler = createYouTubeConnectionHandler({
    env,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/get_youtube_oauth_channel_selection_material")) {
        return Response.json({
          state_hash: stateHash,
          creator_user_id: ownerID,
          channel_id: "UC456",
          display_name: "Personal channel",
          encrypted_tokens: pending.encrypted_tokens,
          nonce: pending.nonce,
          access_expires_at: new Date(Date.now() + 30 * 60_000).toISOString(),
          granted_scopes: scopes,
        });
      }
      if (url.pathname.endsWith("/store_youtube_oauth_connection")) {
        return Response.json({ message: "response timed out after commit" }, { status: 504 });
      }
      if (url.pathname.endsWith("/get_youtube_oauth_completion")) {
        return Response.json({
          id: "40ec8490-33e1-40ca-9716-918d14e4af8c",
          platform: "youtube",
          display_handle: "Personal channel",
          state: "connected",
          ownership_verified_at: new Date().toISOString(),
        });
      }
      if (url.pathname.endsWith("/get_youtube_disconnect_material")) {
        const payload = JSON.parse(init.body);
        assert.equal(payload.p_creator_user_id, ownerID);
        return Response.json({ channel_id: "UC456", encrypted_tokens: "private", nonce: "private" });
      }
      if (url.pathname.endsWith("/cancel_youtube_oauth_channel_selection")) {
        cancellationAttempted = true;
        return Response.json({ ok: false });
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        revoked = true;
        return new Response(null, { status: 200 });
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "select_channel", state, channel_id: "UC456" }),
  }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.equal(body.connection.state, "connected");
  assert.equal(cancellationAttempted, false);
  assert.equal(revoked, false);
});

test("selection receipt confirms only the requested channel for the authenticated owner", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL, SUPABASE_PUBLISHABLE_KEY: "public-key", SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com", COSIGN_YOUTUBE_CLIENT_SECRET: "secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios", COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/get_youtube_oauth_completion")) {
        assert.equal(JSON.parse(init.body).p_creator_user_id, ownerID);
        return Response.json({ id: "40ec8490-33e1-40ca-9716-918d14e4af8c", platform: "youtube",
          state: "healthy", ownership_verified_at: new Date().toISOString() });
      }
      if (url.pathname.endsWith("/get_youtube_disconnect_material")) {
        assert.equal(JSON.parse(init.body).p_creator_user_id, ownerID);
        return Response.json({ channel_id: "UC456", encrypted_tokens: "secret-token", nonce: "secret-nonce" });
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  for (const [channelID, expected] of [["UC456", 200], ["UC123", 409]]) {
    const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
      method: "POST", headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
      body: JSON.stringify({ action: "selection_receipt", state, channel_id: channelID }),
    }));
    assert.equal(response.status, expected);
    const result = await response.json();
    if (expected === 409) assert.equal(result.error, "selection_mismatch");
    const body = JSON.stringify(result);
    assert.equal(body.includes("secret-token"), false);
    assert.equal(body.includes("secret-nonce"), false);
  }
});

test("campaign-post OAuth is server-bound to the channel selected for the deal", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const scopes = [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ];
  let storedChannelID;
  let channelPickerOpened = false;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname.endsWith("/claim_youtube_oauth_attempt")) {
        return Response.json({
          creator_user_id: ownerID,
          code_verifier: "V".repeat(43),
          redirect_uri: callbackURL,
          completion_surface: "ios",
          expected_channel_id: "UC456",
        });
      }
      if (url.href === "https://oauth2.googleapis.com/token") {
        return Response.json({
          access_token: "short-lived-access-token",
          refresh_token: "campaign-refresh-token",
          token_type: "Bearer",
          expires_in: 3600,
          scope: scopes.join(" "),
        });
      }
      if (url.href.startsWith("https://www.googleapis.com/youtube/v3/channels?")) {
        return Response.json({ items: [
          channel("UC123", "Other channel"),
          channel("UC456", "Campaign channel"),
        ] });
      }
      if (url.pathname.endsWith("/store_youtube_oauth_connection")) {
        storedChannelID = JSON.parse(init.body).p_channel_id;
        return Response.json({
          id: "40ec8490-33e1-40ca-9716-918d14e4af8c",
          platform: "youtube",
          state: "connected",
          ownership_verified_at: new Date().toISOString(),
        });
      }
      if (url.pathname.endsWith("/save_youtube_oauth_channel_selection")) {
        channelPickerOpened = true;
        return Response.json(true);
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(
    `${callbackURL}?state=${state}&code=authorization-code`,
  ));

  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "connected");
  assert.equal(storedChannelID, "UC456");
  assert.equal(channelPickerOpened, false);
});

test("campaign-post OAuth revokes its grant when Google cannot return the deal's selected channel", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const scopes = [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ];
  let revoked = false;
  let stored = false;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input) => {
      const url = new URL(input);
      if (url.pathname.endsWith("/claim_youtube_oauth_attempt")) {
        return Response.json({
          creator_user_id: ownerID,
          code_verifier: "V".repeat(43),
          redirect_uri: callbackURL,
          completion_surface: "ios",
          expected_channel_id: "UC456",
        });
      }
      if (url.href === "https://oauth2.googleapis.com/token") {
        return Response.json({
          access_token: "short-lived-access-token",
          refresh_token: "wrong-channel-refresh-token",
          token_type: "Bearer",
          expires_in: 3600,
          scope: scopes.join(" "),
        });
      }
      if (url.href.startsWith("https://www.googleapis.com/youtube/v3/channels?")) {
        return Response.json({ items: [channel("UC123", "Different channel")] });
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        revoked = true;
        return new Response(null, { status: 200 });
      }
      if (url.pathname.endsWith("/store_youtube_oauth_connection")) stored = true;
      if (url.pathname.endsWith("/fail_youtube_oauth_attempt")) return Response.json(true);
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(
    `${callbackURL}?state=${state}&code=authorization-code`,
  ));

  assert.equal(response.status, 303);
  assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), "selected_channel_unavailable");
  assert.equal(revoked, true);
  assert.equal(stored, false);
});

test("campaign-post OAuth start forwards only the authenticated deal ID to its dedicated RPC", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const dealID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855772";
  let call;
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/create_youtube_campaign_post_oauth_attempt")) {
        call = JSON.parse(init.body);
        return Response.json(new Date(Date.now() + 600_000).toISOString());
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "start_campaign_post", deal_id: dealID }),
  }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(call.p_creator_user_id, ownerID);
  assert.equal(call.p_deal_id, dealID);
  assert.equal(Object.hasOwn(call, "p_channel_id"), false);
});

const reconnectProjectURL = "https://project.supabase.co";
const reconnectEndpoint = `${reconnectProjectURL}/functions/v1/youtube-connection`;
const reconnectCallbackURL = `${reconnectEndpoint}/callback`;
const reconnectOwnerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
const reconnectConnectionID = "40ec8490-33e1-40ca-9716-918d14e4af8c";
const reconnectScopes = [
  "https://www.googleapis.com/auth/youtube.readonly",
  "https://www.googleapis.com/auth/yt-analytics.readonly",
];

function reconnectHandler(fetcher) {
  return createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: reconnectProjectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: reconnectCallbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher,
  });
}

function reconnectRequest(payload, authorization = "Bearer owner-session") {
  const headers = { "content-type": "application/json" };
  if (authorization) headers.authorization = authorization;
  return new Request(reconnectEndpoint, {
    method: "POST", headers, body: JSON.stringify(payload),
  });
}

test("native reconnect binds the authenticated owner and exact connection to read-only Google OAuth", async () => {
  const calls = [];
  let parameters;
  const handler = reconnectHandler(async (input, init) => {
    const path = new URL(input).pathname;
    calls.push(path);
    if (path === "/auth/v1/user") {
      assert.equal(init.headers.authorization, "Bearer owner-session");
      return Response.json({ id: reconnectOwnerID });
    }
    if (path === "/rest/v1/rpc/create_youtube_reconnect_oauth_attempt") {
      assert.equal(init.headers.authorization, "Bearer service-role-key");
      parameters = JSON.parse(init.body);
      return Response.json(new Date(Date.now() + 600_000).toISOString());
    }
    assert.fail(`Unexpected reconnect fetch: ${path}`);
  });
  const response = await handler(reconnectRequest({
    action: "start_reconnect", connection_id: reconnectConnectionID,
  }));

  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(calls, ["/auth/v1/user", "/rest/v1/rpc/create_youtube_reconnect_oauth_attempt"]);
  assert.equal(body.callback_scheme, "com.join-cosign.ios");
  assert.deepEqual(body.scopes, reconnectScopes);
  assert.match(body.state, /^[A-Za-z0-9_-]{43}$/);
  assert.match(parameters.p_code_verifier, /^[A-Za-z0-9_-]{43,128}$/);
  assert.deepEqual(parameters, {
    p_state_hash: createHash("sha256").update(body.state).digest("hex"),
    p_creator_user_id: reconnectOwnerID,
    p_code_verifier: parameters.p_code_verifier,
    p_redirect_uri: reconnectCallbackURL,
    p_connection_id: reconnectConnectionID,
  });

  const authorizationURL = new URL(body.authorization_url);
  assert.equal(authorizationURL.origin, "https://accounts.google.com");
  assert.equal(authorizationURL.searchParams.get("state"), body.state);
  assert.equal(authorizationURL.searchParams.get("redirect_uri"), reconnectCallbackURL);
  assert.equal(authorizationURL.searchParams.get("prompt"), "consent select_account");
  assert.equal(authorizationURL.searchParams.get("include_granted_scopes"), "false");
  assert.deepEqual(authorizationURL.searchParams.get("scope")?.split(" "), reconnectScopes);
  assert.equal(authorizationURL.searchParams.get("code_challenge_method"), "S256");
  assert.equal(authorizationURL.searchParams.get("code_challenge"),
    createHash("sha256").update(parameters.p_code_verifier).digest("base64url"));
});

test("native reconnect refuses malformed, caller-expanded, and unauthenticated requests", async () => {
  const calls = [];
  const handler = reconnectHandler(async (input, init) => {
    const path = new URL(input).pathname;
    calls.push(path);
    if (path === "/auth/v1/user") {
      return init.headers.authorization === "Bearer expired-session"
        ? Response.json({}, { status: 401 })
        : Response.json({ id: reconnectOwnerID });
    }
    assert.equal(path, "/rest/v1/rpc/create_youtube_reconnect_oauth_attempt");
    return Response.json({ code: "42501" }, { status: 403 });
  });
  const valid = { action: "start_reconnect", connection_id: reconnectConnectionID };
  for (const body of [
    { action: "start_reconnect" },
    { ...valid, connection_id: "UC456" },
    { ...valid, channel_id: "UC456" },
    { ...valid, creator_user_id: reconnectOwnerID },
    { ...valid, deal_id: reconnectConnectionID },
  ]) {
    const response = await handler(reconnectRequest(body));
    assert.equal(response.status, 400);
    assert.deepEqual(await response.json(), { error: "invalid_request" });
  }
  const missingAuth = await handler(reconnectRequest(valid, null));
  assert.equal(missingAuth.status, 401);
  assert.deepEqual(await missingAuth.json(), { error: "auth_required" });
  assert.deepEqual(calls, []);

  const expiredAuth = await handler(reconnectRequest(valid, "Bearer expired-session"));
  assert.equal(expiredAuth.status, 401);
  assert.deepEqual(await expiredAuth.json(), { error: "auth_required" });
  assert.deepEqual(calls, ["/auth/v1/user"]);

  const unavailableConnection = await handler(reconnectRequest(valid));
  assert.equal(unavailableConnection.status, 409);
  assert.deepEqual(await unavailableConnection.json(), { error: "reconnect_unavailable" });
  assert.deepEqual(calls, [
    "/auth/v1/user", "/auth/v1/user", "/rest/v1/rpc/create_youtube_reconnect_oauth_attempt",
  ]);
});

test("native reconnect callback restores only the saved channel and preserves shared grants", async (t) => {
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  const callback = new Request(`${reconnectCallbackURL}?state=${state}&code=authorization-code`);
  const claimPath = "/rest/v1/rpc/claim_youtube_oauth_attempt";
  const tokenPath = "/token";
  const channelsPath = "/youtube/v3/channels";
  const storePath = "/rest/v1/rpc/store_youtube_oauth_connection";
  const failPath = "/rest/v1/rpc/fail_youtube_oauth_attempt";
  const attemptHash = createHash("sha256").update(state).digest("hex");

  for (const scenario of [
    { description: "selects the exact match from multiple Google channels", canStore: true, result: "connected" },
    { description: "fails when Google returns only a different channel", canStore: false, result: "selected_channel_unavailable" },
    { description: "fails when the saved connection changed before storage", canStore: true, stale: true, result: "failed" },
    { description: "fails when storage acknowledges a different connection", canStore: true, wrongConnection: true, result: "failed" },
  ]) {
    await t.test(scenario.description, async () => {
      const calls = [];
      const handler = reconnectHandler(async (input, init = {}) => {
        const url = new URL(input);
        calls.push(url.pathname);
        if (url.pathname === claimPath) {
          assert.deepEqual(JSON.parse(init.body), { p_state_hash: attemptHash });
          return Response.json({
            creator_user_id: reconnectOwnerID,
            code_verifier: "V".repeat(43),
            redirect_uri: reconnectCallbackURL,
            completion_surface: "ios",
            reconnect_connection_id: reconnectConnectionID,
            expected_channel_id: "UC456",
          });
        }
        if (url.href === "https://oauth2.googleapis.com/token") {
          return Response.json({
            access_token: "reconnect-access-token",
            refresh_token: "reconnect-refresh-token",
            token_type: "Bearer",
            expires_in: 3600,
            scope: reconnectScopes.join(" "),
          });
        }
        if (url.origin === "https://www.googleapis.com" && url.pathname === channelsPath) {
          const items = [channel("UC123", "Other owned channel")];
          if (scenario.canStore) items.push(channel("UC456", "Original linked channel"));
          return Response.json({ items });
        }
        if (url.pathname === storePath && scenario.canStore) {
          const parameters = JSON.parse(init.body);
          assert.equal(parameters.p_state_hash, attemptHash);
          assert.equal(parameters.p_channel_id, "UC456");
          assert.equal(parameters.p_display_name, "Original linked channel");
          assert.deepEqual(parameters.p_granted_scopes, reconnectScopes);
          assert.doesNotMatch(init.body, /reconnect-(?:access|refresh)-token/);
          if (scenario.stale) return Response.json({ code: "42501" }, { status: 403 });
          return Response.json({
            id: scenario.wrongConnection ? "8bc1656b-f03d-478b-a091-082a9b428644" : reconnectConnectionID,
            platform: "youtube",
          });
        }
        if (url.pathname === failPath && scenario.result !== "connected") {
          const parameters = JSON.parse(init.body);
          assert.equal(parameters.p_state_hash, attemptHash);
          return Response.json(true);
        }
        assert.fail(`Unexpected reconnect callback fetch: ${url.origin}${url.pathname}`);
      });

      const response = await handler(callback);
      assert.equal(response.status, 303);
      assert.equal(new URL(response.headers.get("location")).searchParams.get("result"), scenario.result);
      assert.deepEqual(calls, [
        claimPath, tokenPath, channelsPath,
        ...(scenario.canStore ? [storePath] : []),
        ...(scenario.result !== "connected" ? [failPath] : []),
      ], "Reconnect must never open channel selection or revoke a Google grant.");
    });
  }
});

test("YouTube OAuth prompts the Creator to choose a Google account", async () => {
  const projectURL = "https://project.supabase.co";
  const callbackURL = `${projectURL}/functions/v1/youtube-connection/callback`;
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const rpcCalls = [];
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL,
      SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: callbackURL,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/create_youtube_oauth_attempt")) {
        rpcCalls.push(JSON.parse(init.body));
        return Response.json(new Date(Date.now() + 600_000).toISOString());
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "start" }),
  }));
  const body = await response.json();
  const authorizationURL = new URL(body.authorization_url);

  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(rpcCalls.length, 1);
  assert.equal(rpcCalls[0].p_creator_user_id, ownerID);
  assert.equal(authorizationURL.searchParams.get("prompt"), "consent select_account");
  assert.equal(authorizationURL.searchParams.get("include_granted_scopes"), "false");
  assert.deepEqual(authorizationURL.searchParams.get("scope")?.split(" "), [
    "https://www.googleapis.com/auth/youtube.readonly",
    "https://www.googleapis.com/auth/yt-analytics.readonly",
  ]);
});

test("the website accepts the actual owner-bound web authorization response", async () => {
  const projectURL = "https://project.supabase.co";
  const siteOrigin = "https://staging.example.com";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL, SUPABASE_PUBLISHABLE_KEY: "public-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
      COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
      COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS: siteOrigin,
      COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/create_youtube_web_oauth_attempt")) {
        return Response.json(new Date(Date.now() + 600_000).toISOString());
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json", origin: siteOrigin },
    body: JSON.stringify({ action: "start", surface: "web" }),
  }));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.ok(parseYouTubeWebAuthorization(body, projectURL));
  const tampered = new URL(body.authorization_url);
  tampered.searchParams.set("prompt", "none");
  assert.equal(parseYouTubeWebAuthorization({ ...body, authorization_url: tampered.href }, projectURL), null);
});

test("completed web connections remain recoverable after sync but not after revocation", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const state = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFG";
  let connectionState = "connected";
  const handler = createYouTubeConnectionHandler({
    env: {
      SUPABASE_URL: projectURL, SUPABASE_PUBLISHABLE_KEY: "public-key", SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
      COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com", COSIGN_YOUTUBE_CLIENT_SECRET: "secret",
      COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
      COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
      COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios", COSIGN_YOUTUBE_ENABLED: "true",
    },
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/get_youtube_oauth_completion")) {
        assert.equal(JSON.parse(init.body).p_creator_user_id, ownerID);
        return Response.json({ id: "40ec8490-33e1-40ca-9716-918d14e4af8c", platform: "youtube",
          state: connectionState, ownership_verified_at: new Date().toISOString() });
      }
      throw new Error(`Unexpected mock request: ${url.href}`);
    },
  });
  for (const status of ["connected", "sync_pending", "healthy", "permission_limited", "revoked", "disconnected"]) {
    connectionState = status;
    const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
      method: "POST", headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
      body: JSON.stringify({ action: "complete", state }),
    }));
    const body = await response.json();
    const active = !["revoked", "disconnected"].includes(status);
    assert.equal(response.status, active ? 200 : 409);
    assert.equal(Boolean(parseYouTubeWebCompletion(body, state)), active);
  }
});

test("disconnect revokes Google access and clears local credentials while connection is disabled", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const connectionID = "9b6900ba-1111-4a88-8111-c5f02df75387";
  const channelID = "UC1234567890123456789012";
  const encryptionKey = Buffer.alloc(32, 7).toString("base64");
  const env = {
    SUPABASE_URL: projectURL,
    SUPABASE_PUBLISHABLE_KEY: "public-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
    COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: encryptionKey,
    COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ENABLED: "false",
  };
  const config = youtubeConnectionInternals.configuration(env);
  const tokenBundle = {
    access_token: "youtube-test-access-token",
    refresh_token: "youtube-test-refresh-token",
    granted_scopes: youtubeConnectionInternals.requiredScopes,
  };
  const encrypted = await youtubeConnectionInternals.encryptTokenBundle(
    config, ownerID, channelID, tokenBundle
  );
  const calls = [];
  const handler = createYouTubeConnectionHandler({
    env,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      calls.push({ url: url.href, init });
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/rpc/get_youtube_disconnect_material")) {
        const body = JSON.parse(init.body);
        assert.deepEqual(body, { p_creator_user_id: ownerID, p_connection_id: connectionID });
        return Response.json({
          channel_id: channelID,
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
        });
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        assert.equal(new URLSearchParams(init.body).get("token"), tokenBundle.refresh_token);
        return new Response(null, { status: 200 });
      }
      if (url.pathname.endsWith("/rpc/finish_youtube_disconnect")) {
        assert.deepEqual(JSON.parse(init.body), {
          p_creator_user_id: ownerID, p_connection_id: connectionID,
        });
        return Response.json(true);
      }
      throw new Error(`Unexpected request: ${url.href}`);
    },
  });

  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "disconnect", connection_id: connectionID }),
  }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.deepEqual(body, {
    ok: true,
    connection: { id: connectionID, state: "disconnected" },
    provider_revocation: "revoked",
  });
  assert.deepEqual(calls.map(({ url }) => {
    const parsed = new URL(url);
    return parsed.origin === projectURL ? parsed.pathname : parsed.href;
  }), [
    "/auth/v1/user",
    "/rest/v1/rpc/get_youtube_disconnect_material",
    "https://oauth2.googleapis.com/revoke",
    "/rest/v1/rpc/finish_youtube_disconnect",
  ]);
  assert.equal(JSON.stringify(body).includes(tokenBundle.refresh_token), false);
});

test("disconnect still clears local credentials and reports manual revocation when Google fails", async () => {
  const projectURL = "https://project.supabase.co";
  const ownerID = "b9ea6d5c-4f27-4a9d-8e71-20f68f855771";
  const connectionID = "9b6900ba-1111-4a88-8111-c5f02df75387";
  const channelID = "UC1234567890123456789012";
  const env = {
    SUPABASE_URL: projectURL,
    SUPABASE_PUBLISHABLE_KEY: "public-key",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-key",
    COSIGN_YOUTUBE_CLIENT_ID: "cosign.apps.googleusercontent.com",
    COSIGN_YOUTUBE_CLIENT_SECRET: "client-secret",
    COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString("base64"),
    COSIGN_YOUTUBE_REDIRECT_URI: `${projectURL}/functions/v1/youtube-connection/callback`,
    COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME: "com.join-cosign.ios",
    COSIGN_YOUTUBE_ENABLED: "false",
  };
  const config = youtubeConnectionInternals.configuration(env);
  const encrypted = await youtubeConnectionInternals.encryptTokenBundle(
    config, ownerID, channelID, {
      access_token: "youtube-test-access-token",
      refresh_token: "youtube-test-refresh-token",
      granted_scopes: youtubeConnectionInternals.requiredScopes,
    }
  );
  let localCredentialsCleared = false;
  const handler = createYouTubeConnectionHandler({
    env,
    fetcher: async (input, init = {}) => {
      const url = new URL(input);
      if (url.pathname === "/auth/v1/user") return Response.json({ id: ownerID });
      if (url.pathname.endsWith("/rpc/get_youtube_disconnect_material")) {
        return Response.json({
          channel_id: channelID,
          encrypted_tokens: encrypted.encrypted_tokens,
          nonce: encrypted.nonce,
        });
      }
      if (url.href === "https://oauth2.googleapis.com/revoke") {
        return Response.json({ error: "temporarily_unavailable" }, { status: 503 });
      }
      if (url.pathname.endsWith("/rpc/finish_youtube_disconnect")) {
        localCredentialsCleared = true;
        return Response.json(true);
      }
      throw new Error(`Unexpected request: ${url.href}`);
    },
  });

  const response = await handler(new Request(`${projectURL}/functions/v1/youtube-connection`, {
    method: "POST",
    headers: { authorization: "Bearer owner-session", "content-type": "application/json" },
    body: JSON.stringify({ action: "disconnect", connection_id: connectionID }),
  }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.equal(localCredentialsCleared, true);
  assert.deepEqual(body, {
    ok: true,
    connection: { id: connectionID, state: "disconnected" },
    provider_revocation: "manual",
  });
  assert.equal(JSON.stringify(body).includes("youtube-test-refresh-token"), false);
});
