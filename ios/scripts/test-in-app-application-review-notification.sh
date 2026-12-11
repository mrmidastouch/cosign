#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/InAppNotificationsService.swift"
view="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"

python3 - "$service" "$view" <<'PY'
from pathlib import Path
import sys

service_path, view_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()

def declaration(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed declaration: {marker}")

assert 'case applicationUnderReview = "application_under_review"' in service
assert 'case completionSubmitted = "completion_submitted"' in service
assert 'case completionApproved = "completion_approved"' in service
assert 'case .applicationUnderReview: "Application under review"' in view
assert 'case .completionSubmitted: "Completion ready for review"' in view
assert 'case .completionApproved: "Work approved"' in view
assert 'case .completionApproved:\n            "The Brand approved your completed work."' in view
assert 'case .completionApproved: "checkmark.seal.fill"' in view
assert '? "View approval" : "Open conversation"' in view
assert 'case .creatorCompletionApproved(let target)' in view
assert 'case .campaignOutreachResponse: "Creator responded to your invitation"' in view
assert 'case .campaignOutreachResponse: "bubble.left.and.bubble.right.fill"' in view
assert 'case .campaignOutreachResponse: "Open conversation"' in view
assert 'case .supportTicketReply: "Support replied"' in view
assert 'SupportTicketsView(appearance: .system, initialTicketID: ticketID, linkedOwnerID: listOwnerID)' in view
assert 'case supportTicketReply = "support_ticket_reply"' in service
assert 'parts[1].hasPrefix("ticket=")' in service
event = declaration(service, "enum CosignNotificationEvent")
assert 'self = Self(rawValue: rawValue) ?? .unsupported' in event
compatibility = declaration(service, "enum InAppNotificationCompatibilityPolicy")
assert 'row.event_type == .unsupported || row.target(for: role) != nil' in compatibility
assert 'InAppNotificationCompatibilityPolicy.canDisplay(row, for: role)' in service
assert 'case .unsupported: "New activity"' in view
assert 'Update Cosign to open this notification.' in view
feed = declaration(view, "struct InAppNotificationsView")
push_open = declaration(feed, "@MainActor private func openLocatedPushNotification")
assert 'guard openTarget(for: row) != nil else' in push_open
assert 'case .applicationUnderReview: "View campaign"' in view
assert 'expectedPublishedVersion: campaignVersion' in view
assert 'DealPaymentStatusView(' in view and 'stage: .creatorMarkedComplete' in view
bell = declaration(view, "struct InAppNotificationBellLink")
assert 'unreadCount.map { $0 > 0 } == true ? "bell.fill" : "bell"' in bell
assert '.cosignWorkspaceHeaderControl()' in bell
assert '.buttonStyle(.plain)' in bell
assert '.task(id: realtimeTaskKey) { await refreshCountWhileActive() }' in bell
assert 'InAppNotificationRealtimeContract.topic(for: ownerID)' in bell
assert 'InAppNotificationRealtimeContract.event' in bell
assert 'config.isPrivate = true' in bell
assert 'await refreshCount()' in bell and 'await client.removeChannel(channel)' in bell
assert 'activeRefreshIntervalNanoseconds' in bell
assert 'for await status in reconnects' in bell and 'if hasSubscribed' in bell
assert 'scheduleRealtimeCountRefresh()' in bell
assert 'guard case .unsubscribed = status, hasSubscribed else { continue }' in bell
assert 'realtimeReconnectGraceNanoseconds' in bell
assert 'shouldRecoverUnsubscribedRealtimeChannel(' in bell
bell_auth = declaration(bell, "@MainActor private func watchAuthChanges()")
assert 'session?.user.id != countOwnerID' in bell_auth
assert 'countOwnerID = nil' in bell_auth and 'unreadCount = nil' in bell_auth
assert 'realtimeConnectionGeneration += 1' in bell_auth
assert '.refreshable { await refreshAfterRealtimeInvalidation() }' in feed
assert 'Button("Retry") { Task { await refreshAfterRealtimeInvalidation() } }' in feed
refresh_loop = declaration(feed, "@MainActor private func refreshWhileActive()")
assert 'await refreshAfterRealtimeInvalidation()' in refresh_loop
initial_load = 'if listOwnerID == nil && rows.isEmpty {\n            await refresh()\n        }'
assert initial_load in refresh_loop
assert refresh_loop.replace(initial_load, '').count('await refresh()') == 0
assert 'let periodicRefreshTask = Task { @MainActor in' in refresh_loop, \
    "Keep an active feed reconciled if a transient Broadcast invalidation is missed."
assert 'periodicRefreshTask.cancel()' in refresh_loop, \
    "Cancel the periodic fallback when the Realtime stream stops or the screen leaves foreground."
periodic_refresh = declaration(feed, "@MainActor private func refreshPeriodically()")
assert 'await waitForRealtimeRetry()' in periodic_refresh and \
       'await refreshAfterRealtimeInvalidation()' in periodic_refresh, \
    "The active notification feed should reconcile on the fallback interval while Realtime remains subscribed."
assert 'canApplyRealtimeInvalidation(' in declaration(
    feed, "@MainActor private func refreshAfterRealtimeInvalidation()"
)
assert 'isLoadingMore: loadingMore' in feed
assert 'isOpeningNotification: notificationOpenInProgress || initialPushLookupInProgress' in feed
assert 'isRetryingRead: retryingReadID != nil' in feed
assert 'Text(markingVisibleRead' in feed and '"Mark loaded as read"' in feed
assert 'Task { await markVisibleNotificationsRead() }' in feed
batch_read = declaration(feed, "@MainActor private func markVisibleNotificationsRead()")
assert 'InAppNotificationVisibleReadPolicy.notificationIDs(in: rows)' in feed
assert 'isCurrentListRequest(request, ownerID: ownerID)' in batch_read
assert 'InAppNotificationsService.markLoadedRead(' in batch_read
assert 'ids: ids, role: role, expectedOwnerID: ownerID' in batch_read
assert 'readStatusFailures.insert(notificationID)' in batch_read
assert 'await flushPendingRealtimeRefresh()' in batch_read
assert 'for await status in reconnects' in refresh_loop and 'if hasSubscribed' in refresh_loop
assert 'scheduleRealtimeRefresh()' in refresh_loop
assert 'guard case .unsubscribed = status, hasSubscribed else { continue }' in refresh_loop
assert 'realtimeReconnectGraceNanoseconds' in refresh_loop
assert 'shouldRecoverUnsubscribedRealtimeChannel(' in refresh_loop
feed_auth = declaration(feed, "@MainActor private func watchAuthChanges()")
assert 'eventOwnerID != listOwnerID' in feed_auth
assert 'clearAccountScopedState()' in feed_auth and 'listOwnerID = nil' in feed_auth
assert 'realtimeConnectionGeneration += 1' in feed_auth
retry_wait = declaration(feed, "@MainActor private func waitForRealtimeRetry()")
assert 'activeRefreshIntervalNanoseconds' in retry_wait
assert 'BrandMarkUnderReviewParameters(' in Path(
    service_path.parent / "BrandApplicantsService.swift"
).read_text()
print("Application routing and notification live-refresh race checks passed.")
PY

sh "$repo_root/ios/tests/in-app-notifications/run.sh"
