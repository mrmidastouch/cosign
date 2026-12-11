import assert from "node:assert/strict";
import test from "node:test";
import {
  acceptBrandWorkspaceInvitation,
  brandTeamErrorMessage,
  BrandTeamError,
  cancelBrandWorkspaceInvitation,
  changeBrandWorkspaceMemberRole,
  listBrandWorkspaceTeam,
  parseBrandWorkspaceTeamRows,
  removeBrandWorkspaceMember,
  sendBrandWorkspaceInvitation,
} from "../src/lib/supabase/brand-team.ts";
import { signUpWithEmail } from "../src/lib/supabase/email-auth.ts";
import { isBrandTeamInvitationReturnPath } from "../src/lib/supabase/email-auth-routing.mjs";

const workspaceId = "11111111-1111-4111-8111-111111111111";
const ownerId = "22222222-2222-4222-8222-222222222222";
const memberId = "33333333-3333-4333-8333-333333333333";
const inviteId = "44444444-4444-4444-8444-444444444444";
const requestId = "55555555-5555-4555-8555-555555555555";
const createdAt = "2026-10-24T12:00:00.000Z";
const expiresAt = "2026-10-31T12:00:00.000Z";
const token = "a".repeat(43);

function memberRow(overrides = {}) {
  return {
    entry_type: "member", entry_id: ownerId, user_id: ownerId,
    email: "owner@example.com", role: "owner", status: "active",
    created_at: createdAt, expires_at: null, version: 1,
    ...overrides,
  };
}

test("team roster validates the owner RPC result and preserves legacy editor roles", async () => {
  let call;
  const client = {
    rpc: async (name, args) => {
      call = { name, args };
      return { data: [memberRow(), memberRow({
        entry_type: "member", entry_id: memberId, user_id: memberId,
        email: "editor@example.com", role: "editor", version: 3,
      })], error: null };
    },
  };

  const result = await listBrandWorkspaceTeam(client, workspaceId.toUpperCase());
  assert.deepEqual(call, {
    name: "list_brand_workspace_team",
    args: { p_workspace_id: workspaceId },
  });
  assert.equal(result[1].role, "editor");
  assert.equal(result[1].userId, memberId);
});

test("invalid workspace and malformed roster data fail closed", async () => {
  await assert.rejects(listBrandWorkspaceTeam({ rpc() {} }, "wrong"),
    (error) => error instanceof BrandTeamError && error.code === "invalid_request");
  assert.throws(() => parseBrandWorkspaceTeamRows([memberRow({ version: Number.MAX_SAFE_INTEGER + 1 })]),
    (error) => error instanceof BrandTeamError && error.code === "unavailable");
  assert.throws(() => parseBrandWorkspaceTeamRows([memberRow({ entry_type: "invitation", user_id: ownerId })]),
    (error) => error instanceof BrandTeamError && error.code === "unavailable");
});

test("send invitation normalizes the email and uses the agreed edge contract", async () => {
  let call;
  const client = {
    functions: { invoke: async (name, options) => {
      call = { name, options };
      return { data: { status: "sent", invitation_id: inviteId, expires_at: expiresAt }, error: null };
    } },
  };
  const result = await sendBrandWorkspaceInvitation(client, {
    workspaceId, email: "  Teammate@Example.com ", requestId,
  });
  assert.equal(call.name, "brand-team-invitations");
  assert.deepEqual(call.options.body, {
    action: "send", workspace_id: workspaceId,
    email: "teammate@example.com", request_id: requestId,
  });
  assert.equal(result.status, "sent");
  assert.equal(result.invitationId, inviteId);
});

test("delivery failures retain the invitation ID and show an explicit retry message", async () => {
  const client = {
    functions: { invoke: async () => ({
      data: null,
      error: { context: new Response(JSON.stringify({ error: "delivery_failed", invitation_id: inviteId }), { status: 502 }) },
    }) },
  };
  await assert.rejects(sendBrandWorkspaceInvitation(client, {
    workspaceId, email: "teammate@example.com", requestId,
  }), (error) => {
    assert.equal(error.code, "delivery_failed");
    assert.equal(error.invitationId, inviteId);
    assert.match(brandTeamErrorMessage(error), /email could not be delivered/i);
    return true;
  });
});

test("invite acceptance sends the fragment token only in the function body", async () => {
  let call;
  const client = {
    functions: { invoke: async (name, options) => {
      call = { name, options };
      return { data: { status: "accepted", invitation_id: inviteId, workspace_id: workspaceId }, error: null };
    } },
  };
  const result = await acceptBrandWorkspaceInvitation(client, token);
  assert.deepEqual(call, {
    name: "brand-team-invitations", options: { body: { action: "accept", token } },
  });
  assert.equal(result.workspaceId, workspaceId);
  await assert.rejects(acceptBrandWorkspaceInvitation(client, "short"),
    (error) => error instanceof BrandTeamError && error.code === "invalid_request");
});

test("owner mutations send versioned, idempotent RPC arguments", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    if (name === "cancel_brand_workspace_invitation_web") {
      return { data: [{ invitation_id: inviteId, status: "cancelled", version: 2 }], error: null };
    }
    if (name === "set_brand_workspace_member_role_web") {
      return { data: [{ member_user_id: memberId, role: "owner", version: 4 }], error: null };
    }
    return { data: [{ member_user_id: memberId, role: "member", status: "revoked", version: 5 }], error: null };
  } };

  await cancelBrandWorkspaceInvitation(client, {
    workspaceId, invitationId: inviteId, expectedVersion: 1, requestId,
  });
  await changeBrandWorkspaceMemberRole(client, {
    workspaceId, memberUserId: memberId, role: "owner", expectedVersion: 3, requestId,
  });
  await removeBrandWorkspaceMember(client, {
    workspaceId, memberUserId: memberId, expectedVersion: 4, requestId,
  });
  assert.deepEqual(calls, [
    { name: "cancel_brand_workspace_invitation_web", args: {
      p_workspace_id: workspaceId, p_invitation_id: inviteId,
      p_expected_version: 1, p_request_id: requestId,
    } },
    { name: "set_brand_workspace_member_role_web", args: {
      p_workspace_id: workspaceId, p_member_user_id: memberId,
      p_role: "owner", p_expected_version: 3, p_request_id: requestId,
    } },
    { name: "remove_brand_workspace_member_web", args: {
      p_workspace_id: workspaceId, p_member_user_id: memberId,
      p_expected_version: 4, p_request_id: requestId,
    } },
  ]);
});

test("last-owner protection and Creator role conflict are clearly explained", () => {
  assert.match(brandTeamErrorMessage(new BrandTeamError("last_owner")), /at least one active owner/);
  assert.match(brandTeamErrorMessage(new BrandTeamError("account_role_conflict")), /Creator or staff account/);
});

test("stale owner actions stop on the conflict-safe endpoint", async () => {
  const cases = [
    ["cancel_brand_workspace_invitation_web", (client) => cancelBrandWorkspaceInvitation(client, {
      workspaceId, invitationId: inviteId, expectedVersion: 1, requestId,
    })],
    ["set_brand_workspace_member_role_web", (client) => changeBrandWorkspaceMemberRole(client, {
      workspaceId, memberUserId: memberId, role: "owner", expectedVersion: 3, requestId,
    })],
    ["remove_brand_workspace_member_web", (client) => removeBrandWorkspaceMember(client, {
      workspaceId, memberUserId: memberId, expectedVersion: 4, requestId,
    })],
  ];
  for (const [expected, action] of cases) {
    const calls = [];
    const client = { rpc: async (name) => {
      calls.push(name);
      return { data: null, error: { code: "P0001", message: "brand_workspace_team_version_changed" } };
    } };
    await assert.rejects(action(client), (error) => error instanceof BrandTeamError && error.code === "version_changed");
    assert.deepEqual(calls, [expected]);
  }
});

test("only a workspace-scoped Brand team path is accepted as signup confirmation return", async () => {
  const teamReturn = `/app/brand/team?workspace=${workspaceId}`;
  assert.equal(isBrandTeamInvitationReturnPath(teamReturn), true);
  assert.equal(isBrandTeamInvitationReturnPath(`${teamReturn}&next=/app`), false);
  assert.equal(isBrandTeamInvitationReturnPath(`${teamReturn}#token=${token}`), false);

  let request;
  const client = { auth: { signUp: async (options) => {
    request = options;
    return { data: { session: null }, error: null };
  } } };
  const callback = `https://cosign.test/auth/callback?next=${encodeURIComponent(teamReturn)}`;
  const outcome = await signUpWithEmail(client, "invitee@example.com", "long-password", callback, "https://cosign.test");
  assert.deepEqual(outcome, { kind: "confirmation_required" });
  assert.equal(request.options.emailRedirectTo, callback);
  await assert.rejects(signUpWithEmail(client, "invitee@example.com", "long-password",
    `https://cosign.test/auth/callback?next=${encodeURIComponent(`${teamReturn}&next=/app`)}`,
    "https://cosign.test"));
});
