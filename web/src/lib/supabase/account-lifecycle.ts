import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "./database.types";
import { createOwnerAccessClient, OwnerSessionMismatchError } from "./owner-access.ts";

export type AccountLifecycleAction =
  | "export" | "deletion-status" | "request-deletion"
  | "confirm-deletion" | "cancel-deletion";

type AccountLifecycleDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      | "get_my_account_deletion_status"
      | "request_my_account_deletion"
      | "confirm_my_account_deletion"
      | "cancel_my_account_deletion"
      | "export_my_account_data"> & {
      get_my_account_deletion_status: { Args: never; Returns: Json };
      request_my_account_deletion: { Args: { p_request_id: string }; Returns: Json };
      confirm_my_account_deletion: {
        Args: { p_request_id: string; p_confirmation: string };
        Returns: Json;
      };
      cancel_my_account_deletion: { Args: { p_request_id: string }; Returns: Json };
      export_my_account_data: { Args: { p_request_id: string }; Returns: Json };
    };
  };
};

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const confirmationPhrase = "DELETE MY COSIGN ACCOUNT";

function checkAuthError(error: { status?: number; code?: string; name?: string } | null) {
  if (!error) return;
  if (error.status === 401 || error.status === 403 || error.name === "AuthSessionMissingError"
      || ["session_not_found", "refresh_token_not_found", "refresh_token_already_used",
        "user_not_found", "bad_jwt"].includes(error.code ?? "")) {
    throw new OwnerSessionMismatchError();
  }
  throw new Error("Cosign couldn’t verify your sign-in. Try again.");
}

export async function verifyAccountLifecycleOwner(
  client: SupabaseClient<Database>, expectedUserId: string,
): Promise<string> {
  const verified = await client.auth.getUser();
  checkAuthError(verified.error);
  const expected = expectedUserId.toLowerCase();
  if (verified.data.user?.id.toLowerCase() !== expected) throw new OwnerSessionMismatchError();
  // A cookie can be replaced while the earlier Auth response is in flight.
  const { data: { session }, error } = await client.auth.getSession();
  checkAuthError(error);
  if (session?.user.id.toLowerCase() !== expected || !session.access_token) {
    throw new OwnerSessionMismatchError();
  }
  return session.access_token;
}

function userFacingError(action: AccountLifecycleAction, error: {
  code?: string; message?: string;
}): Error {
  const message = error.message ?? "";
  if (message.includes("account_deletion_reauthentication_required")) {
    return new Error("Sign in again to confirm this request, then return here. Recent authentication is required.");
  }
  if (message === "account_deletion_preflight_blocked") {
    return new Error("Resolve the deletion checks before confirming this request.");
  }
  if (message.includes("authentication_required") || message.includes("auth_invalid")
      || error.code === "28000") {
    return new Error("Your sign-in has expired. Sign in again to continue.");
  }
  if (message.includes("active_deletion_request_exists")) {
    return new Error("There is already an open deletion request for this account. Reload its status to continue.");
  }
  if (message.includes("deletion_request_cancelled")) {
    return new Error("This deletion request was already cancelled. Reload its status to continue.");
  }
  if (message.includes("account_deletion_cancellation_window_closed")) {
    return new Error("This request can no longer be cancelled because deletion has been scheduled or started. Reload the request status for the latest update.");
  }
  if (message.includes("deletion_request_unavailable")
      || message.includes("export_request_unavailable")) {
    return new Error(action === "deletion-status"
      ? "Account request status is unavailable right now. Try reloading in a moment."
      : "This deletion request is no longer available. Reload its status to continue.");
  }
  if (message.startsWith("invalid_")) {
    return new Error("The account request could not be confirmed. Check the details and try again.");
  }
  if (action === "deletion-status") {
    return new Error("Account request status is unavailable right now. Try reloading in a moment.");
  }
  if (action === "export") {
    return new Error("Cosign couldn’t confirm your data export. Try again shortly.");
  }
  return new Error("Cosign couldn’t confirm the result. Reload request status before trying again.");
}

/**
 * Call the migration's owner-authorized RPCs with a token captured for the route owner.
 * These operations do not need an Edge Function or service-role credential.
 * The page's server-side gate keeps the controls available only on an explicitly
 * enabled local or Staging build; Production is rejected by that gate.
 */
export async function runAccountLifecycleRequest(
  client: SupabaseClient<Database>,
  expectedUserId: string,
  action: AccountLifecycleAction,
  requestId?: string,
  confirmation?: string,
): Promise<unknown> {
  if (!uuidPattern.test(expectedUserId)
      || (action !== "deletion-status" && !uuidPattern.test(requestId ?? ""))
      || (action === "confirm-deletion" && confirmation !== confirmationPhrase)) {
    throw new Error("Invalid account lifecycle request.");
  }

  const accessToken = await verifyAccountLifecycleOwner(client, expectedUserId);
  const ownerClient = createOwnerAccessClient(accessToken);
  const pendingClient = ownerClient as unknown as SupabaseClient<AccountLifecycleDatabase>;
  const rpc = (() => {
    switch (action) {
      case "deletion-status":
        return pendingClient.rpc("get_my_account_deletion_status");
      case "export":
        return pendingClient.rpc("export_my_account_data", { p_request_id: requestId! });
      case "request-deletion":
        return pendingClient.rpc("request_my_account_deletion", { p_request_id: requestId! });
      case "confirm-deletion":
        return pendingClient.rpc("confirm_my_account_deletion", {
          p_request_id: requestId!, p_confirmation: confirmationPhrase,
        });
      case "cancel-deletion":
        return pendingClient.rpc("cancel_my_account_deletion", { p_request_id: requestId! });
    }
  })();
  const result = await rpc;
  await verifyAccountLifecycleOwner(client, expectedUserId);
  if (result.error) throw userFacingError(action, result.error);
  return result.data;
}
