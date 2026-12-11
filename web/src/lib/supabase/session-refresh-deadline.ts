/** Missing or rejected credentials can continue to the normal sign-in flow. */
export function sessionRefreshUnavailable(error: { name?: string; status?: number } | null): boolean {
  if (!error || error.name === "AuthSessionMissingError") return false;
  if (error.name === "AuthRetryableFetchError") return true;
  return error.status === undefined || error.status < 400 || error.status === 429 || error.status >= 500;
}

/** Stop accepting cookie writes when a session refresh can no longer affect this response. */
export async function runSessionRefresh(
  refresh: (isCurrent: () => boolean) => Promise<unknown>,
  timeoutMs = 15000,
): Promise<boolean> {
  let current = true;
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    await Promise.race([
      Promise.resolve().then(() => refresh(() => current)),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new Error("session_refresh_timeout")), timeoutMs);
      }),
    ]);
    return true;
  } catch {
    return false;
  } finally {
    current = false;
    if (timer !== undefined) clearTimeout(timer);
  }
}
