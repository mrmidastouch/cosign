import {
  configuredServiceKey, envValue, isWebhookSecret, readBoundedPayload, serviceHeaders,
} from "./stripe-webhook-transport.mjs";

const productionHost = "hecmarjdbxnconcipnxp.supabase.co";
export const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
export const accountPattern = /^acct_[A-Za-z0-9]+$/;
export const payoutPattern = /^po_[A-Za-z0-9]+$/;

export function matches(value, pattern) {
  return typeof value === "string" && pattern.test(value);
}

export function payoutWebhookConfig(env) {
  if (envValue(env, "COSIGN_BACKEND_ENV") !== "production"
      || envValue(env, "COSIGN_STRIPE_LIVE_PAYOUT_MODE") !== "live"
      || envValue(env, "COSIGN_STRIPE_LIVE_PAYOUT_WEBHOOK_ENABLED") !== "true") return null;
  const serviceKey = configuredServiceKey(env);
  const webhookSecret = envValue(env, "STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET");
  if (!serviceKey || !isWebhookSecret(webhookSecret)
      || webhookSecret === envValue(env, "STRIPE_LIVE_WEBHOOK_SECRET")) return null;

  try {
    const url = new URL(envValue(env, "SUPABASE_URL"));
    if (url.protocol !== "https:" || url.hostname !== productionHost || url.username
        || url.password || url.port || url.pathname !== "/" || url.search || url.hash) return null;
    return { supabaseURL: url.origin, serviceKey, webhookSecret };
  } catch {
    return null;
  }
}

export async function callPayoutRPC(ctx, name, body) {
  const response = await ctx.fetcher(`${ctx.config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: serviceHeaders(ctx.config),
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error("Live payout RPC failed");
  const { payload } = await readBoundedPayload(response);
  if (typeof payload !== "string") throw new Error("Invalid Live payout RPC response");
  return JSON.parse(payload);
}
