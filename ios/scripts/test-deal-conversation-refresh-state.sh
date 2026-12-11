#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
service="$repo_root/ios/Cosign/Sources/DealMessagesService.swift"
campaign_view="$repo_root/ios/Cosign/Sources/CampaignRoomView.swift"
campaign_service="$repo_root/ios/Cosign/Sources/CampaignRoomService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-conversation-realtime.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum DealMessageRealtimeContract {/,/^}/p' "$view"
  sed -n '/^enum DealConversationRealtimeRefreshPolicy {/,/^}/p' "$view"
  sed -n '/^enum DealMessageSenderRole:/,/^}/p; /^struct DealMessage:/,/^}/p; /^struct DealMessageCursor:/,/^}/p; /^struct DealMessagePage {/,/^}/p; /^enum ConversationHistoryRefresh {/,/^}/p; /^enum DealMessageHistoryRefresh {/,/^}/p; /^enum DealMessagesError:/,/^}/p' "$service"
  sed -n '/^enum CampaignRoomChannel: String, Codable {/,/^}/p' "$campaign_service"
  sed -n '/^enum CampaignRoomMessageRealtimeContract {/,/^}/p' "$campaign_service"
} > "$test_dir/DealConversationRealtimeRefreshPolicy.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/DealConversationRealtimeRefreshPolicy.swift" \
  "$repo_root/ios/Cosign/Tests/DealConversationRealtimeRefreshPolicyTests.swift" \
  -o "$test_dir/deal-conversation-realtime-tests"
"$test_dir/deal-conversation-realtime-tests"

python3 - \
  "$view" \
  "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift" \
  "$repo_root/ios/Cosign/UITests/DealForegroundRealtimeStagingUITests.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
desk_source = Path(sys.argv[2]).read_text()
staging_test_source = Path(sys.argv[3]).read_text()
refresh_start = source.index("@MainActor private func refresh() async {")
refresh_end = source.index("@MainActor private func loadMore() async {", refresh_start)
refresh = source[refresh_start:refresh_end]
assert "guard let actorID = client.auth.currentSession?.user.id else {" in refresh
assert "throw DealMessagesError.ownerChanged" in refresh
assert "CosignBackend.client.auth.user()" not in refresh, \
    "Message refresh should use the local session identity, not make an extra Auth network request."

# A pull-to-refresh keeps the loaded thread visible while the same account's
# data is revalidated. Initial loads and account/deal changes remain blocking.
assert "loading = !hasLoadedConversation" in refresh
assert "var canPreserveLoadedConversation = false" in refresh
identity_check = refresh.index("let identityChanged = loadedUserID != actorID")
preserve_check = refresh.index(
    "canPreserveLoadedConversation = hasLoadedConversation && !identityChanged"
)
identity_reset = refresh.index("if identityChanged {", identity_check)
service_load = refresh.index("async let page = DealMessagesService.latestPages(")
assert identity_check < preserve_check < identity_reset < service_load
persist_old_draft = refresh.index("persistConversationDraft(draft)", identity_reset)
clear_old_draft = refresh.index('draft = ""', identity_reset)
rebind_owner = refresh.index("userID = actorID", identity_reset)
assert identity_reset < persist_old_draft < min(clear_old_draft, rebind_owner) < service_load, \
    "An account change must persist the old owner's unsaved draft before clearing it and rebinding this route."
for reset in ("messages = []", "cursor = nil", "stage = nil",
              "loading = true", "hasLoadedConversation = false"):
    assert reset in refresh[identity_reset:service_load], \
        f"Account changes must clear/block the thread before reload: {reset}"

# Preserve cached text only for a transient fetch failure after confirming the
# same account. Authorization/no-row failures clear it and return to a retry.
failure = refresh[refresh.rindex("} catch {"):]
assert failure.index("if isConversationAccessFailure(error)") < failure.index(
    "else if canPreserveLoadedConversation && hasLoadedConversation"
)
deny_start = source.index("@MainActor private func hideDeniedConversation()")
deny_end = source.index("@MainActor private func authenticatedOwnerMatches", deny_start)
deny = source[deny_start:deny_end]
assert "hideDeniedConversation()" in failure
for clear in ("messages = []", "cursor = nil", "stage = nil",
              "hasLoadedConversation = false", "failed = true", "accessDenied = true",
              "refreshGeneration += 1", "sendGeneration += 1"):
    assert clear in deny, \
        f"Authorization failure must clear cached conversation content: {clear}"
assert "draft =" not in deny and "pending =" not in deny and "clearPendingAttempt" not in deny
page = source[refresh_end:source.index("@MainActor private func send(retry:", refresh_end)]
assert page.index("guard request == refreshGeneration, activeDealID == requestedDealID") < \
       page.index("hideDeniedConversation()"), "Only the current page request may revoke its conversation."
assert source.count("hideDeniedConversation()") == 5, \
    "Refresh, earlier history, sends, and send confirmation must use the same denial handling."
assert 'if !accessDenied && mayPresentNoticeConversation {\n                Divider()\n                composer' in source
assert '"28000", "42501", "PGRST116"' in source
assert 'refreshNotice = "Couldn’t refresh messages. Showing the last loaded messages."' in refresh
assert "if let refreshNotice" in source and "refreshFailureState(refreshNotice)" in source
assert 'Button("Retry") { Task { await refresh() } }' in source
notice_gate = refresh.index('if let noticeScope, noticeScope.ownerID != actorID')
assert notice_gate < refresh.index('requestOwnerID = actorID') < identity_reset
exact_record = refresh.index('let record = try await revalidateNotice(noticeScope)')
assert identity_reset < exact_record < service_load
assert 'client.auth.currentSession?.user.id == actorID' in refresh[exact_record:service_load]
authorize_notice = refresh[refresh.index('@MainActor private func revalidateNotice('):]
assert 'scope.target.dealID == dealID, scope.target.workspaceID == contractWorkspaceID' in authorize_notice
assert 'target: scope.target, expectedOwnerID: scope.ownerID' in authorize_notice
assert 'else { throw DealConversationNoticeAccessError.unavailable }' in authorize_notice
assert 'scope.allowsLegacyFallback && verifiedNotice != scope.target && error.code == "PGRST202"' in authorize_notice
assert 'loadedUserID == noticeScope.ownerID' in source and '!mayPresentNoticeConversation' in source

# Brand and Creator deal threads subscribe to the existing, private
# per-deal message broadcast. The payload is an invalidation only; message
# content is reloaded through the party-checked RPC.
assert 'DealMessageRealtimeContract.topic(dealID: dealID)' in source
assert 'DealMessageRealtimeContract.event' in source
assert 'InAppNotificationRealtimeContract.topic(for: ownerID)' not in source
assert 'config.isPrivate = true' in source
assert 'try await channel.subscribeWithError()' in source
assert 'await client.removeChannel(channel)' in source
assert 'await refresh()' in source[source.index('for await _ in updates'):]
subscribed = source.index('try await channel.subscribeWithError()')
realtime_start = source.index('@MainActor private func refreshWhileActive() async {')
realtime_scope = source[realtime_start:subscribed]
assert 'guard ownerID == noticeScope.ownerID else { return }' in realtime_scope
assert 'guard hasLoadedConversation, !accessDenied else {' in realtime_scope
post_subscribe_refresh = source.index('await refresh()', subscribed)
update_stream = source.index('for await _ in updates', post_subscribe_refresh)
assert post_subscribe_refresh < update_stream, \
    "Re-read after joining to close the gap before the subscription becomes active."
assert 'guard currentOwnerID == ownerID else { break }' in source
assert 'nanoseconds: DealConversationRealtimeRefreshPolicy.reconnectIntervalNanoseconds' in source
assert 'realtimeConnectionGeneration += 1' in source
assert 'resetForIdentityChange()' in source
assert 'await flushPendingRealtimeRefresh()' in source
assert 'isSending: sending' in source and 'isLoadingMore: loadingMore' in source, \
    "Realtime refreshes must wait until message sends or history paging finish."
assert 'isRefreshingMessages: realtimeRefreshInFlight' in source
assert 'DealMessageHistoryRefresh.merging(' in refresh
assert 'publishHistory(mergedPage)' in refresh

# The focused native Staging route suppresses the automatic login reward in
# DEBUG builds, so route acceptance cannot award Credits or alter streak state.
claim_start = desk_source.index("private func claimCreatorLoginRewardInBackground() {")
claim_end = desk_source.index("\n}", claim_start)
claim = desk_source[claim_start:claim_end]
assert "#if DEBUG" in claim
assert '"-cosign.skipCreatorLoginRewardForUITests"' in claim
assert "-cosign.skipCreatorLoginRewardForUITests" in staging_test_source

# Debounced invalidations that expire while the room is busy stay pending.
# Each busy phase must try the flush again when it ends so the newest message
# does not wait for an unrelated later broadcast.
hooks_start = source.index('.onChange(of: loading)')
hooks_end = source.index('.onChange(of: dealID)', hooks_start)
busy_state_hooks = source[hooks_start:hooks_end]
for state in ('loading', 'loadingMore', 'sending'):
    assert f'.onChange(of: {state})' in busy_state_hooks, \
        f"A pending Realtime refresh must resume after {state} changes."
assert busy_state_hooks.count('await flushPendingRealtimeRefresh()') == 3, \
    "Every busy-state completion should resume the deferred refresh."
assert 'shouldFlushPendingRefresh(' in source
assert 'isPending: realtimeRefreshPending' in source

campaign = Path(sys.argv[1].replace('DealConversationView.swift', 'CampaignRoomView.swift')).read_text()
campaign_service = Path(sys.argv[1].replace('DealConversationView.swift', 'CampaignRoomService.swift')).read_text()
assert 'let channel = tab.channel?.rawValue ?? "brief"' in campaign
assert 'CampaignRoomMessageRealtimeContract.topic(' in campaign
assert 'event: CampaignRoomMessageRealtimeContract.event' in campaign
assert 'InAppNotificationRealtimeContract.topic(for: ownerID)' not in campaign
assert 'config.isPrivate = true' in campaign
assert 'await client.removeChannel(channel)' in campaign
assert 'for await _ in updates' in campaign
assert 'channel:\\(channel.rawValue):messages' in campaign_service
assert 'let mergedPage = DealMessageHistoryRefresh.merging(page, with: loaded)' in campaign
assert 'cursor = mergedPage.nextCursor' in campaign
assert 'loadedRoomIdentity == requestedRoom' in campaign
assert 'CampaignRoomService.latestPages(' in campaign
assert 'DealMessageHistoryRefresh.latestPages(overlapping: loadedIDs)' in campaign_service
assert 'isRefreshingMessages: realtimeRefreshInFlight' in campaign
assert 'isLoading: loading' in campaign
assert 'await refreshVisibleChannel(' in campaign
assert 'refreshVisibleChannel' in campaign and 'CampaignRoomService.list(' in campaign

print("Deal conversation refresh, identity, access, and Realtime wiring checks passed.")
PY
