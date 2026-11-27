import type {
  CreatorCircleMessage, CreatorCircleMessageCursor, CreatorCircleMessagePage,
} from "./supabase/creator-circles";

export async function readCircleMessageHistory(
  readPage: (before?: CreatorCircleMessageCursor) => Promise<CreatorCircleMessagePage>,
  oldestLoadedTime: number | null,
  isCurrent: () => boolean,
): Promise<CreatorCircleMessagePage | null> {
  const confirmed: CreatorCircleMessage[] = [];
  let before: CreatorCircleMessageCursor | undefined;
  for (;;) {
    const page = await readPage(before);
    if (!isCurrent()) return null;
    confirmed.push(...page.messages);
    // A speaker can become invisible anywhere in the loaded history. Read
    // through the entire displayed time range, including same-millisecond ties.
    if (!page.nextCursor || oldestLoadedTime === null
        || Date.parse(page.nextCursor.sentAt) < oldestLoadedTime) {
      return { messages: confirmed, nextCursor: page.nextCursor };
    }
    before = page.nextCursor;
  }
}
