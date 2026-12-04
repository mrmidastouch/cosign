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
