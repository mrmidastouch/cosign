#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-in-app-notifications.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"
service_source="$repo_root/ios/Cosign/Sources/InAppNotificationsService.swift"
ui_test_source="$repo_root/ios/Cosign/UITests/NativeOnboardingFlowUITests.swift"
staging_runner_source="$repo_root/ios/scripts/test-staging-auth-ui.sh"
app_source="$repo_root/ios/Cosign/Sources/CosignApp.swift"
creator_desk_source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
policy_source="$test_dir/InAppNotificationRequestPolicy.swift"
routing_source="$test_dir/InAppNotificationRouting.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source"

python3 - "$view_source" "$service_source" "$policy_source" "$routing_source" "$ui_test_source" "$staging_runner_source" "$app_source" "$creator_desk_source" <<'PY'
from pathlib import Path
import sys

view_path, service_path, policy_path, routing_path, ui_test_path, staging_runner_path, app_path, creator_desk_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()
ui_tests = ui_test_path.read_text()
staging_runner = staging_runner_path.read_text()
app_source = app_path.read_text()
creator_desk = creator_desk_path.read_text()

for required in (
    'if unreadCount.map({ $0 > 0 }) == true || !visibleUnreadNotificationIDs.isEmpty {',
    'Button {\n                                preferencesPresented = true\n                            } label: {',
    'Label("Manage", systemImage: "slider.horizontal.3")',
    '.accessibilityLabel("Notification preferences")',
    '.sheet(isPresented: $preferencesPresented)',
    'NotificationPreferencesView(role: role)',
    'ToolbarItem(placement: .topBarLeading)',
    'Button("Done") { preferencesPresented = false }',
    '.accessibilityIdentifier("notification-preferences-done")',
    "if loading && rows.isEmpty",
    "else if failed && rows.isEmpty",
    "if failed { refreshFailureState }",
    ".refreshable { await refreshAfterRealtimeInvalidation() }",
    'Label("Couldn’t refresh"',
    'Text("No notifications yet")',
    '.accessibilityIdentifier("notification-feed.loading")',
    '.accessibilityIdentifier("notification-feed.failure")',
    '.accessibilityIdentifier("notification-feed.empty")',
    '.accessibilityIdentifier("notification-feed.items")',
    'private var unreadSummaryHeader: some View',
    'private var unreadCountSummary: some View',
    'private var markLoadedAsReadButton: some View',
    "InAppNotificationRequestPolicy.accepts(",
    "InAppNotificationRequestPolicy.mayApplyReadFailure(",
    "InAppNotificationViewRequestContext.accepts(",
    "InAppNotificationBatchReadPolicy.canStart(",
    "isCurrentListRequest(",
    "clearAccountScopedState()",
    '.task(id: realtimeTaskKey) { await refreshWhileActive() }',
    '.task { await watchAuthChanges() }',
    "private func refreshWhileActive() async",
    "InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds",
    "try await Task.sleep(",
    "InAppNotificationRealtimeContract.topic(for: ownerID)",
    "config.isPrivate = true",
    'channel.broadcastStream(\n                    event: InAppNotificationRealtimeContract.event',
    "try await channel.subscribeWithError()",
    "let reconnects = channel.statusChange",
    "for await status in reconnects",
    "if case .subscribed = status {",
    "for await _ in updates",
    "reconnectTask.cancel()",
    "await client.removeChannel(channel)",
    "refreshAfterRealtimeInvalidation()",
    "realtimeRefreshPending = true",
    "realtimeConnectionGeneration += 1",
    "realtimeDebounceNanoseconds",
    "scheduleRealtimeCountRefresh()",
    "scheduleRealtimeRefresh()",
    'notificationHeading(title: rowTitle, date: rowDate, unread: unread)',
    "InAppNotificationInteractionPolicy.openTarget(row, for: role, release: releaseDestinations)",
    "private func notificationRowContent(",
    "showsDisclosure: canOpen",
    'action: "Activity update"',
    'notificationMarkReadButton(row, title: rowTitle)',
    '.accessibilityHint("Marks this notification as read without opening it.")',
    'if failedRead { parts.append("read status not confirmed") }',
    '.accessibilityHint("Marks it as read without opening the notification.")',
    "selected = target",
    "case .brandMessage(let dealID, let workspaceID):",
    "contractWorkspaceID: workspaceID",
    'case .applicationPassed: "Application decision"',
    'case .applicationWithdrawn: "Application withdrawn"',
    'case .creatorContractSigned: "Creator signed the agreement"',
    'case .creatorContractSigned:\n            "The signed copy is available in Contracts."',
    'case .creatorContractSigned: "View agreement"',
    'case .creatorPayoutPaid: "Withdrawal complete"',
    'case .creatorPayoutFailed: "Payout needs attention"',
    'case .creatorPayoutPaid, .creatorPayoutFailed, .paymentAvailable: "View activity"',
    'case .creatorWallet(let notificationID, let event):',
    'case .applicationWithdrawn:\n            "The creator withdrew this application."',
    'case .applicationWithdrawn: "View application"',
    'case .applicationPassed:\n            "You weren’t selected for this campaign."',
    'case .applicationPassed: "xmark.circle.fill"',
    'case .applicationPassed: "View campaign"',
    "case .creatorApplicationPassed(let campaignID, let campaignVersion):",
    "let rowBody = body(for: row, canOpen: canOpen)",
    'title: rowTitle, body: rowBody, date: rowDate, unread: unread,',
    "if let rowBody {",
    '"Updating read status for \\(title)"',
    'Button("Retry") { Task { await refreshAfterRealtimeInvalidation() } }',
    'Button(loadingMore ? "Loading…"',
):
    assert required in view, f"Missing notification-feed behavior: {required}"

assert "refreshProgressState" not in view and 'Text("Refreshing")' not in view, \
    "Background revalidation should not add a full-width status plate above populated notices"
assert "isRefreshing: refreshing" in view, \
    "Background revalidation must still block overlapping Realtime refreshes"

assert view.count("let reconnects = channel.statusChange") == 2, \
    "Both the unread badge and open feed refresh after channel reconnects"

for required in (
    'rpc("list_my_in_app_notifications_for_role"',
    'rpc("count_my_unread_in_app_notifications_for_role"',
    'rpc("mark_my_in_app_notification_read"',
    "accepts(requestGeneration: Int, currentGeneration: Int)",
    "currentUnreadIDs.contains(notificationID)",
    'case applicationPassed = "application_passed"',
    'case applicationWithdrawn = "application_withdrawn"',
    'case creatorPayoutPaid = "creator_payout_paid"',
    'case creatorPayoutFailed = "creator_payout_failed"',
    'case paymentAvailable = "payment_available"',
    "case creatorApplicationPassed(campaignID: UUID, campaignVersion: Int)",
    "if event_type == .applicationPassed",
    "if event_type == .newApplication || event_type == .applicationWithdrawn",
    "targetCampaignID == campaign_id, deal_id == nil",
):
    assert required in service, f"Missing notification server/request contract: {required}"

for source in (view, service):
    assert "requestAuthorization" not in source, \
        "Opening notifications must never prompt for system push permission."

def declaration(source, marker):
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

post_destination = declaration(view, "private struct BrandCampaignPostNotificationDestination:")
post_case = view[view.index('case .brandCampaignPostLink(let dealID, let workspaceID, let notificationID):'):
                 view.index('case .brandApplication(let applicationID, let campaignID, let workspaceID):')]
assert 'if let listOwnerID {' in post_case
assert 'dealID: dealID, workspaceID: workspaceID, notificationID: notificationID, ownerID: listOwnerID' in post_case
assert 'selected = nil' in declaration(view, '@MainActor private func clearAccountScopedState()')
post_scope = declaration(post_destination, 'private var activeScope:')
assert 'scenePhase == .active, observedOwnerID == ownerID' in post_scope
assert 'currentNotificationOwnerID() == ownerID' in post_scope
assert 'ownerID: ownerID, dealID: dealID, workspaceID: workspaceID, notificationID: notificationID' in post_scope
post_body = declaration(post_destination, 'var body: some View {')
assert 'CosignBackend.isProduction && !DealDeliverablesView.isEnabled(for: .brand)' in post_body
assert '.task' not in post_body
post_load = declaration(post_destination, '@MainActor private func loadPost()')
assert post_load.index('guard let scope = activeScope') < post_load.index('BrandDealCreatorPostLinksService.notifiedPost(')
assert 'notificationID: scope.notificationID, dealID: scope.dealID, workspaceID: scope.workspaceID' in post_load
assert 'expectedUserID: scope.ownerID' in post_load
assert post_load.index('generation == requestID, activeScope == scope') < post_load.index('result = (scope, resolution)')
assert 'error.code == "42501" || error.code == "PGRST202"' in post_load
assert 'result = nil' in post_load
assert "result.scope == activeScope" in post_destination
assert 'case .unavailable:' in post_destination

wallet_destination = declaration(view, "private struct CreatorWalletNoticeDetail:")
assert "notificationID: notificationID, event: event, ownerID: listOwnerID" in view
assert "observedOwnerID == ownerID" in wallet_destination
assert "currentNotificationOwnerID() == ownerID" in wallet_destination
assert "result.scope == activeScope" in wallet_destination
assert "request == requestID, activeScope == scope" in wallet_destination
assert "notificationID: scope.notificationID, expectedEvent: scope.event, expectedOwnerID: scope.ownerID" in wallet_destination
assert 'walletHistory: role == .creator && CosignBackend.deskEnabled(' in view
assert 'CreatorWalletNotificationDestination(ownerID: ownerID)' in wallet_destination
assert 'CosignBackend.marketplaceEnabled(.creatorDealBrief)' in wallet_destination
assert "record.payout_state" in wallet_destination
assert 'record.event_type == .creatorPayoutFailed ? "Payout issue reported' in wallet_destination
wallet_reader = declaration(service, "static func walletNoticeRecord(")
assert '.rpc("get_my_creator_wallet_notice_record"' in wallet_reader
assert "NotificationReadParameters(p_notification_id: notificationID)" in wallet_reader
assert wallet_reader.index("verifyOwner(") < wallet_reader.index("CreatorWalletNoticeRecord.resolve(")
assert "context.requestClient" in wallet_reader

message_detail = declaration(view, "private struct MessageNoticeDetail: View")
message_reader = declaration(service, "static func dealMessageNoticeRecord(")
assert "MessageNoticeDetail(target: .deal(notice), ownerID: listOwnerID)" in view
assert 'get_my_deal_message_notice' in message_reader
assert "p_campaign_id: target.campaignID, p_message_id: target.messageID" in message_reader
assert message_reader.index("verifyOwner(") < message_reader.index("record.message_id == target.messageID")
assert "request == requestID, self.activeTarget == activeTarget" in message_detail
assert "currentNotificationOwnerID() == ownerID" in message_detail
assert "if phase != .active { invalidateResult() }" in message_detail
assert '.navigationDestination(item: $openedDealConversation)' in message_detail and 'minHeight: 44' in message_detail
assert 'target: notice, ownerID: ownerID, allowsLegacyFallback: false' in message_detail
assert 'target: deal, ownerID: ownerID, allowsLegacyFallback: allowsLegacyFallback' in message_detail
assert 'workspaceID: scope.target.workspaceID, noticeScope: scope' in message_detail
assert 'if currentOwnerID != ownerID { openedDealConversation = nil }' in message_detail
assert 'fixedSize(horizontal: false, vertical: true)' in message_detail and '.lineLimit(' not in message_detail
assert 'error.code == "PGRST202"' in message_detail, "Keep direct conversation routing on older deployments."
assert 'if case .deal(let notice) = activeTarget, verifiedDealNotice == notice' in message_detail
assert 'if case .deal = activeTarget, !clearExisting,' in message_detail
watch_message = declaration(message_detail, '@MainActor private func watchMessage()')
assert 'activeTarget.isFriend' not in watch_message and 'activeTarget.isRoom' not in watch_message
assert watch_message.index('await loadMessage()') < watch_message.index('await loadMessage(clearExisting: false)')
friend_reader = declaration(service, "static func friendMessageNoticeRecord(")
assert '.rpc("get_my_creator_friend_message_notice"' in friend_reader
assert 'p_notification_id: notificationID, p_profile_id: profileID, p_message_id: messageID' in friend_reader
assert friend_reader.index('verifyOwner(') < friend_reader.index('record.profile_id == profileID, record.message_id == messageID')
assert 'target: .friend(profileID: profileID, notificationID: notificationID, messageID: messageID)' in view
assert ('await loadMessage(clearExisting: false)' in message_detail and
        'guard self.activeTarget == activeTarget else { return }' in message_detail), \
    "An open Friend message notice must revalidate current access and clear the card after denial."
assert 'CreatorFriendConversationView(profileID: profileID)' in message_detail
room_reader = declaration(service, "static func campaignRoomMessageNoticeRecord(")
assert '.rpc("get_my_campaign_room_message_notice"' in room_reader
assert 'p_channel: target.channel, p_deal_id: target.dealID, p_workspace_id: target.workspaceID' in room_reader
assert room_reader.index('verifyOwner(') < room_reader.index('record.message_id == target.messageID')
assert 'record.channel == target.channel' in room_reader
assert 'MessageNoticeDetail(target: .room(notice), ownerID: listOwnerID)' in view
assert 'notice: room, ownerID: ownerID, allowsLegacyNoticeFallback: allowsLegacyFallback' in message_detail
assert 'case .legacyConversation = visibleResolution' in message_detail
assert 'conversation(allowsLegacyFallback: true)' in message_detail
assert 'allowsLegacyFallback: Bool = false' in message_detail

archived_destination = declaration(view, "private struct NotificationDealConversationDestination: View")
assert "archivedCreatorCampaignID: campaignID" in view and \
       "if mayOpenConversation" in archived_destination and \
       "archive.ownerID == client.auth.currentSession?.user.id" in archived_destination and \
       "forceReadOnly: archivedCreatorCampaignID != nil" in archived_destination, \
    "The withdrawal notice must guard the read-only conversation under the active Creator account."
archive_read = declaration(archived_destination, "@MainActor private func loadHeaderContext()")
assert 'noticeScope: noticeScope' in archived_destination
assert archive_read.index('guard noticeScope.ownerID == ownerID') < archive_read.index('guard role != .brand else { return }') < archive_read.index('BrandContractsService.get(')
archive_binding = archive_read.index("verifiedArchive = (dealID, campaignID, ownerID)")
for required in (
    "dealID: dealID, expectedOwnerID: ownerID",
    "workspace.deal_id == dealID",
    "workspace.campaign_id == archiveCampaignID",
    "workspace.deal_stage == .readOnlyArchive",
    "request == requestGeneration, !Task.isCancelled",
    "currentOwnerID == ownerID",
):
    assert 0 <= archive_read.index(required) < archive_binding, \
        f"The archived conversation must confirm {required} before publishing access."

unread_summary_header = declaration(view, "@ViewBuilder private var unreadSummaryHeader:")
assert "if dynamicTypeSize.isAccessibilitySize" in unread_summary_header and \
       "VStack(alignment: .leading, spacing: 8)" in unread_summary_header and \
       "markLoadedAsReadButton" in unread_summary_header, \
    "At accessibility sizes, stack the unread count and batch action in a leading-aligned column."
assert "HStack" in unread_summary_header, \
    "Keep the compact unread summary row at standard text sizes."

mark_loaded_as_read = declaration(view, "private var markLoadedAsReadButton:")
assert "Task { await markVisibleNotificationsRead() }" in mark_loaded_as_read and \
       ".frame(" in mark_loaded_as_read and \
       "maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil" in mark_loaded_as_read and \
       ".contentShape(Rectangle())" in mark_loaded_as_read and \
       ".disabled(notificationOpenInProgress || retryingReadID != nil ||" in mark_loaded_as_read, \
    "The same batch-read action should keep its loading gate and a full-width accessibility-size target."
assert '.accessibilityLabel(markingVisibleRead' in mark_loaded_as_read and \
       '.accessibilityHint(' in mark_loaded_as_read, \
    "Keep the batch action's existing accessible name and scope hint."

notification_icon = declaration(view, "@ViewBuilder private func notificationIcon(")
assert ".background(CosignTheme.selectionSurface(isDark: dark), in: Circle())" in notification_icon, \
    "Notification type icons should keep the same pale circular backing."

notification_row = declaration(view, "private func notificationRowContent(")
assert ".background(unread" not in notification_row, \
    "Unread rows should not add a competing purple block behind the checkmark affordance."

mark_read = declaration(view, "private func notificationMarkReadButton(")
assert 'Image(systemName: "checkmark")' in mark_read and \
       '.foregroundStyle(muted)' in mark_read and \
    ".frame(minWidth: 44, minHeight: 44)" in mark_read and \
    ".contentShape(Circle())" in mark_read and \
    '.accessibilityIdentifier("notification-feed.mark-read.\\(row.id.uuidString)")' in mark_read, \
    "The mark-read action should use a neutral checkmark and retain its accessible 44-point hit target."
assert ".background(" not in mark_read, \
    "The regular mark-read checkmark should not introduce a purple rectangle or capsule."

retry_read = declaration(view, "private func notificationReadRetryButton(")
assert ".background(accent.opacity(0.09), in: Capsule())" in retry_read, \
    "Only the failed-read retry action should use its distinct light capsule state."

feed_start = view.index("struct InAppNotificationsView: View")
feed_body = declaration(view[feed_start:], "private var notificationFeed: some View {")
assert "ToolbarItem(placement: .topBarTrailing)" not in feed_body, \
    "Notification preferences must not add a competing navigation bar to the feed."
assert "ToolbarItem(placement: .topBarLeading)" in feed_body, \
    "The preferences sheet should have its own explicit Done control."

badge_coordinator = declaration(service, "enum NativeApplicationBadgeCoordinator")
assert ".notificationSettings()" in badge_coordinator, \
    "Badge updates should read the existing system setting without prompting."
assert ".setBadgeCount(badgeCount)" in badge_coordinator and ".setBadgeCount(0)" in badge_coordinator, \
    "Unread counts should update and clear the app icon badge when permitted."
assert '.accessibilityIdentifier("notification-feed.unread-count")' in view, \
    "Keep the loaded unread count identifiable for read-only notification-detail acceptance."
desk_accessibility_item = declaration(creator_desk, "private func accessibilityNavigationItem(")
assert 'accessibilityNavigationItem("Desk", icon: "desk", selected: isNavigationTabSelected(nil))' in creator_desk and \
       '.accessibilityIdentifier("creator-destination-\\(title.lowercased())")' in desk_accessibility_item, \
    "The accessibility-size Creator navigation grid should preserve the Desk destination identifier."
assert 'role: .creator,\n                        initialNotificationID: initialNotificationID\n                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)' in creator_desk, \
    "The Creator notification feed should mask scrolling rows beneath its pinned header."
assert 'role: .brand,\n                        initialNotificationID: initialNotificationID\n                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)' in creator_desk, \
    "The Brand notification feed should mask scrolling rows beneath its pinned header."
for header_marker in (
    "private func screenWithNavigationDock<Content: View>(",
    "private func screenWithRouteHeader<Content: View>(",
):
    header_wrapper = declaration(creator_desk, header_marker)
    assert "let fadeBelowHeader: CGFloat = dynamicTypeSize.isAccessibilitySize ? 12 : 8" in header_wrapper and \
           "let opaqueThroughHeader = headerHeight / (headerHeight + fadeBelowHeader)" in header_wrapper and \
           ".frame(height: headerHeight + fadeBelowHeader)" in header_wrapper and \
           ".offset(y: -headerHeight)" in header_wrapper and \
           ".allowsHitTesting(false)" in header_wrapper, \
        "The pinned-header fade must clear scrolled rows without reaching the first notification controls."

notification_test = declaration(
    ui_tests, "func testStagingCreatorReadPrivateMessageNoticeOpensConversationWithoutChangingUnreadCount()"
)
assert 'opensExistingReadDetail: true' in notification_test, \
    "The Staging read-detail route must use the focused already-read notification path."
notification_helper = declaration(ui_tests, "private func runStagingCreatorNotificationFeed(")
row_capture_start = notification_helper.index('let rowMarkReadButtons =')
row_capture_end = notification_helper.index("if requireBrandDealDeepLink {", row_capture_start)
row_capture = notification_helper[row_capture_start:row_capture_end]
assert 'NSPredicate(format: "identifier BEGINSWITH %@", "notification-feed.mark-read.")' in row_capture and \
       "firstRowMarkReadButton.isHittable" in row_capture and \
       'named: "CR-021 Staging Creator Notification Row"' in row_capture and \
       "notificationUnreadCount.label, unreadCountBeforeScroll" in row_capture and \
       "firstRowMarkReadButton.tap()" not in row_capture, \
    "The Staging row capture must scroll to the check control without activating it or changing unread count."
assert '"-cosign.skipCreatorLoginRewardForUITests"' in notification_helper, \
    "Notification UI acceptance must not award login Credits or change streak state."
assert '"-cosign.disableProductAnalyticsForUITests"' in notification_helper and \
       '"-cosign.disableCreatorReminderMaterializationForUITests"' in notification_helper, \
    "Read-only notification acceptance must not write analytics or materialize reminders during Desk entry."
assert 'app.staticTexts["Save Password?"]' in notification_helper and \
       'springboard.staticTexts["Save Password?"]' in notification_helper and \
       'CGVector(dx: 0.32, dy: 0.63)' in notification_helper, \
    "The Staging feed route should dismiss the late iOS password sheet even when its button is omitted from accessibility."
assert '"-cosign.accessibilitySizeForUITests"' in notification_helper, \
    "The notification screen should use the test-only maximum Dynamic Type override without enlarging system prompts."
size_override = declaration(app_source, "private var usesAccessibilitySizeForUITests")
assert "#if DEBUG" in size_override and "#else" in size_override and \
       'ProcessInfo.processInfo.arguments.contains("-cosign.accessibilitySizeForUITests")' in size_override and \
       ".accessibility5" in app_source, \
       "Maximum Dynamic Type should be enabled only by a DEBUG UI-test launch argument."
read_detail = notification_helper[notification_helper.index("if opensExistingReadDetail {"):]
assert 'let noticeIdentifier = "notification-feed.open.private_message.d1875c1a-1b49-44d7-8bfb-767662124780"' in read_detail and \
       read_detail.count("app.descendants(matching: .any)[noticeIdentifier]") == 2 and \
       '"QA: Public UGC Application Workflow 2026-11-13"' in read_detail and \
       'guard readPrivateMessageNotice.label.contains(", read,") else {' in read_detail and \
       'XCTAssertEqual(unreadCountAfter.label, unreadCountBefore' in read_detail, \
       "The detail screenshot must open only an existing read notice and verify unread count stays unchanged."
assert 'creator-notification-detail)' in staging_runner and \
       'CONTENT_SIZE="${COSIGN_STAGING_QA_CONTENT_SIZE:-}"' in staging_runner and \
       'simctl ui "$TEMP_SIMULATOR_ID" content_size "$CONTENT_SIZE"' in staging_runner, \
       "The Staging screenshot runner must use the isolated temporary Simulator and requested content size."

bell = declaration(view, "struct InAppNotificationBellLink:")
assert "let periodicRefreshTask = Task { @MainActor in" in bell, \
    "The badge must reconcile periodically even while Realtime stays connected."
assert "withTaskCancellationHandler" in bell and "periodicRefreshTask.cancel()" in bell, \
    "Badge reconciliation must stop when its Realtime listener is cancelled."
periodic_refresh = declaration(bell, "@MainActor private func refreshCountPeriodically()")
assert "guard await waitForRealtimeRetry() else { return }" in periodic_refresh and \
    "await refreshCount()" in periodic_refresh, \
    "A one-minute active fallback must retry a missed or failed unread-count refresh."

for marker, reservation in (
    ("@MainActor private func loadMore() async {", "loadingMore = true"),
    ("@MainActor private func markReadWithoutOpening(for row: InAppNotificationRow) async {", "retryingReadID = row.id"),
):
    action = declaration(view, marker)
    assert action.index(reservation) < action.index("guard isCurrentListRequest"), \
        f"{reservation} must reserve the notification action before the auth check suspends"

mark_read_button = declaration(view, "private func notificationMarkReadButton(")
assert ".disabled(notificationOpenInProgress || retryingReadID != nil || markingVisibleRead ||" in mark_read_button, \
    "Individual mark-read controls must disable while the loaded-list batch is running"

policy_path.write_text(
    "import Foundation\n\n" +
    declaration(view, "enum InAppNotificationViewRequestContext {") + "\n\n" +
    declaration(view, "enum InAppNotificationRefreshPolicy {") + "\n\n" +
    declaration(view, "enum InAppNotificationBatchReadPolicy {") + "\n\n" +
    declaration(view, "enum InAppNotificationRealtimeContract {") + "\n\n" +
    declaration(service, "enum InAppNotificationRequestPolicy {") + "\n"
)

payment_service = service_path.with_name("DealPaymentsService.swift").read_text()
payment_lifecycle = service_path.with_name("PaymentLifecycle.swift").read_text()
safe_amount_limit = next(line for line in payment_lifecycle.splitlines() if "static let maximumSafeMinorUnits: Int64" in line)
routing_path.write_text(
    "import Foundation\n\n" +
    declaration(view, "enum InAppNotificationVisibleReadPolicy {") + "\n\n" +
    declaration(service, "enum CosignNotificationRole:") + "\n\n" +
    declaration(service, "enum CosignNotificationEvent:") + "\n\n" +
    declaration(service, "enum InAppNotificationCompatibilityPolicy") + "\n\n" +
    declaration(service, "struct DealMessageNoticeTarget:") + "\n\n" +
    declaration(service, "struct CampaignRoomMessageNoticeTarget:") + "\n\n" +
    declaration(service, "struct CampaignRoomMessageNoticeRecord:") + "\n\n" +
    declaration(service, "struct CircleJoinDecisionNoticeTarget:") + "\n\n" +
    declaration(service, "struct CircleJoinDecisionNoticeRecord:") + "\n\n" +
    declaration(service, "struct BrandDeliverableNoticeTarget:") + "\n\n" +
    declaration(service, "struct CreatorDeliverableNoticeTarget:") + "\n\n" +
    declaration(service, "struct CreatorCompletionApprovalNoticeTarget:") + "\n\n" +
    declaration(service, "enum CosignNotificationTarget:") + "\n\n" +
    declaration(service, "struct InAppNotificationRow:") + "\n\n" +
    declaration(service, "struct InAppNotificationCursor:") + "\n\n" +
    declaration(service, "struct InAppNotificationPage {") + "\n\n" +
    declaration(service, "enum InAppNotificationPagePolicy {") + "\n\n" +
    declaration(service, "struct InAppNotificationReadReceipt:") + "\n\n" +
    declaration(service, "struct CreatorWalletNoticeRecord:") + "\n\n" +
    declaration(service, "enum InAppNotificationsError:") + "\n\n" +
    declaration(payment_service, "enum DealPaymentTimestamp {") + "\n\n" +
    "enum PaymentLifecycle {\n" + safe_amount_limit + "\n}\n\n" +
    declaration(service, "enum InAppNotificationInteractionPolicy") + "\n\n" +
    declaration(view, "enum InAppNotificationViewRequestContext {") + "\n\n" +
    declaration(view, "enum InAppNotificationRefreshPolicy {") + "\n\n" +
    declaration(view, "enum InAppNotificationRealtimeContract {") + "\n\n" +
    declaration(service, "enum InAppNotificationRequestPolicy {") + "\n"
)

circle_decision = declaration(view, "private struct CircleJoinDecisionNoticeDetail: View")
circle_scope = declaration(circle_decision, "private struct Scope: Equatable")
assert "let target: CircleJoinDecisionNoticeTarget" in circle_scope
assert "let session: EmailRecoverySessionPolicy.Identity" in circle_scope
active_circle_scope = declaration(circle_decision, "private var activeScope:")
assert "scenePhase == .active" in active_circle_scope and "observedSession.ownerID == ownerID" in active_circle_scope
assert "observedSession.sessionID != nil" in active_circle_scope
assert "EmailAuthService.activeRecoveryIdentity == observedSession" in active_circle_scope
assert "Scope(target: target, session: observedSession)" in active_circle_scope
assert "result.scope == activeScope" in declaration(circle_decision, "private var visibleResolution:"), \
    "A decision from another session or selected notice must stop rendering."

circle_body = declaration(circle_decision, "var body: some View")
assert ".task(id: activeScope)" in circle_body and "watchDecision(in: scope)" in circle_body
assert ".task { await watchOwner() }" in circle_body
assert "CreatorCommunityView(showCirclesInitially: true)" in circle_body
assert "switch visibleResolution" in circle_body
assert "decisionDetails(record)" in circle_body.split("case .decision(let record):", 1)[1].split("case ", 1)[0]
revoked_circle_body = circle_body.split("case .unavailable:", 1)[1].split("case ", 1)[0]
assert "openCircleLink" not in revoked_circle_body and "decisionDetails" not in revoked_circle_body
circle_details = declaration(circle_decision, "private func decisionDetails(")
assert "if let circleName = record.circle_name" in circle_details
assert "record.can_open_circle, let circleID = record.circle_id" in circle_details
assert "openCircleLink(circleID)" in circle_details
assert "CreatorCommunityView(initialCircleID: circleID)" in declaration(circle_decision, "private func openCircleLink(")

circle_auth = declaration(circle_decision, "@MainActor private func watchOwner()")
assert "client.auth.authStateChanges" in circle_auth and "guard observedSession != next else { continue }" in circle_auth
assert circle_auth.index("requestID = UUID()") < circle_auth.index("result = nil") < circle_auth.index("observedSession = next")
circle_watch = declaration(circle_decision, "@MainActor private func watchDecision(")
assert circle_watch.index("await loadDecision(in: scope, clearing: true)") < \
       circle_watch.index("while !Task.isCancelled, activeScope == scope") < \
       circle_watch.index("InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds") < \
       circle_watch.index("guard !Task.isCancelled, activeScope == scope else { return }") < \
       circle_watch.index("await loadDecision(in: scope, clearing: false)"), \
    "A selected decision must revalidate on the active interval and stop after the scope changes."

circle_load = declaration(circle_decision, "@MainActor private func loadDecision(")
assert "target: scope.target, expectedSession: scope.session" in circle_load
assert "record.map(Resolution.decision) ?? .unavailable" in circle_load
legacy_circle_load = circle_load.split('where error.code == "PGRST202"', 1)[1].split("} catch", 1)[0]
circle_current_request = "guard !Task.isCancelled, requestID == request, activeScope == scope else { return }"
assert legacy_circle_load.index(circle_current_request) < legacy_circle_load.index("CreatorCirclesService.room("), \
    "A response from an old session must not trigger the legacy room read."
assert "scope.target.expectedCircleID" in legacy_circle_load
assert "circleID, expectedOwnerID: ownerID, expectedSession: scope.session" in legacy_circle_load
assert '["42501", "28000"].contains(error.code)' in circle_load
assert circle_load.rindex(circle_current_request) < circle_load.index("result = (scope, resolution)")
assert "markRead" not in circle_watch and "markRead" not in circle_load, \
    "Refreshing an open Circle decision must remain read-only."

feed_refresh = declaration(view, "@MainActor private func refresh() async {")
assert "through: rows.last?.pageCursor" in feed_refresh and \
       "before: before" in feed_refresh and "throw InAppNotificationsError.ownerChanged" in feed_refresh
assert feed_refresh.index("InAppNotificationsService.unreadCount(") < \
       feed_refresh.index("rows = result.notifications") < feed_refresh.index("cursor = result.nextCursor"), \
    "Publish the ordered window and cursor together after the current-account badge read."
for marker in (
    "@MainActor private func loadMore() async {",
    "@MainActor private func markVisibleNotificationsRead() async {",
    "@MainActor private func markReadWithoutOpening(for row: InAppNotificationRow) async {",
    "@MainActor private func retryInitialPushLookup() async {",
):
    assert "!feedReadInProgress" in declaration(view, marker), \
        f"{marker} must wait until the active snapshot read finishes."

feed_entry = declaration(view[feed_start:], "var body: some View {")
assert "CosignBackend.isProduction && !CosignBackend.inAppNotificationsEnabled" in feed_entry
assert "notificationFeed" in feed_entry and "InAppNotificationsService" not in feed_entry
release_destinations = declaration(view, "private var releaseDestinations:")
assert "deliverables: DealDeliverablesView.isEnabled(for: role == .creator ? .creator : .brand)" in release_destinations
assert "agreements: CosignBackend.dealAgreementsEnabled" in release_destinations
assert "completion: CosignBackend.dealCompletionEnabled" in release_destinations
creator_agreement_start = view.index("case .creatorContractReview(let dealID):")
creator_agreement_route = view[creator_agreement_start:view.index(
    "case .creatorWithdrawnDeal(let dealID, let campaignID):", creator_agreement_start
)]
assert "CreatorDealWorkspaceView(dealID: dealID, initialSection: .agreement)" in creator_agreement_route
brand_agreement_start = view.index("case .brandContract(let dealID, let workspaceID):")
brand_agreement_route = view[brand_agreement_start:view.index(
    "case .creatorWallet(let notificationID, let event):", brand_agreement_start
)]
assert "screenTitle: \"Agreements\"" in brand_agreement_route
assert "dealID: card.deal_id, expectedVersion: card.contract_version" in brand_agreement_route
assert "expectedOwnerID: listOwnerID" in brand_agreement_route
creator_completion_start = view.index("case .creatorCompletionDispute(let dealID, let notificationID):")
creator_completion_route = view[creator_completion_start:view.index(
    "case .brandCompletionDispute(let dealID, let workspaceID, let notificationID):",
    creator_completion_start
)]
assert "role: .creator" in creator_completion_route
assert "CreatorDealWorkspaceView(dealID: dealID, initialSection: .completionReview)" in creator_completion_route
brand_completion_start = view.index("case .brandCompletionDispute(let dealID, let workspaceID, let notificationID):")
brand_completion_route = view[brand_completion_start:view.index(
    "case .creatorCompletionApproved(let target):", brand_completion_start
)]
assert "role: .brand" in brand_completion_route
assert "NotificationBrandDealWorkspaceDestination(" in brand_completion_route
assert "dealID: dealID, workspaceID: workspaceID" in brand_completion_route
for route in (creator_completion_route, brand_completion_route):
    assert "completionReviewDestination(dealID: dealID, notificationID: notificationID" in route
    assert "dealCompletionDestination(" not in route
completion_destination = declaration(view, "private func completionReviewDestination<DealDestination: View>(")
assert "if DealCompletionDisputeAvailability.participantReady, let listOwnerID" in completion_destination
assert "dealID: dealID, role: role, stage: nil," in completion_destination
assert "expectedOwnerID: listOwnerID, notificationID: notificationID" in completion_destination
assert 'Text("Completion review is unavailable in this build.")' in completion_destination
assert "if role == .creator || !CosignBackend.isProduction" in completion_destination
start = view.index("case .brandCompletion(let dealID, let workspaceID):")
direction = view[start:view.index("case .creatorCompletionDispute(", start)]
production, preview_branch = direction.split("else if !CosignBackend.isProduction", 1)
assert "if DealCompletionDisputeAvailability.participantReady, let listOwnerID" in production
assert "dealCompletionDestination(dealID: dealID, workspaceID: workspaceID, ownerID: listOwnerID)" in production
assert "DealPaymentStatusView(" not in production and "DealPaymentStatusView(" in preview_branch
start = view.index("case .creatorCompletionApproved(let target):")
direction = view[start:view.index("case .creatorContractReview(", start)]
exact, preview_branch = direction.split("else if !CosignBackend.isProduction", 1)
assert "if let listOwnerID, CosignBackend.dealCompletionEnabled || CosignBackend.dealPaymentRecordsEnabled" in exact
assert "CreatorCompletionApprovalNoticeDetail(target: target, ownerID: listOwnerID)" in exact
assert "NotificationDealConversationDestination(" not in exact
assert "NotificationDealConversationDestination(dealID: target.dealID, role: .creator)" in preview_branch
release_completion = declaration(view, "private func dealCompletionDestination(")
assert "DealCompletionWorkspaceView(dealID: dealID, workspaceID: workspaceID, expectedOwnerID: ownerID)" in release_completion
assert "DealPaymentStatusView" not in release_completion
open_notice = declaration(view, "@MainActor private func open(_ row: InAppNotificationRow) async {")
assert open_notice.index("let target = openTarget(for: row)") < open_notice.index(
    "InAppNotificationsService.markRead("
)
assert "if feedReadInProgress && row.read_at == nil {" in open_notice
queue_branch_start = open_notice.index("if feedReadInProgress && row.read_at == nil {")
queue_branch_end = open_notice.index("openingID = row.id", queue_branch_start)
queue_branch = open_notice[queue_branch_start:queue_branch_end]
assert "queuedOpen = .init(notificationID: row.id, ownerID: ownerID, target: target)" in queue_branch
assert "return" in queue_branch and "markRead(" not in queue_branch, \
    "An unread row tapped during a snapshot must queue its exact target before any read mutation."
assert open_notice.index("guard isCurrentListRequest(request, ownerID: ownerID)") < queue_branch_start
read_mark_start = open_notice.index("if row.read_at == nil {", queue_branch_end)
assert "if row.read_at == nil" in open_notice[read_mark_start:], \
    "Already-read rows navigate after owner validation without issuing another read write."

queued_resume = declaration(view, "@MainActor private func resumeQueuedOpen() async {")
assert queued_resume.index("queuedOpen = nil") < queued_resume.index("isCurrentListRequest(") < \
       queued_resume.index("pending.resolve(") < queued_resume.index("await open(row)")
assert "scenePhase == .active" in queued_resume and "selected == nil" in queued_resume
assert "queuedOpenUnavailable = true" in queued_resume

snapshot_refresh = declaration(view, "@MainActor private func refresh() async {")
assert snapshot_refresh.index("rows = result.notifications") < snapshot_refresh.index("await resumeQueuedOpen()"), \
    "Drain an unread queued open against the completed refreshed list."
snapshot_catch = snapshot_refresh[snapshot_refresh.index("        } catch {"):]
assert "if queuedOpen != nil {\n                queuedOpen = nil\n                queuedOpenUnavailable = !Task.isCancelled\n            }" in snapshot_catch, \
    "A failed refreshed snapshot must clear the queued action with recoverable feedback."

page_load = declaration(view, "@MainActor private func loadMore() async {")
assert page_load.index("rows += page.notifications") < page_load.index("await resumeQueuedOpen()")
assert page_load.index("loadingMore = false") < page_load.index("await resumeQueuedOpen()")

clear_state = declaration(view, "@MainActor private func clearAccountScopedState()")
assert "queuedOpen = nil" in clear_state and "queuedOpenUnavailable = false" in clear_state
assert ".onDisappear {\n            queuedOpen = nil\n            queuedOpenUnavailable = false" in view
auth_watch = declaration(view[feed_start:], "@MainActor private func watchAuthChanges() async {")
assert "generation += 1" in auth_watch and "clearAccountScopedState()" in auth_watch

assert "isOpeningNotification: notificationOpenInProgress" in declaration(
    view, "@MainActor private func markVisibleNotificationsRead() async {"
)
assert "!notificationOpenInProgress" in declaration(
    view, "@MainActor private func markReadWithoutOpening(for row: InAppNotificationRow) async {"
)
assert "!notificationOpenInProgress" in page_load
for marker in (
    "@MainActor private func refreshAfterRealtimeInvalidation() async {",
    "@MainActor private func flushPendingRealtimeRefresh() async {",
):
    assert "isOpeningNotification: notificationOpenInProgress || initialPushLookupInProgress" in declaration(view, marker)
realtime_invalidation = declaration(view, "@MainActor private func refreshAfterRealtimeInvalidation() async {")
assert realtime_invalidation.index("realtimeRefreshPending = true") < realtime_invalidation.index("return") < \
       realtime_invalidation.index("await refresh()"), \
    "A Realtime invalidation during an open must queue a refresh without interrupting the pending action."
pending_refresh = declaration(view, "@MainActor private func flushPendingRealtimeRefresh() async {")
assert pending_refresh.index("realtimeRefreshPending = false") < pending_refresh.index("await refresh()")

push_notice = declaration(view, "@MainActor private func openLocatedPushNotification(")
assert push_notice.index("guard openTarget(for: row) != nil") < push_notice.index("await open(row)")
brand_review_notice = declaration(view, "private struct BrandDeliverableNotificationDestination:")
notification_destination = declaration(view, "private func destination(for target:")
creator_deliverable = notification_destination.split("case .creatorDeliverable(let notice):", 1)[1].split("case .creatorRoom", 1)[0]
assert creator_deliverable.index("if let listOwnerID") < creator_deliverable.index("DealDeliverablesView(")
assert "dealID: notice.dealID, role: .creator, standalone: true" in creator_deliverable
assert "initialDeliverableID: notice.deliverableID, expectedOwnerID: listOwnerID" in creator_deliverable
assert "creatorReviewNotice: notice" in creator_deliverable
assert ".id(notice.notificationID)" in creator_deliverable
brand_deliverable = notification_destination.split("case .brandDeliverable(let notice):", 1)[1].split("case .brandCampaignPostLink", 1)[0]
assert brand_deliverable.index("if let listOwnerID") < brand_deliverable.index(
    "BrandDeliverableNotificationDestination(target: notice, ownerID: listOwnerID)"
)
brand_deliverables_view = declaration(brand_review_notice, "private var deliverables: some View")
assert "dealID: target.dealID, role: .brand, standalone: true" in brand_deliverables_view
assert "initialDeliverableID: target.deliverableID, expectedOwnerID: ownerID" in brand_deliverables_view
assert 'if currentNotificationOwnerID() != ownerID' in brand_review_notice
assert 'case .authorized:\n                    deliverables' in brand_review_notice and \
       ') { _ in deliverables }' in brand_review_notice, "Both the exact and older-backend Brand routes must use the pinned panel."
assert "canOpenBrandDeliverableNotice(" in brand_review_notice
assert 'where error.code == "PGRST202"' in brand_review_notice
assert "request == requestID, currentNotificationOwnerID() == ownerID" in brand_review_notice
brand_review_resolver = declaration(
    brand_review_notice, "@MainActor private func resolveAccess(request: UUID) async"
)
assert brand_review_resolver.index(
    "guard !Task.isCancelled, request == requestID, currentNotificationOwnerID() == ownerID else { return }"
) < \
       brand_review_resolver.index("canOpenBrandDeliverableNotice(")
assert "result = authorized ? .authorized : .unavailable" in brand_review_resolver, \
    "A denied access receipt must stay unavailable rather than use the old backend route."
assert 'catch let error as PostgrestError where error.code == "PGRST202" && !CosignBackend.isProduction' in brand_review_resolver
assert "result = .olderBackend" in brand_review_resolver
assert "catch {\n            result = .unavailable\n        }" in brand_review_resolver, \
    "Network and non-compatibility failures must not use the old backend route."
assert brand_review_resolver.index(
    "guard !Task.isCancelled, request == requestID, currentNotificationOwnerID() == ownerID else { return }"
) < brand_review_resolver.index("resolution = result"), \
    "A changed owner or request must not apply the compatibility fallback."
brand_review_owner_watch = declaration(
    brand_review_notice, "@MainActor private func watchOwner() async"
)
assert "if session?.user.id != ownerID" in brand_review_owner_watch and \
       "resolution = .unavailable" in brand_review_owner_watch

schema = (view_path.parents[3] / "supabase/migrations/20260925193000_in_app_message_notifications.sql").read_text()
assert "alter table public.in_app_notifications enable row level security" in schema
assert "revoke all on public.in_app_notifications from public, anon, authenticated" in schema
realtime_schema = (view_path.parents[3] / "supabase/migrations/20261021000200_in_app_notification_realtime_broadcast.sql").read_text()
assert "cosign_notification_broadcast_owner" in realtime_schema
assert "cosign_notification_broadcast_owner_guard" in realtime_schema
assert "'notifications_changed'" in realtime_schema
assert "'{}'::jsonb" in realtime_schema
assert "owner-scoped Broadcast invalidation" in service
contract_notification_schema = (
    view_path.parents[3]
    / "supabase/migrations/20261111000100_creator_contract_signed_brand_notification.sql"
).read_text()
for required in (
    "new.event_type <> 'creator_signed'",
    "'creator_contract_signed', 'contract'",
    "'/brand/contracts?workspace=' || v_deal.brand_workspace_id::text",
    "|| '&deal=' || v_deal.id::text",
    "membership.workspace_id = v_deal.brand_workspace_id",
    "membership.revoked_at is null",
):
    assert required in contract_notification_schema, \
        f"Missing signed-contract notification producer behavior: {required}"

print("Notification feed and server-contract checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/in-app-notifications/InAppNotificationRequestPolicyTests.swift" \
    -o "$test_dir/in-app-notification-request-tests"
"$test_dir/in-app-notification-request-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$routing_source" \
    "$repo_root/ios/Cosign/Tests/InAppNotificationRoutingTests.swift" \
    -o "$test_dir/in-app-notification-routing-tests"
"$test_dir/in-app-notification-routing-tests"
sh "$repo_root/ios/tests/creator-completion-approval-notice/run.sh"
