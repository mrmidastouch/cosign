export function timestampNanoseconds(value: string): bigint | null {
  const match = /^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,9}))?(Z|[+-]\d{2}:\d{2})$/.exec(value);
  if (!match) return null;
  const second = Date.parse(`${match[1]}${match[3]}`);
  if (!Number.isFinite(second)) return null;
  const fraction = BigInt((match[2] ?? "").padEnd(9, "0"));
  return BigInt(second) * BigInt(1_000_000) + fraction;
}

/** Compare RFC 3339 timestamps without dropping Postgres microseconds. */
export function compareIsoTimestamps(left: string, right: string): -1 | 0 | 1 | null {
  const leftTime = timestampNanoseconds(left);
  const rightTime = timestampNanoseconds(right);
  if (leftTime === null || rightTime === null) return null;
  return leftTime < rightTime ? -1 : leftTime > rightTime ? 1 : 0;
}
