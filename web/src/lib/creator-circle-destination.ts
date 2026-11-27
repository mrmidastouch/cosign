const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export type CreatorCircleNotice =
  | { kind: "mention"; id: string; channelId: string; messageId: string }
  | { kind: "join_request"; id: string };

export type CreatorCircleDestination = { circleId: string; notice: CreatorCircleNotice | null };

export function readCreatorCircleDestination(params: {
  circle?: string | string[]; notice?: string | string[];
  channel?: string | string[]; message?: string | string[];
}): CreatorCircleDestination | null {
  function id(value?: string | string[]) {
    return typeof value === "string" && uuid.test(value) ? value.toLowerCase() : null;
  }
  const circleId = id(params.circle);
  if (!circleId) return null;
  if (params.notice === undefined && params.channel === undefined && params.message === undefined) {
    return { circleId, notice: null };
  }
  const noticeId = id(params.notice);
  if (!noticeId) return null;
  if (params.channel === undefined && params.message === undefined) {
    return { circleId, notice: { kind: "join_request", id: noticeId } };
  }
  const channelId = id(params.channel);
  const messageId = id(params.message);
  return channelId && messageId
    ? { circleId, notice: { kind: "mention", id: noticeId, channelId, messageId } }
    : null;
}
