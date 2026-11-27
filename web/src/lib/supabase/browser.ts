import type { Database } from "./database.types";
import { createBrowserClient } from "@supabase/ssr";
import { getSupabaseConfig } from "./config";

type BrowserSupabaseClient = ReturnType<typeof createBrowserClient<Database>>;
type BrowserSupabaseCache = {
  configKey: string;
  client: BrowserSupabaseClient;
};

declare global {
  interface Window {
    __cosignSupabaseBrowserClient?: BrowserSupabaseCache;
  }
}

export function createBrowserSupabaseClient() {
  const { url, publishableKey } = getSupabaseConfig();
  if (typeof window === "undefined") {
    return createBrowserClient<Database>(url, publishableKey);
  }

  // Next can load this helper through more than one client chunk. Keep one
  // auth/realtime owner on the Window so those chunks share the same session
  // and event subscriptions instead of creating competing GoTrue clients.
  const configKey = `${url}\n${publishableKey}`;
  const cached = window.__cosignSupabaseBrowserClient;
  if (cached?.configKey === configKey) return cached.client;

  const client = createBrowserClient<Database>(url, publishableKey);
  Object.defineProperty(window, "__cosignSupabaseBrowserClient", {
    value: { configKey, client },
    configurable: true,
    writable: true,
  });
  return client;
}
