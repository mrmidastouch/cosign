process.env.NEXT_PUBLIC_SUPABASE_URL = "http://127.0.0.1:54321";
process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_test";
process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";

export const OWNER_ID = "99999999-9999-4999-8999-999999999999";
const handlers = new Map();
let tokenNumber = 0;

globalThis.fetch = async (input, init = {}) => {
  const authorization = new Headers(init.headers).get("authorization") ?? "";
  const token = authorization.replace(/^Bearer\s+/i, "");
  const handler = handlers.get(token);
  if (!handler) {
    return new Response(JSON.stringify({ message: "Unknown test owner token." }), {
      status: 401, headers: { "Content-Type": "application/json" },
    });
  }
  const args = init.body ? JSON.parse(String(init.body)) : {};
  const name = new URL(String(input)).pathname.split("/").at(-1) ?? "";
  const response = await handler({ name, args, token });
  if (response?.error) {
    const status = response.error.status ?? (response.error.code === "42501" ? 403 : 400);
    return new Response(JSON.stringify(response.error), {
      status, headers: { "Content-Type": "application/json" },
    });
  }
  const payload = response && Object.hasOwn(response, "data") ? response.data : response;
  return new Response(JSON.stringify(payload), {
    status: 200, headers: { "Content-Type": "application/json" },
  });
};

export function createOwnerRpcClient(handler, userId = OWNER_ID) {
  const token = `owner-test-token-${++tokenNumber}`;
  const calls = [];
  let currentUserId = userId;
  handlers.set(token, async (request) => {
    calls.push(request);
    return handler(request);
  });
  return {
    calls,
    client: {
      auth: {
        getUser: async () => ({
          data: { user: currentUserId ? { id: currentUserId } : null },
          error: null,
        }),
        getSession: async () => ({
          data: { session: currentUserId
            ? { user: { id: currentUserId }, access_token: token }
            : null },
          error: null,
        }),
      },
    },
    setUserId(nextUserId) { currentUserId = nextUserId; },
    token,
  };
}
