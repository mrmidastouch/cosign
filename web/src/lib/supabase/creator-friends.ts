import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type CreatorFriendBucket = "all" | "incoming" | "sent" | "friends";
export type CreatorFriendState = "pending" | "accepted";
export type CreatorFriendshipState =
  | "none" | "friends" | "incoming_pending" | "outgoing_pending";
export type CreatorFriendConnection = {
  connection_id: string;
  state: CreatorFriendState;
  direction: "incoming" | "sent" | "friends";
  version: number;
  profile_id: string;
  handle: string;
  display_name: string;
  avatar_path: string | null;
  updated_at: string;
};
export type CreatorFriendProfile = {
  profile_id: string;
  handle: string;
  display_name: string;
  avatar_path: string | null;
  bio: string | null;
  friendship_state: CreatorFriendshipState;
};
export type CreatorFriendProfileDetail = CreatorFriendProfile & {
  connection_id: string | null;
  connection_version: number | null;
  connection_direction: "incoming" | "sent" | "friends" | null;
};
export type CreatorFriendAnalyticsSharing = {
  shared_by_me: boolean;
  shared_with_me: boolean;
  my_version: number;
  their_version: number;
};
export type CreatorFriendCursor = { updatedAt: string; connectionId: string };
export type CreatorFriendPage = {
  connections: CreatorFriendConnection[];
  nextCursor: CreatorFriendCursor | null;
};
export type CreatorFriendSearchResult = Pick<CreatorFriendProfile,
  "profile_id" | "handle" | "display_name" | "avatar_path" | "friendship_state"
> & { connection_id: string | null };
export type BlockedCreator = {
  profile_id: string; handle: string; display_name: string; created_at: string;
};

type FriendsDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "search_creators_for_friends" | "get_creator_friend_profile"
      | "get_creator_friend_analytics_sharing" | "set_creator_friend_analytics_sharing"
      | "list_my_creator_friend_connections" | "list_my_blocked_creators"
      | "send_creator_friend_request" | "transition_creator_friend_connection"
      | "block_creator" | "unblock_creator" | "report_creator"> & {
      search_creators_for_friends: {
        Args: { p_handle: string };
        Returns: Array<{
          profile_id: string; handle: string; display_name: string;
          avatar_path: string | null; friendship_state: CreatorFriendshipState;
          connection_id: string | null;
        }>;
      };
      get_creator_friend_profile: {
        Args: { p_profile_id: string };
        Returns: Array<CreatorFriendProfileDetail>;
      };
      get_creator_friend_analytics_sharing: {
        Args: { p_profile_id: string };
        Returns: Array<CreatorFriendAnalyticsSharing>;
      };
      set_creator_friend_analytics_sharing: {
        Args: {
          p_profile_id: string; p_shared: boolean;
          p_expected_version: number; p_request_id: string;
        };
        Returns: Array<{ shared: boolean; version: number }>;
      };
      list_my_creator_friend_connections: {
        Args: {
          p_bucket?: string; p_before_at?: string | null;
          p_before_id?: string | null; p_limit?: number;
        };
        Returns: Array<CreatorFriendConnection>;
      };
      get_my_creator_friend_notice_connection: {
        Args: { p_event_id: string; p_connection_id: string };
        Returns: CreatorFriendConnection[];
      };
      list_my_blocked_creators: {
        Args: { p_limit?: number };
        Returns: Array<{ profile_id: string; handle: string; display_name: string; created_at: string }>;
      };
      send_creator_friend_request: {
        Args: { p_target_profile_id: string; p_request_id: string };
        Returns: Array<{ connection_id: string; state: CreatorFriendState; version: number }>;
      };
      transition_creator_friend_connection: {
        Args: {
          p_connection_id: string; p_action: string;
          p_expected_version: number; p_request_id: string;
        };
        Returns: Array<{ connection_id: string; state: string; version: number }>;
      };
      block_creator: {
        Args: { p_target_profile_id: string; p_request_id: string };
        Returns: boolean;
      };
      unblock_creator: {
        Args: { p_target_profile_id: string; p_request_id: string };
        Returns: boolean;
      };
      report_creator: {
        Args: {
          p_target_profile_id: string; p_category: string;
          p_details: string; p_request_id: string;
        };
        Returns: string;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const friendshipStates = new Set<CreatorFriendshipState>([
  "none", "friends", "incoming_pending", "outgoing_pending",
]);
const friendStates = new Set<CreatorFriendState>(["pending", "accepted"]);
const buckets = new Set<CreatorFriendBucket>(["all", "incoming", "sent", "friends"]);
const reportCategories = new Set([
  "harassment", "spam", "impersonation", "unsafe_content", "other",
]);

function pendingClient(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<FriendsDatabase>;
}

function validProfile(row: CreatorFriendProfile): boolean {
  return uuid.test(row.profile_id) && typeof row.handle === "string"
    && typeof row.display_name === "string"
    && (row.avatar_path === null || typeof row.avatar_path === "string")
    && (row.bio === null || typeof row.bio === "string")
    && friendshipStates.has(row.friendship_state);
}

function validProfileDetail(row: CreatorFriendProfileDetail): boolean {
  const connection = row.connection_id !== null && uuid.test(row.connection_id)
    && Number.isInteger(row.connection_version) && (row.connection_version ?? 0) > 0
    && ["incoming", "sent", "friends"].includes(row.connection_direction ?? "");
  const empty = row.connection_id === null && row.connection_version === null
    && row.connection_direction === null;
  const consistent = empty
    ? row.friendship_state === "none"
    : row.friendship_state === "incoming_pending" && row.connection_direction === "incoming"
      || row.friendship_state === "outgoing_pending" && row.connection_direction === "sent"
      || row.friendship_state === "friends" && row.connection_direction === "friends";
  return validProfile(row) && (connection || empty) && consistent;
}

export async function searchCreatorsForFriends(
  client: SupabaseClient<Database>, value: string,
): Promise<CreatorFriendSearchResult[]> {
  const handle = value.trim().replace(/^@/, "");
  if (!handle || handle.length > 80 || /[\x00-\x1f\x7f]/.test(handle)) {
    throw new Error("Enter one complete Cosign username.");
  }
  const { data, error } = await pendingClient(client)
    .rpc("search_creators_for_friends", { p_handle: handle });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1 || data.some((row) =>
    !uuid.test(row.profile_id) || typeof row.handle !== "string"
    || typeof row.display_name !== "string"
    || (row.avatar_path !== null && typeof row.avatar_path !== "string")
    || !friendshipStates.has(row.friendship_state)
    || (row.connection_id !== null && !uuid.test(row.connection_id)))) {
    throw new Error("Creator search was not confirmed by the server.");
  }
  return data;
}

export async function getCreatorFriendProfile(
  client: SupabaseClient<Database>, profileId: string,
): Promise<CreatorFriendProfileDetail | null> {
  if (!uuid.test(profileId)) throw new Error("Invalid Creator profile.");
  const { data, error } = await pendingClient(client)
    .rpc("get_creator_friend_profile", { p_profile_id: profileId.toLowerCase() });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1 || data.some((row) => !validProfileDetail(row))) {
    throw new Error("Creator profile was not confirmed by the server.");
  }
  return data[0] ?? null;
}

export async function getCreatorFriendAnalyticsSharing(
  client: SupabaseClient<Database>, profileId: string,
): Promise<CreatorFriendAnalyticsSharing | null> {
  if (!uuid.test(profileId)) throw new Error("Invalid Creator profile.");
  const { data, error } = await pendingClient(client)
    .rpc("get_creator_friend_analytics_sharing", { p_profile_id: profileId.toLowerCase() });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 1 || data.some((row) =>
    typeof row.shared_by_me !== "boolean" || typeof row.shared_with_me !== "boolean"
    || !Number.isInteger(row.my_version) || row.my_version < 0
    || !Number.isInteger(row.their_version) || row.their_version < 0
    || (row.my_version === 0 && row.shared_by_me)
    || (row.their_version === 0 && row.shared_with_me))) {
    throw new Error("Friend analytics sharing was not confirmed by the server.");
  }
  return data[0] ?? null;
}

function validConnection(row: CreatorFriendConnection): boolean {
  return uuid.test(row.connection_id) && uuid.test(row.profile_id)
    && friendStates.has(row.state) && ["incoming", "sent", "friends"].includes(row.direction)
    && Number.isInteger(row.version) && row.version >= 1
    && typeof row.handle === "string" && typeof row.display_name === "string"
    && (row.avatar_path === null || typeof row.avatar_path === "string")
    && Number.isFinite(Date.parse(row.updated_at));
}

export async function readCreatorFriendNotice(
  client: SupabaseClient<Database>, eventId: string, connectionId: string, bucket: "incoming" | "friends",
) {
  if (!uuid.test(eventId) || !uuid.test(connectionId)) throw new Error("Invalid Creator friend notice.");
  const { data, error } = await pendingClient(client).rpc("get_my_creator_friend_notice_connection", {
    p_event_id: eventId, p_connection_id: connectionId,
  });
  if (error) throw error;
  if (Array.isArray(data) && data.length === 0) return null;
  const row = Array.isArray(data) && data.length === 1 ? data[0] : null;
  if (!row || !validConnection(row) || row.connection_id !== connectionId || row.direction !== bucket) {
    throw new Error("Creator friend notice was not confirmed by the server.");
  }
  return row;
}

export async function listCreatorFriendPage(
  client: SupabaseClient<Database>, options: {
    bucket?: CreatorFriendBucket; before?: CreatorFriendCursor | null; limit?: number;
  } = {},
): Promise<CreatorFriendPage> {
  const bucket = options.bucket ?? "all";
  const before = options.before ?? null;
  const limit = options.limit ?? 20;
  if (!buckets.has(bucket) || !Number.isInteger(limit) || limit < 1 || limit > 49
      || (before !== null && (!uuid.test(before.connectionId)
        || !Number.isFinite(Date.parse(before.updatedAt))))) {
    throw new Error("Invalid Creator friends page request.");
  }
  const { data, error } = await pendingClient(client).rpc("list_my_creator_friend_connections", {
    p_bucket: bucket,
    p_before_at: before?.updatedAt ?? null,
    p_before_id: before?.connectionId.toLowerCase() ?? null,
    p_limit: limit + 1,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > limit + 1 || data.some((row) => !validConnection(row))) {
    throw new Error("Creator friend connections were not confirmed by the server.");
  }
  const connections = data.slice(0, limit);
  const last = connections.at(-1);
  return {
    connections,
    nextCursor: data.length > limit && last
      ? { updatedAt: last.updated_at, connectionId: last.connection_id }
      : null,
  };
}

export async function listBlockedCreators(client: SupabaseClient<Database>): Promise<BlockedCreator[]> {
  const { data, error } = await pendingClient(client).rpc("list_my_blocked_creators", {
    p_limit: 500,
  });
  if (error) throw error;
  if (!Array.isArray(data) || data.length > 500 || data.some((row) =>
    !uuid.test(row.profile_id) || typeof row.handle !== "string"
    || typeof row.display_name !== "string" || !Number.isFinite(Date.parse(row.created_at)))) {
    throw new Error("Your blocked Creator list was not confirmed by the server.");
  }
  return data;
}

export async function signedCreatorFriendPortraitUrl(
  client: SupabaseClient<Database>, profile: Pick<CreatorFriendProfile, "profile_id" | "avatar_path">,
): Promise<string | null> {
  const path = profile.avatar_path;
  if (!path || !uuid.test(profile.profile_id)) return null;
  const prefix = "public-profile-media/" + profile.profile_id + "/";
  if (!path.startsWith(prefix)) return null;
  const objectName = path.slice("public-profile-media/".length);
  if (!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.(?:jpg|jpeg|png|webp)$/i.test(objectName)) return null;
  const { data, error } = await client.storage.from("public-profile-media")
    .createSignedUrl(objectName, 300);
  return error ? null : data.signedUrl;
}

export type CreatorFriendCommand =
  | { operation: "send"; profileId: string }
  | { operation: "share_analytics"; profileId: string; shared: boolean; expectedVersion: number }
  | { operation: "transition"; connectionId: string; action: "accept" | "decline" | "cancel" | "remove"; expectedVersion: number }
  | { operation: "block" | "unblock"; profileId: string }
  | { operation: "report"; profileId: string; category: string; details: string };
export type CreatorFriendAttempt = CreatorFriendCommand & { requestId: string };
export type CreatorFriendResult = {
  connectionId?: string; state?: string; version?: number;
  blocked?: boolean; removed?: boolean; reportId?: string; shared?: boolean;
};

const definitiveCodes = new Set([
  "22023", "23505", "23514", "42501", "54000", "P0001", "28000",
]);
function definitive(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error
    && typeof error.code === "string" && definitiveCodes.has(error.code);
}

function validateCommand(command: CreatorFriendCommand): void {
  if (command.operation === "send" || command.operation === "block"
      || command.operation === "unblock") {
    if (!uuid.test(command.profileId)) throw new Error("Invalid Creator profile.");
    return;
  }
  if (command.operation === "share_analytics") {
    if (!uuid.test(command.profileId) || typeof command.shared !== "boolean"
        || !Number.isInteger(command.expectedVersion) || command.expectedVersion < 0) {
      throw new Error("Invalid friend analytics sharing state.");
    }
    return;
  }
  if (command.operation === "transition") {
    if (!uuid.test(command.connectionId) || !Number.isInteger(command.expectedVersion)
        || command.expectedVersion < 1) throw new Error("Invalid friend request state.");
    return;
  }
  if (command.operation !== "report") throw new Error("Unsupported Creator safety action.");
  if (!uuid.test(command.profileId) || !reportCategories.has(command.category)
      || command.details.length > 2000 || command.details !== command.details.trim()) {
    throw new Error("Check the report details and try again.");
  }
}

async function performFriendCommand(
  client: SupabaseClient<Database>, attempt: CreatorFriendAttempt,
): Promise<CreatorFriendResult> {
  const rpc = pendingClient(client);
  if (attempt.operation === "send") {
    if (!uuid.test(attempt.profileId)) throw new Error("Invalid Creator profile.");
    const { data, error } = await rpc.rpc("send_creator_friend_request", {
      p_target_profile_id: attempt.profileId.toLowerCase(), p_request_id: attempt.requestId,
    });
    if (error) throw error;
    const result = data?.[0];
    if (!result || !uuid.test(result.connection_id) || !friendStates.has(result.state)
        || !Number.isInteger(result.version) || result.version < 1) {
      throw new Error("Friend request was not confirmed by the server.");
    }
    return { connectionId: result.connection_id, state: result.state, version: result.version };
  }
  if (attempt.operation === "transition") {
    if (!uuid.test(attempt.connectionId) || !Number.isInteger(attempt.expectedVersion)
        || attempt.expectedVersion < 1) throw new Error("Invalid friend request state.");
    const { data, error } = await rpc.rpc("transition_creator_friend_connection", {
      p_connection_id: attempt.connectionId.toLowerCase(), p_action: attempt.action,
      p_expected_version: attempt.expectedVersion, p_request_id: attempt.requestId,
    });
    if (error) throw error;
    const result = data?.[0];
    if (!result || !uuid.test(result.connection_id) || typeof result.state !== "string"
        || !Number.isInteger(result.version) || result.version < 1) {
      throw new Error("Friend request update was not confirmed by the server.");
    }
    return { connectionId: result.connection_id, state: result.state, version: result.version };
  }
  if (attempt.operation === "share_analytics") {
    if (!uuid.test(attempt.profileId) || typeof attempt.shared !== "boolean"
        || !Number.isInteger(attempt.expectedVersion) || attempt.expectedVersion < 0) {
      throw new Error("Invalid friend analytics sharing state.");
    }
    const { data, error } = await rpc.rpc("set_creator_friend_analytics_sharing", {
      p_profile_id: attempt.profileId.toLowerCase(), p_shared: attempt.shared,
      p_expected_version: attempt.expectedVersion, p_request_id: attempt.requestId,
    });
    if (error) throw error;
    const result = data?.[0];
    if (!result || typeof result.shared !== "boolean"
        || !Number.isInteger(result.version) || result.version < 0
        || (result.version === 0 && result.shared)) {
      throw new Error("Friend analytics sharing was not confirmed by the server.");
    }
    return { shared: result.shared, version: result.version };
  }
  if (attempt.operation === "block" || attempt.operation === "unblock") {
    if (!uuid.test(attempt.profileId)) throw new Error("Invalid Creator profile.");
    const { data, error } = attempt.operation === "block"
      ? await rpc.rpc("block_creator", {
        p_target_profile_id: attempt.profileId.toLowerCase(), p_request_id: attempt.requestId,
      })
      : await rpc.rpc("unblock_creator", {
        p_target_profile_id: attempt.profileId.toLowerCase(), p_request_id: attempt.requestId,
      });
    if (error) throw error;
    if (typeof data !== "boolean") throw new Error("Safety setting was not confirmed by the server.");
    return attempt.operation === "block" ? { blocked: data } : { removed: data };
  }
  if (attempt.operation !== "report") throw new Error("Unsupported Creator safety action.");
  if (!uuid.test(attempt.profileId) || !reportCategories.has(attempt.category)
      || attempt.details.length > 2000 || attempt.details !== attempt.details.trim()) {
    throw new Error("Check the report details and try again.");
  }
  const { data, error } = await rpc.rpc("report_creator", {
    p_target_profile_id: attempt.profileId.toLowerCase(), p_category: attempt.category,
    p_details: attempt.details, p_request_id: attempt.requestId,
  });
  if (error) throw error;
  if (typeof data !== "string" || !uuid.test(data)) {
    throw new Error("Report receipt was not confirmed by the server.");
  }
  return { reportId: data };
}

export class CreatorFriendActionSession {
  private pending: CreatorFriendAttempt | null = null;
  private sending = false;
  private readonly client: SupabaseClient<Database>;
  private readonly makeRequestId: () => string;
  private readonly requestScope: (request: (client: SupabaseClient<Database>) => Promise<CreatorFriendResult>) => Promise<CreatorFriendResult>;

  constructor(client: SupabaseClient<Database>, makeRequestId = () => crypto.randomUUID(),
    requestScope?: (request: (client: SupabaseClient<Database>) => Promise<CreatorFriendResult>) => Promise<CreatorFriendResult>) {
    this.client = client;
    this.makeRequestId = makeRequestId;
    this.requestScope = requestScope ?? ((request) => request(this.client));
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async run(command: CreatorFriendCommand): Promise<CreatorFriendResult> {
    if (this.pending || this.sending) throw new Error("Retry or resolve the previous action first.");
    validateCommand(command);
    const requestId = this.makeRequestId();
    if (!uuid.test(requestId)) throw new Error("A valid request ID is unavailable.");
    this.pending = { ...command, requestId } as CreatorFriendAttempt;
    return this.dispatch();
  }

  async retryPending(): Promise<CreatorFriendResult> {
    if (!this.pending) throw new Error("There is no friend action to retry.");
    if (this.sending) throw new Error("A friend action is already in progress.");
    return this.dispatch();
  }

  private async dispatch(): Promise<CreatorFriendResult> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no friend action to send.");
    this.sending = true;
    try {
      const result = await this.requestScope((scoped) => performFriendCommand(scoped, attempt));
      this.pending = null;
      return result;
    } catch (error) {
      if (definitive(error)) this.pending = null;
      throw error;
    } finally {
      this.sending = false;
    }
  }
}
