#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"
service="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-deals-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

printf '%s\n' 'import Foundation' > "$test_dir/CreatorDealsPaginationAccessibility.swift"
sed -n '/^enum CreatorDealsPaginationAccessibility {/,/^}/p' "$source" \
  >> "$test_dir/CreatorDealsPaginationAccessibility.swift"
sed -n '/^enum CreatorDealsRequestContext {/,/^}/p' "$source" \
  >> "$test_dir/CreatorDealsPaginationAccessibility.swift"
sed -n '/^enum CreatorDealsRealtimeRefreshPolicy {/,/^}/p' "$source" \
  >> "$test_dir/CreatorDealsPaginationAccessibility.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorDealsPaginationAccessibility.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorDealsPaginationAccessibilityTests.swift" \
  -o "$test_dir/creator-deals-pagination-tests"
"$test_dir/creator-deals-pagination-tests"

printf '%s\n' 'import Foundation' > "$test_dir/CreatorDealPageRules.swift"
{
  sed -n '/^enum CosignCampaignType: /,/^}/p' "$repo_root/ios/Cosign/Sources/CampaignDraftService.swift"
  sed -n '/^enum CosignDealStage: /,/^}/p; /^enum CosignDealOrigin: /,/^}/p' "$service"
  sed -n '/^enum CreatorOutreachOfferState: /,/^}/p; /^enum CreatorOutreachResponse: /,/^}/p' "$service"
  sed -n '/^struct CreatorDealCard: /,/^}/p; /^struct CreatorDealCursor: /,/^}/p; /^struct CreatorDealPage {/,/^}/p' "$service"
  sed -n '/^enum CreatorDealsError: /,/^}/p; /^enum CreatorDealPageRules {/,/^}/p' "$service"
  sed -n '/^extension CreatorDealPageRules {/,/^}/p' "$service"
} >> "$test_dir/CreatorDealPageRules.swift"
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorDealPageRules.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorDealPageRulesTests.swift" \
  -o "$test_dir/creator-deal-page-rules-tests"
"$test_dir/creator-deal-page-rules-tests"

"$swift_compiler" -frontend -parse "$service" "$source"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert 'accessibilityIdentifier("creator.deals.load-more")' in source
assert 'CreatorDealsPaginationAccessibility.label(' in source
assert 'CreatorDealsPaginationAccessibility.hint(' in source
assert '.disabled(loading || loadingMore)' in source
assert 'Task { await loadMore() }' in source
assert 'accessibilityLabel(loading ? "Loading deals" : "Try loading deals again")' in source
assert 'private func isCurrentListRequest(ownerID: UUID, request: Int) async -> Bool' in source
assert 'discardStaleListRequest(request)' in source
assert 'listOwnerID: listOwnerID' in source
assert '.task(id: realtimeTaskKey) { await refreshWhileActive() }' in source
assert 'InAppNotificationRealtimeContract.topic(for: ownerID)' in source
assert 'InAppNotificationRealtimeContract.event' in source
assert 'config.isPrivate = true' in source
assert 'currentOwnerID == ownerID' in source
assert 'scheduleRealtimeRefresh()' in source
assert 'await flushPendingRealtimeRefresh()' in source
assert 'await watchAuthChanges()' in source
assert 'InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds' in source
assert 'CreatorDealsRequestContext.acceptsOutreachResponse(' in source
assert 'private func isCurrentOutreachResponse(ownerID: UUID, dealID: UUID) async -> Bool' in source
refresh = source[source.index('@MainActor private func refresh()'):
                 source.index('@MainActor private func loadMore()')]
assert 'CreatorDealPageRules.refreshedSnapshot(through: loadedPageBoundary)' in refresh
assert 'CreatorDealsService.list(before: before, expectedOwnerID: userID)' in refresh
assert refresh.index('await isCurrentListRequest(ownerID: userID, request: request)') < refresh.index('items = displayedDeals.map')
assert refresh.index('items = displayedDeals.map') < refresh.index('loadedPageBoundary = page.oldestDealCursor')
assert 'displayedDeals.insert(focusedDeal, at: 0)' in refresh, \
    'An exact outreach lookup may change display order without moving the chronological page boundary.'
assert 'loadedPageBoundary = nil' in source
assert 'guard let cursor, !loading, !loadingMore' in source
assert 'before: cursor, expectedOwnerID: ownerID' in source, \
    'Pin later pages to the same Creator as the first page.'
send_response = source[
    source.index('@MainActor private func sendOutreachResponse('):
    source.index('@MainActor private func performOutreachResponse(')
]
perform_response = source[
    source.index('@MainActor private func performOutreachResponse('):
    source.index('@MainActor @discardableResult private func discardOutreachAttempt(')
]
assert send_response.index('await isCurrentOutreachResponse(ownerID: userID') < send_response.index(
    'CreatorOutreachResponseAttemptStore.save(attempt, userID: userID)'
), 'A response retry may be saved only while the same Creator and deal remain active.'
assert 'clearOutreachBusyIfOwned(by: expectedOwnerID, dealID: card.deal_id)' in send_response
response_result = perform_response.index(
    'let result = try await CreatorDealsService.respondToOutreach('
)
assert 'attempt, expectedOwnerID: userID' in perform_response[response_result:], \
    'Send the response through the Creator identity that owns this deal route.'
response_owner_check = perform_response.index(
    'await isCurrentOutreachResponse(ownerID: userID, dealID: card.deal_id)', response_result
)
assert response_owner_check > response_result, \
    'A late server result must be checked against the current owner before changing UI or retry state.'
assert response_owner_check < perform_response.index(
    'discardOutreachAttempt(attempt, userID: userID)'
), 'A stale result cannot clear the prior Creator’s Keychain retry.'
discard_response = source[source.index('@MainActor @discardableResult private func discardOutreachAttempt('):
                          source.index('@MainActor private func clearTerminalOutreachAttempt(')]
assert 'responseAttempts[attempt.dealID] == attempt' in discard_response
assert 'CreatorOutreachResponseAttemptStore.clear(attempt, userID: userID)' in discard_response
refresh_snapshots = source[source.index('@MainActor private func refresh() async'):
                           source.index('@MainActor private func refreshAfterWorkspaceReturn(')]
assert 'responseAttempts = try CreatorOutreachResponseAttemptStore.load(userID: userID)' in refresh_snapshots
assert 'responseAttempts = try CreatorOutreachResponseAttemptStore.load(userID: ownerID)' in refresh_snapshots
for cleanup in ('CreatorOutreachResponseAttemptStore.clear(', 'discardOutreachAttempt(', 'clearTerminalOutreachAttempt('):
    assert cleanup not in refresh_snapshots, \
        'Refreshing status or loading a later page cannot infer that the stored response was recorded.'
print("Creator Deals pagination, retry accessibility, stale-request, and Realtime refresh checks passed.")
PY

python3 - "$service" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
start = service.index("    static func list(\n        before: CreatorDealCursor?")
end = service.index("    static func brandAvatarURL(", start)
listing = service[start:end]
assert "CreatorDealPageRules.isStrictlyDescending(" in listing
assert "CreatorDealPageRules.precedesCursor(" in listing
assert "rowsAreOrdered" in listing
assert "rowsPrecedeCursor" in listing
assert "Set(rows.map(\\.deal_id)).count == rows.count" in listing
print("Creator deal server-page ordering and cursor validation wiring checks passed.")
PY
