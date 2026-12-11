import { matchesWorkerSecret } from "../_shared/notification-delivery.mjs";
import { appleRevocationConfiguration, revokeAppleSignInCredential } from "../_shared/apple-sign-in-revocation.mjs";
import {
  accountDeletionStorageObjectURL,
  isPinnedStagingTarget,
  readBoundedRequestBody,
} from "../_shared/account-deletion-worker.mjs";

const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const maxObjectsPerInvocation = 25;
const pageSize = 10;
const storageConcurrency = 5;
const requestTimeoutMs = 8_000;
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

type Claim = {
  request_id: string;
  owner_user_id: string;
  lease_token: string;
  phase: "storage" | "relational" | "auth";
};

type StorageObject = { bucket_id: string; object_name: string };
type AppleRevocationCredential = {
  credential_id: string;
  apple_subject: string;
  encrypted_refresh_token: string;
};

function isUUID(value: unknown): value is string {
  return typeof value === "string" && uuidPattern.test(value);
}

function jsonResponse(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "application/json; charset=utf-8",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

function configuredServiceKey(): string | null {
  const value = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (value) {
    try {
      const keys = JSON.parse(value) as Record<string, unknown>;
      const defaultKey = keys.default;
      if (typeof defaultKey === "string" && defaultKey.length > 0) return defaultKey;
    } catch {
      if (value.startsWith("sb_secret_")) return value;
    }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? null;
}

function postgrestHeaders(serviceKey: string): HeadersInit {
  const headers: Record<string, string> = {
    apikey: serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
  return headers;
}

async function rpc<T>(
  name: string,
  args: Record<string, unknown>,
  headers: HeadersInit,
): Promise<T> {
  const response = await fetch(`${stagingURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers,
    body: JSON.stringify(args),
    signal: AbortSignal.timeout(requestTimeoutMs),
  });
  if (!response.ok) throw new Error("rpc_unavailable");
  return await response.json() as T;
}

async function removeStorageObject(
  object: StorageObject,
  serviceKey: string,
): Promise<void> {
  const headers: Record<string, string> = {
    apikey: serviceKey,
    "Cache-Control": "no-store",
  };
  if (!serviceKey.startsWith("sb_secret_")) headers.Authorization = `Bearer ${serviceKey}`;
  const response = await fetch(accountDeletionStorageObjectURL(object.bucket_id, object.object_name), {
    method: "DELETE",
    headers,
    signal: AbortSignal.timeout(requestTimeoutMs),
  });
  // Missing objects are already in the desired state, so retries can safely
  // continue after a timeout that happened after Storage committed the delete.
  if (!response.ok && response.status !== 404) throw new Error("storage_request_failed");
}

async function releaseLease(
  claim: Claim,
  headers: HeadersInit,
  errorCode: string | null,
): Promise<void> {
  await rpc<boolean>("release_account_deletion_storage_lease", {
    p_request_id: claim.request_id,
    p_lease_token: claim.lease_token,
    p_error_code: errorCode,
  }, headers);
}

async function deleteAuthUser(userId: string, serviceKey: string): Promise<void> {
  const headers: Record<string, string> = {
    apikey: serviceKey,
    "Cache-Control": "no-store",
  };
  if (!serviceKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${serviceKey}`;
  }
  const response = await fetch(
    `${stagingURL}/auth/v1/admin/users/${encodeURIComponent(userId)}`,
    { method: "DELETE", headers, signal: AbortSignal.timeout(requestTimeoutMs) },
  );
  // An absent user means a prior retry reached Auth but not the final DB RPC.
  if (!response.ok && response.status !== 404) throw new Error("auth_delete_unavailable");
}

async function revokeClaimedAppleCredential(claim: Claim, headers: HeadersInit): Promise<void> {
  const scope = {
    p_request_id: claim.request_id,
    p_lease_token: claim.lease_token,
    p_owner_user_id: claim.owner_user_id,
  };
  const credential = await rpc<AppleRevocationCredential | null>(
    "get_claimed_account_deletion_apple_revocation", scope, headers,
  );
  if (credential === null) return;

  const env = (name: string) => Deno.env.get(name);
  if (env("COSIGN_APPLE_SIGN_IN_REVOCATION_ENABLED") !== "true") throw new Error("apple_revocation_unavailable");
  try {
    await revokeAppleSignInCredential({
      config: await appleRevocationConfiguration(env), ownerID: claim.owner_user_id, credential,
    });
  } catch {
    throw new Error("apple_revocation_unavailable");
  }
  const completed = await rpc<boolean>("complete_claimed_account_deletion_apple_revocation", {
    ...scope, p_credential_id: credential.credential_id,
  }, headers);
  if (completed !== true) throw new Error("apple_revocation_unavailable");
}

async function cleanStorage(claim: Claim, headers: HeadersInit, serviceKey: string): Promise<number> {
  let removedCount = 0;
  while (removedCount < maxObjectsPerInvocation) {
    const limit = Math.min(pageSize, maxObjectsPerInvocation - removedCount);
    const objects = await rpc<StorageObject[]>("list_account_deletion_storage_work", {
      p_request_id: claim.request_id,
      p_lease_token: claim.lease_token,
      p_limit: limit,
    }, headers);
    if (!Array.isArray(objects) || objects.length > limit) throw new Error("storage_response_invalid");
    if (objects.length === 0) {
      const finished = await rpc<boolean>("finish_account_deletion_storage_phase", {
        p_request_id: claim.request_id,
        p_lease_token: claim.lease_token,
      }, headers);
      if (finished !== true) throw new Error("storage_response_invalid");
      return removedCount;
    }

    for (let offset = 0; offset < objects.length; offset += storageConcurrency) {
      const batch = objects.slice(offset, offset + storageConcurrency);
      const results = await Promise.allSettled(batch.map(async (object) => {
        await removeStorageObject(object, serviceKey);
        const marked = await rpc<boolean>("mark_account_deletion_storage_object_removed", {
          p_request_id: claim.request_id,
          p_lease_token: claim.lease_token,
          p_bucket_id: object.bucket_id,
          p_object_name: object.object_name,
        }, headers);
        if (marked !== true) throw new Error("storage_response_invalid");
        removedCount += 1;
      }));
      // Keep the lease until in-flight deletes and their receipts have settled.
      const failure = results.find((result) => result.status === "rejected");
      if (failure?.status === "rejected") throw failure.reason;
    }
  }
  await releaseLease(claim, headers, null);
  return -removedCount;
}

Deno.serve(async (request: Request): Promise<Response> => {
  if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
  if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });

  const suppliedSecret = /^Bearer\s+(.+)$/i.exec(
    request.headers.get("authorization") ?? "",
  )?.[1] ?? "";
  const workerSecret = Deno.env.get("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_SECRET") ?? "";
  if (!await matchesWorkerSecret(suppliedSecret, workerSecret)) {
    return jsonResponse(401, { error: "unauthorized" });
  }

  const supabaseURL = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = configuredServiceKey();
  if (Deno.env.get("COSIGN_ACCOUNT_DELETION_ERASURE_WORKER_ENABLED")?.trim().toLowerCase() !== "true"
      || !serviceKey
      || !isPinnedStagingTarget(Deno.env.get("COSIGN_BACKEND_ENV"), supabaseURL)) {
    return jsonResponse(503, { error: "erasure_worker_not_configured" });
  }

  let body: string;
  try {
    body = await readBoundedRequestBody(request, 16);
  } catch {
    return jsonResponse(400, { error: "invalid_request" });
  }
  if (body.trim() && body.trim() !== "{}") {
    return jsonResponse(400, { error: "invalid_request" });
  }

  const headers = postgrestHeaders(serviceKey);
  let claim: Claim | null;
  try {
    claim = await rpc<Claim | null>("claim_account_deletion_erasure_work", {}, headers);
  } catch {
    return jsonResponse(503, { error: "erasure_worker_unavailable" });
  }
  if (claim === null) return jsonResponse(200, { ok: true, claimed: false });
  if (!(["storage", "relational", "auth"] as const).includes(claim.phase)
      || !isUUID(claim.request_id) || !isUUID(claim.owner_user_id) || !isUUID(claim.lease_token)) {
    if (isUUID(claim.request_id) && isUUID(claim.lease_token)) {
      try {
        await releaseLease(claim, headers, "worker_response_invalid");
      } catch {
        // The lease will expire and a retry can reclaim the request.
      }
    }
    return jsonResponse(503, { error: "erasure_worker_unavailable" });
  }

  let removedCount = 0;
  let activePhase = claim.phase;
  try {
    await revokeClaimedAppleCredential(claim, headers);
    if (claim.phase === "storage") {
      removedCount = await cleanStorage(claim, headers, serviceKey);
      // Negative means the storage queue exceeded this invocation's safe
      // time budget; the lease was released and the next invocation resumes.
      if (removedCount < 0) {
        return jsonResponse(200, {
          ok: true,
          claimed: true,
          phase: "storage_in_progress",
          removed_count: -removedCount,
        });
      }
      activePhase = "relational";
    }

    const preparedUserId = await rpc<string>("prepare_account_deletion_relational_erasure", {
      p_request_id: claim.request_id,
      p_lease_token: claim.lease_token,
      p_owner_user_id: claim.owner_user_id,
    }, headers);
    if (preparedUserId !== claim.owner_user_id) throw new Error("worker_response_invalid");

    activePhase = "auth";
    await deleteAuthUser(claim.owner_user_id, serviceKey);
    const completed = await rpc<boolean>("complete_account_deletion_erasure", {
      p_request_id: claim.request_id,
      p_lease_token: claim.lease_token,
    }, headers);
    if (completed === false) throw new Error("auth_delete_unavailable");
    if (completed !== true) throw new Error("worker_response_invalid");
    return jsonResponse(200, {
      ok: true,
      claimed: true,
      phase: "complete",
      removed_count: removedCount,
    });
  } catch (error) {
    const errorCode = error instanceof Error && error.message === "storage_response_invalid"
      ? "storage_response_invalid"
      : error instanceof Error && error.message === "storage_request_failed"
      ? "storage_request_failed"
      : error instanceof Error && error.message === "auth_delete_unavailable"
      ? "auth_delete_unavailable"
      : error instanceof Error && error.message === "apple_revocation_unavailable"
      ? "auth_delete_unavailable"
      : error instanceof Error && error.message === "worker_response_invalid"
      ? "worker_response_invalid"
      : activePhase === "storage"
      ? "storage_unavailable"
      : activePhase === "auth"
      ? "auth_delete_unavailable"
      : "relational_unavailable";
    try {
      await releaseLease(claim, headers, errorCode);
    } catch {
      // The lease will expire and make the operation retryable.
    }
    return jsonResponse(503, { error: "erasure_worker_unavailable" });
  }
});
