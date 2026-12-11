/** Whether the composer can submit its current draft or a pinned retry. */
export function canSubmitDealMessage(body: string, pending: boolean, busy: boolean): boolean {
  return !busy && (pending || body.trim().length > 0);
}
