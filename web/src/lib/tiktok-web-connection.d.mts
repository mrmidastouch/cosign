export type TikTokConnectionCompletion = "connected" | "cancelled" | "failed";

export function tiktokConnectionPreviewAllowed(input: {
  enabled: string | undefined;
  backendEnvironment: string | undefined;
  siteOrigin: string;
  supabaseURL: string;
}): boolean;

export function parseTikTokWebAuthorizationURL(
  value: unknown,
  supabaseURL: string,
  now?: number,
  requiredScopes?: string[],
): {
  authorizationURL: string;
  state: string;
  expiresAt: number;
} | null;

export function parseTikTokConnectionCompletion(
  provider: string | null | undefined,
  result: string | null | undefined,
): TikTokConnectionCompletion | null;

export function parseTikTokDisconnectResponse(value: unknown, connectionID: string): {
  state: "disconnected" | "revoked";
  providerRevocation: "complete" | "pending" | "not_required";
} | null;

export function tiktokConnectionErrorMessage(code: string): string;
