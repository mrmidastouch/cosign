import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import type { CreatorCircleNotice } from "../creator-circle-destination";

type Mention = { message_id: string; display_name: string; body: string; sent_at: string };
type JoinRequest = { profile_id: string; display_name: string; handle: string; membership_version: number };
export type CircleNoticeContent = { kind: "mention"; record: Mention } | { kind: "join_request"; record: JoinRequest };
export type CircleNoticeDecision = { requestId: string; action: "approve" | "decline"; applicant: JoinRequest };

type NoticeDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      get_my_creator_circle_mention: {
        Args: { p_notification_id: string; p_circle_id: string; p_channel_id: string; p_message_id: string };
        Returns: Mention[];
      };
      get_my_creator_circle_join_request_notice: {
        Args: { p_notification_id: string; p_circle_id: string };
        Returns: JoinRequest[];
      };
      respond_to_creator_circle_join_request_version_web: {
        Args: {
          p_circle_id: string; p_profile_id: string; p_expected_version: number;
          p_action: CircleNoticeDecision["action"]; p_request_id: string;
        };
        Returns: { circle_id: string; profile_id: string; membership_state: string; membership_version: number }[];
      };
    };
  };
};

function api(client: SupabaseClient<Database>) {
  return client as unknown as SupabaseClient<NoticeDatabase>;
}

export async function readCircleNotice(
  client: SupabaseClient<Database>, circleId: string, notice: CreatorCircleNotice,
): Promise<CircleNoticeContent | null> {
  if (notice.kind === "mention") {
    const { data, error } = await api(client).rpc("get_my_creator_circle_mention", {
      p_notification_id: notice.id, p_circle_id: circleId, p_channel_id: notice.channelId, p_message_id: notice.messageId,
    });
    if (error) throw error;
    return data[0] ? { kind: "mention", record: data[0] } : null;
  }
  const { data, error } = await api(client).rpc("get_my_creator_circle_join_request_notice", {
    p_notification_id: notice.id, p_circle_id: circleId,
  });
  if (error) throw error;
  return data[0] ? { kind: "join_request", record: data[0] } : null;
}

export async function decideCircleNotice(
  client: SupabaseClient<Database>, circleId: string, decision: CircleNoticeDecision,
): Promise<void> {
  const { data, error } = await api(client).rpc("respond_to_creator_circle_join_request_version_web", {
    p_circle_id: circleId, p_profile_id: decision.applicant.profile_id,
    p_expected_version: decision.applicant.membership_version,
    p_action: decision.action, p_request_id: decision.requestId,
  });
  if (error) throw error;
  const expectedState = decision.action === "approve" ? "member" : "left";
  if (data.length !== 1 || data[0]?.circle_id !== circleId
      || data[0]?.profile_id !== decision.applicant.profile_id
      || data[0]?.membership_state !== expectedState
      || data[0]?.membership_version !== decision.applicant.membership_version + 1) {
    throw new Error("The request decision is unconfirmed.");
  }
}
