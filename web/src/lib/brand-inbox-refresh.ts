export function isBrandInboxAccessError(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error
    && typeof error.code === "string"
    && ["42501", "28000", "PGRST301", "PGRST302", "PGRST303", "session_not_found", "refresh_token_not_found", "refresh_token_already_used"].includes(error.code);
}
