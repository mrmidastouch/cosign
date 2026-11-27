import { OwnerSessionMismatchError } from "./owner-access.ts";

/** A denied read invalidates cached details. Transport failures leave them usable. */
export function isDealReadAccessDenied(cause: unknown): boolean {
  if (cause instanceof OwnerSessionMismatchError) return true;
  return typeof cause === "object" && cause !== null && "code" in cause &&
    ["42501", "28000", "PGRST116"].includes(String(cause.code));
}
