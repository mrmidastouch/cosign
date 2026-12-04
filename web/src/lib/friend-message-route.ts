/** Preserve only a validated exact-notice pair across a conversation retry. */
export function friendMessageRetryHref(
  profileId: string, notice: { notificationId: string; messageId: string } | null,
): string {
  const path = `/app/creator/community/friends/${encodeURIComponent(profileId)}/messages`;
  const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
  if (!notice || !uuid.test(notice.notificationId) || !uuid.test(notice.messageId)) return path;
  const query = new URLSearchParams({ messageNotice: notice.notificationId, message: notice.messageId });
  return `${path}?${query.toString()}`;
}
