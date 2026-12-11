const fallbackRefreshIntervalMs = 15_000;

/** Keep a low-frequency fallback only while the page can show fresh data. */
export function startVisibleOnlineRefreshPoll(refresh: () => void): () => void {
  let active = true;
  let interval: number | null = null;

  const pageCanRefresh = () =>
    document.visibilityState === "visible" && navigator.onLine !== false;
  const stop = () => {
    if (interval !== null) window.clearInterval(interval);
    interval = null;
  };
  const sync = () => {
    if (!active || !pageCanRefresh()) {
      stop();
      return;
    }
    if (interval !== null) return;
    interval = window.setInterval(() => {
      if (!active || !pageCanRefresh()) {
        stop();
        return;
      }
      refresh();
    }, fallbackRefreshIntervalMs);
  };

  document.addEventListener("visibilitychange", sync);
  window.addEventListener("online", sync);
  window.addEventListener("offline", sync);
  sync();

  return () => {
    active = false;
    stop();
    document.removeEventListener("visibilitychange", sync);
    window.removeEventListener("online", sync);
    window.removeEventListener("offline", sync);
  };
}
