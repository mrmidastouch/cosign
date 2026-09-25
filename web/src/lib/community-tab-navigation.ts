export type FriendBucket = "incoming" | "sent" | "friends";

const friendBuckets: readonly FriendBucket[] = ["incoming", "sent", "friends"];

export function nextFriendBucket(current: FriendBucket, key: string): FriendBucket | null {
  if (key === "Home") return friendBuckets[0];
  if (key === "End") return friendBuckets[friendBuckets.length - 1];
  const direction = key === "ArrowRight" ? 1 : key === "ArrowLeft" ? -1 : 0;
  if (direction === 0) return null;
  const currentIndex = friendBuckets.indexOf(current);
  return friendBuckets[(currentIndex + direction + friendBuckets.length) % friendBuckets.length];
}
