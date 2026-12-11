type CursorPage<Item, Cursor> = { items: Item[]; nextCursor: Cursor | null };
type OldestCursor<Cursor> = { cursor: Cursor; compare: (left: Cursor, right: Cursor) => number };

/** Reread from the head using fresh cursors, optionally through a previously loaded position. */
export async function refreshLoadedPages<Item, Cursor>(
  pageCount: number,
  read: (before: Cursor | null) => Promise<CursorPage<Item, Cursor>>,
  identity: (item: Item) => string,
  isCurrent: () => boolean,
  oldest?: OldestCursor<Cursor>,
): Promise<CursorPage<Item, Cursor> | null> {
  const items = new Map<string, Item>();
  let nextCursor: Cursor | null = null;
  for (let pageNumber = 0; pageNumber < pageCount
    || (oldest && nextCursor !== null && oldest.compare(oldest.cursor, nextCursor) < 0); pageNumber++) {
    if (!isCurrent()) return null;
    const page = await read(nextCursor);
    if (!isCurrent()) return null;
    if (oldest && nextCursor !== null && page.nextCursor !== null
        && oldest.compare(page.nextCursor, nextCursor) >= 0) {
      throw new Error("The next page did not advance the cursor.");
    }
    for (const item of page.items) {
      const id = identity(item);
      if (!items.has(id)) items.set(id, item);
    }
    nextCursor = page.nextCursor;
    if (nextCursor === null) break;
  }
  return { items: [...items.values()], nextCursor };
}
