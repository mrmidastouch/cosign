#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/CreatorFriendConversationView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-friend-realtime.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$view"

python3 - "$view" "$test_dir/PolicyTests.swift" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
policy_start = view.index("enum CreatorFriendConversationRealtimePolicy {")
policy_open = view.index("{", policy_start)
depth = 0
policy_end = None
for index in range(policy_open, len(view)):
    if view[index] == "{":
        depth += 1
    elif view[index] == "}":
        depth -= 1
        if depth == 0:
            policy_end = index + 1
            break
assert policy_end is not None

policy = view[policy_start:policy_end]
assert "fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000" in policy
assert ".task(id: realtimeTaskKey) { await watchForMessageInvalidations() }" in view
assert "InAppNotificationRealtimeContract.topic(for: ownerID)" in view
assert "InAppNotificationRealtimeContract.event" in view
assert "config.isPrivate = true" in view
assert "threadID: threadID, expectedOwnerID: ownerID" in view
assert "The event contains no message content." in view
assert "queuedLatestRefresh = true" in view
assert "private func scheduleQueuedLatestRefresh()" in view
assert view.count("scheduleQueuedLatestRefresh()") >= 4
assert "reconnectGraceNanoseconds: UInt64 = 5_000_000_000" in policy
assert "reconnectBackoffNanoseconds: UInt64 = 2_000_000_000" in policy
assert "static func shouldRecoverUnsubscribedChannel(" in policy
assert "static func shouldReconnect(" in policy

watch = view.split(
    "@MainActor private func watchForMessageInvalidations() async {", 1
)[1].split("@MainActor private func blockCreator() async {", 1)[0]
subscribed = watch.index("try await channel.subscribeWithError()")
post_subscribe_refresh = watch.index("await refreshLatest()", subscribed)
message_stream = watch.index("for await _ in updates", post_subscribe_refresh)
assert subscribed < post_subscribe_refresh < message_stream, \
    "Reconcile after joining to close the initial-read/subscription race."

Path(sys.argv[2]).write_text("""import Foundation

""" + policy + """

@main enum CreatorFriendConversationRealtimePolicyTests {
    static func main() {
        precondition(CreatorFriendConversationRealtimePolicy.shouldListen(
            isSceneActive: true, isCancelled: false))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldListen(
            isSceneActive: false, isCancelled: false))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldListen(
            isSceneActive: true, isCancelled: true))
        precondition(CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: true, isCancelled: false, isLoading: false,
            isRefreshing: false, isLoadingMore: false, isSending: false))
        precondition(!CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: false, isCancelled: false, isLoading: false,
            isRefreshing: false, isLoadingMore: false, isSending: false))
        precondition(!CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: true, isCancelled: false, isLoading: false,
            isRefreshing: true, isLoadingMore: false, isSending: false))
        precondition(!CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: true, isCancelled: false, isLoading: false,
            isRefreshing: false, isLoadingMore: true, isSending: false))
        precondition(!CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: true, isCancelled: false, isLoading: false,
            isRefreshing: false, isLoadingMore: false, isSending: true))
        precondition(CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
            isSceneActive: true, isCancelled: false, hasConversation: true))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
            isSceneActive: false, isCancelled: false, hasConversation: true))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
            isSceneActive: true, isCancelled: true, hasConversation: true))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
            isSceneActive: true, isCancelled: false, hasConversation: false))
        precondition(CreatorFriendConversationRealtimePolicy.fallbackRefreshIntervalNanoseconds == 15_000_000_000)
        precondition(CreatorFriendConversationRealtimePolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: false, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: false,
            isSceneActive: true, isCancelled: false))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: false, isCancelled: false))
        let owner = UUID()
        precondition(CreatorFriendConversationRealtimePolicy.shouldReconnect(
            isSceneActive: true, isCancelled: false,
            authenticatedOwnerID: owner, expectedOwnerID: owner, displayedOwnerID: owner))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldReconnect(
            isSceneActive: true, isCancelled: false,
            authenticatedOwnerID: UUID(), expectedOwnerID: owner, displayedOwnerID: owner))
        precondition(!CreatorFriendConversationRealtimePolicy.shouldReconnect(
            isSceneActive: false, isCancelled: false,
            authenticatedOwnerID: owner, expectedOwnerID: owner, displayedOwnerID: owner))
        print("Creator friend conversation realtime policy checks passed.")
    }
}
""")
PY

xcrun swiftc -parse-as-library "$test_dir/PolicyTests.swift" -o "$test_dir/policy-tests"
"$test_dir/policy-tests"
echo "Creator friend conversation private invalidation checks passed."
