import type {
  CreatorCircleMessage, CreatorCircleMessageCursor, CreatorCircleMessagePage,
} from "./supabase/creator-circles";

export async function readCircleMessageHistory(
  readPage: (before?: CreatorCircleMessageCursor) => Promise<CreatorCircleMessagePage>,
  oldestLoadedTime: number | null,
  isCurrent: () => boolean,
): Promise<CreatorCircleMessagePage | null> {
  const confirmed: CreatorCircleMessage[] = [];
  const seenCursors = new Set<string>();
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
    const cursorKey = `${page.nextCursor.sentAt}:${page.nextCursor.messageId.toLowerCase()}`;
    if (seenCursors.has(cursorKey)) throw new Error("Circle history cursor did not advance.");
    seenCursors.add(cursorKey);
    before = page.nextCursor;
  }
}
