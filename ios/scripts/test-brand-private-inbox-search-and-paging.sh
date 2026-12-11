#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift"
service="$repo_root/ios/Cosign/Sources/BrandPrivateInboxService.swift"
messages="$repo_root/ios/Cosign/Sources/DealMessagesService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-inbox-interactions.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum BrandPrivateInboxRealtimeRefreshPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandPrivateInboxDisplayRules {/,/^}/p' "$view"
  sed -n '/^enum BrandPrivateInboxPageRules {/,/^}/p' "$service"
} > "$test_dir/BrandPrivateInboxRules.swift"

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$view"
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandPrivateInboxRules.swift" \
  "$repo_root/ios/Cosign/Tests/BrandPrivateInboxSearchAndPagingTests.swift" \
  -o "$test_dir/brand-private-inbox-tests"
"$test_dir/brand-private-inbox-tests"

python3 - "$view" "$service" "$messages" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
messages = Path(sys.argv[3]).read_text()

def block(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

content = block(view, "@ViewBuilder private var content")
workspace_header = block(view, "private var workspaceHeader: some View {")
category_section = block(view, "@ViewBuilder private func categorySection")
search_layout = block(view, "private var inboxSearchLayout")
search_field = block(view, "private var inboxSearchField")
category_filter = block(view, "private var inboxCategoryFilter")
conversation_row = block(view, "private func conversationRow(")
refresh = block(view, "@MainActor private func refresh(expectedOwnerID:")
refresh_rooms = block(view, "@MainActor private func refreshRooms(request: Int, ownerID: UUID)")
workspace_reset = block(view, "@MainActor private func resetForWorkspaceChangeIfNeeded()")
accepts_response = block(view, "@MainActor private func acceptsPrivateResponse(")
realtime = block(view, "@MainActor private func refreshWhileActive()")
schedule_realtime_refresh = block(view, "@MainActor private func scheduleRealtimeRefresh()")
flush_realtime_refresh = block(view, "@MainActor private func flushPendingRealtimeRefresh()")
watch_auth = block(view, "@MainActor private func watchAuthChanges()")
reset_identity = block(view, "@MainActor private func resetForIdentityChange(to nextOwnerID: UUID?)")
verify_owner = block(view, "@MainActor private func verifyCurrentOwner()")
clear_private = block(view, "@MainActor private func clearPrivateInboxAfterAccessLoss()")
load_more = block(view, "@MainActor private func loadMore()")
load_more_rooms = block(view, "@MainActor private func loadMoreRooms()")
service_list = block(service, "static func list(")
owner_pinned_clients = block(service, "private static func ownerPinnedClients(")
require_owner = block(service, "private static func requireCurrentOwner(")

assert ".refreshable { await refresh() }" in view
assert '.task(id: realtimeTaskKey) { await refreshWhileActive() }' in view
assert '.task { await watchAuthChanges() }' in view
assert 'private var realtimeTaskKey: String' in view
assert 'client.channel(\n                    InAppNotificationRealtimeContract.topic(for: ownerID)\n                ) { config in\n                    config.isPrivate = true\n                }' in realtime
assert 'event: InAppNotificationRealtimeContract.event' in realtime
assert 'try await channel.subscribeWithError()' in realtime
assert realtime.index('await refresh()') < realtime.index('for await _ in updates')
assert realtime.index('await verifyCurrentOwner() == ownerID') < realtime.index('try await channel.subscribeWithError()')
assert 'guard let ownerID = await verifyCurrentOwner()' in realtime
assert 'scheduleRealtimeRefresh()' in realtime
assert 'await client.removeChannel(channel)' in realtime
assert 'BrandPrivateInboxRealtimeRefreshPolicy.reconnectIntervalNanoseconds' in view
assert 'currentOwnerID != realtimeOwnerID' not in watch_auth
assert 'session?.user.id' in watch_auth
assert 'resetForIdentityChange(to: nextOwnerID)' in watch_auth
assert 'identityResolved' in watch_auth
assert all(token in reset_identity for token in [
    'rows = []', 'rooms = []', 'cursor = nil', 'roomCursor = nil',
    'generation += 1', 'realtimeConnectionGeneration += 1',
    'searchText = ""', 'categoryFilter = .all', 'searchFocused = false'
]), 'An account change must invalidate old private inbox rows and in-flight requests.'
assert all(token in workspace_reset for token in [
    'generation += 1', 'rows = []', 'rooms = []', 'cursor = nil',
    'roomCursor = nil', 'searchText = ""', 'categoryFilter = .all'
]), 'Workspace changes must immediately clear the previous workspace inbox.'
assert '.onChange(of: workspaceID)' in view
assert 'await verifyCurrentOwner()' in refresh
assert 'expectedOwnerID: ownerID' in refresh
assert 'await acceptsPrivateResponse(request: request, ownerID: ownerID)' in refresh
assert 'await acceptsPrivateResponse(request: request, ownerID: ownerID)' in refresh_rooms
assert 'BrandPrivateInboxRealtimeRefreshPolicy.acceptsResponse(' in accepts_response
assert 'BrandPrivateInboxRealtimeRefreshPolicy.canRefresh(' in flush_realtime_refresh
assert 'isLoadingRooms: roomsLoading' in flush_realtime_refresh
assert 'await flushPendingRealtimeRefresh()' in refresh
assert 'await flushPendingRealtimeRefresh()' in load_more
assert 'await flushPendingRealtimeRefresh()' in load_more_rooms
assert 'accessibilityLabel("Search conversations and campaigns")' in view
assert 'accessibilityLabel("Filter by campaign type")' in view
assert "dynamicTypeSize.isAccessibilitySize" in search_layout
assert "VStack(alignment: .leading, spacing: 8)" in search_layout and \
       "HStack(spacing: 10)" in search_layout, \
    "Brand Inbox search and filter must stack at accessibility sizes and stay compact otherwise."
assert "inboxSearchField" in search_layout and "inboxCategoryFilter" in search_layout
assert '.frame(maxWidth: .infinity, alignment: .leading)' in search_layout, \
    "The stacked campaign filter must retain full-width alignment at accessibility sizes."
assert '.frame(minHeight: 48)' in search_field and '.frame(minHeight: 48)' in category_filter, \
    "Both inbox controls must retain their minimum touch height."
clear_search_label = search_field.index('.accessibilityLabel("Clear search")')
clear_search_start = search_field.rfind('Button {', 0, clear_search_label)
clear_search = search_field[clear_search_start:clear_search_label]
assert '.frame(width: 44, height: 44)' in clear_search and \
       '.contentShape(Rectangle())' in clear_search, \
    "Brand Inbox Clear search must expose a reliable 44x44 hit target."
assert 'ViewThatFits(in: .horizontal)' in workspace_header and \
       '.fixedSize(horizontal: true, vertical: false)' in workspace_header and \
       '.fixedSize(horizontal: false, vertical: true)' in workspace_header, \
    "Long Brand workspace names must fall back from the compact header to wrapped text."
assert 'accessibilityIdentifier("brand.inbox.initial-retry")' in view
assert 'accessibilityIdentifier("brand.inbox.refresh-retry")' in view
assert 'accessibilityIdentifier("brand.inbox.load-more-conversations")' in view
assert "Search covers loaded conversations" in view
assert "visibleRows.isEmpty && visibleRooms.isEmpty" in view
assert "BrandPrivateInboxDisplayRules.matches(" in view
assert "searchText = \"\"" in workspace_reset and "categoryFilter = .all" in workspace_reset
assert 'Text("Campaign")' not in category_section, "Campaign title is the context heading"
assert "privateMessagesHeading" not in view, "Each private thread already identifies its origin"
assert "Text(campaignTitle)" in category_section
assert "Shared campaign room" in category_section
assert "Brief, announcements, and group chat" in category_section
assert "Open shared campaign room for" in category_section
assert "Private · \\(row.deal_origin == .brandOutreach ? \"Brand invite\" : \"Application\") · \\(dealStageLabel(row.deal_stage))" in conversation_row
assert 'Text(dateLabel(row))' in conversation_row
assert conversation_row.count('Text(row.creator_display_name)') >= 3 and \
       'ViewThatFits(in: .horizontal)' in conversation_row and \
       '.fixedSize(horizontal: true, vertical: false)' in conversation_row and \
       '.fixedSize(horizontal: false, vertical: true)' in conversation_row and \
       '.truncationMode(.tail)' not in conversation_row, \
    'Long Creator names must fall back to wrapped text instead of truncating beside the date.'
assert 'status: \\(dealStageLabel(row.deal_stage))' in conversation_row
stage_labels = block(view, "private func dealStageLabel(")
assert 'case .creatorMarkedComplete: "Awaiting Brand review"' in stage_labels
assert 'case .paymentDue: "Payment due"' in stage_labels
assert 'case .paymentInProgress: "Payment in progress"' in stage_labels
assert "BrandPrivateInboxService.isAccessDenied(error)" in refresh
assert "BrandPrivateInboxService.isAccessDenied(error)" in load_more
assert "BrandPrivateInboxService.isAccessDenied(error)" not in refresh_rooms
assert "clearPrivateInboxAfterAccessLoss()" not in refresh_rooms
assert "BrandPrivateInboxService.isAccessDenied(error)" not in load_more_rooms
assert "clearPrivateInboxAfterAccessLoss()" not in load_more_rooms
for token in ["rows = []", "rooms = []", "cursor = nil", "roomCursor = nil", "generation += 1", "accessDenied = true"]:
    assert token in clear_private, f"Access revocation must clear stale private inbox state: {token}"

assert 'rpc("list_brand_private_inbox"' in service_list
assert "p_workspace_id: workspaceID" in service_list
assert "expectedOwnerID: UUID" in service_list
assert "requireCurrentOwner(" in owner_pinned_clients and \
       "session.user.id == expectedOwnerID" in owner_pinned_clients and \
       service_list.index("ownerPinnedClients(") < service_list.index('.rpc("list_brand_private_inbox"') < \
       service_list.index("try requireCurrentOwner("), \
    "Inbox reads must verify the owner before and after the network request."
assert "authClient.auth.currentSession?.user.id" in require_owner
assert "BrandPrivateInboxError.ownerChanged" in require_owner
assert "BrandPrivateInboxPageRules.precedesCursor(" in service
assert "BrandPrivateInboxPageRules.isStrictlyDescending(" in service
assert "Set(visibleRows.map(\\.deal_id)).count == visibleRows.count" in service_list
assert 'from("deals")' not in service, "Inbox reads must remain behind the membership-checked RPC"
assert 'p_message_id: attempt.messageID' in messages
assert 'guard confirmedID == attempt.messageID' in messages
print("Brand private inbox state, accessibility, privacy, pagination, and send-idempotency checks passed.")
PY
