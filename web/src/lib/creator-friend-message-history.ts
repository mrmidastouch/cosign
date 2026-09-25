export type FriendMessageIdentity = {
  message_id: string;
  sent_by_me: boolean;
};

export function mergeFriendMessageHistory<T extends FriendMessageIdentity>(
  newerPage: readonly T[], olderHistory: readonly T[],
): T[] {
  const newerIds = new Set(newerPage.map((message) => message.message_id));
  return [...newerPage, ...olderHistory.filter((message) => !newerIds.has(message.message_id))];
}
