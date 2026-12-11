import { handleProductAnalyticsRetentionRequest } from "../_shared/product-analytics-retention.mjs";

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

Deno.serve(async (request: Request): Promise<Response> => {
  return await handleProductAnalyticsRetentionRequest(request, {
    enabled: Deno.env.get("COSIGN_PRODUCT_ANALYTICS_RETENTION_ENABLED")
      ?.trim().toLowerCase() === "true",
    backendEnvironment: Deno.env.get("COSIGN_BACKEND_ENV"),
    supabaseURL: Deno.env.get("SUPABASE_URL"),
    serviceKey: configuredServiceKey(),
    workerSecret: Deno.env.get("COSIGN_ANALYTICS_RETENTION_WORKER_SECRET"),
  });
});
