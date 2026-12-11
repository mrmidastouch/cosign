#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-post-link.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift"
performance_source="$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift"
deals_source="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$source"
"$swift_compiler" -parse "$performance_source"

python3 - "$source" "$repo_root/ios/tests/campaign-post-link-recovery/CampaignPostLinkReconciliationTests.swift" "$test_dir/extracted.swift" "$performance_source" "$deals_source" <<'PY'
from pathlib import Path
import sys

source_path, test_path, output_path, performance_path, deals_path = map(Path, sys.argv[1:])
source = source_path.read_text()
performance = performance_path.read_text()
deals = deals_path.read_text()

calendar_view_start = source.index("struct CreatorCampaignCalendarView: View {")
deadline_row_start = source.index("private func deadlineRow(_ item: CreatorCampaignDeadline)", calendar_view_start)
calendar_view = source[calendar_view_start:deadline_row_start]
deadline_row_end = source.index("\n    private func ", deadline_row_start + 1)
deadline_row = source[deadline_row_start:deadline_row_end]
if "@Environment(\\.dynamicTypeSize) private var dynamicTypeSize" not in calendar_view:
    raise AssertionError("The calendar deadline tile must read the active Dynamic Type size")
if ".frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 64 : 48)" not in deadline_row or \
   deadline_row.count(".lineLimit(1)") < 2 or \
   deadline_row.count(".fixedSize(horizontal: true, vertical: false)") < 3:
    raise AssertionError("The deadline tile must keep month/day on one line and grow to their Dynamic Type width")

def declaration(marker: str) -> str:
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

policies = "\n\n".join((
    declaration("enum CreatorCampaignPostRefreshPolicy {"),
    declaration("enum CreatorCampaignPostAccessPolicy {"),
    declaration("enum CreatorCampaignPostLinkReconciliationPolicy {"),
    declaration("enum CreatorCampaignPostLinkAvailabilityPolicy {"),
    declaration("enum CreatorCampaignPostTimestampPolicy {"),
    declaration("enum CreatorCampaignCalendarError: Error, Equatable {"),
    declaration("enum InstagramCampaignPostSyncFailurePolicy {"),
    declaration("extension CreatorCampaignCalendarError {"),
    declaration("enum CreatorCampaignPostPlatform {"),
    declaration("struct BrandDealCreatorPostLink: Decodable"),
    declaration("struct BrandDealCampaignPostNoticeTarget: Decodable"),
))
deal_timestamp_rules = deals[deals.index("enum CreatorDealPageRules {"):]
deal_timestamp_rules = deal_timestamp_rules[:deal_timestamp_rules.index("\n}\n") + 2]
notified_post = declaration("static func notifiedPost(")
scoped_lookup = notified_post.index('.rpc("get_my_scoped_brand_campaign_post_notice_target"')
preview_fallback = notified_post.index('where error.code == "PGRST202" && !CosignBackend.isProduction')
legacy_lookup = notified_post.index('.rpc("get_my_brand_campaign_post_notice_target"')
provider_lookup = notified_post.index('switch target.platform')
assert scoped_lookup < preview_fallback < legacy_lookup < provider_lookup
assert 'p_notification_id: notificationID, p_deal_id: dealID, p_workspace_id: workspaceID' in notified_post[scoped_lookup:preview_fallback]
assert 'p_notification_id: notificationID, p_deal_id: dealID, p_workspace_id: nil' in notified_post[legacy_lookup:provider_lookup]
assert 'authClient.auth.currentSession?.user.id == expectedUserID' in notified_post[:scoped_lookup]
assert 'authClient.auth.currentSession?.user.id == expectedUserID' in notified_post[preview_fallback:legacy_lookup]
assert 'guard let target = targets.first else { return nil }' in notified_post[legacy_lookup:provider_lookup]
assert 'guard targets.count <= 1' in notified_post[legacy_lookup:provider_lookup]
assert 'guard target.isValid' in notified_post[legacy_lookup:provider_lookup]
assert '.eq("provider_content_id", value: target.provider_content_id)' in notified_post[provider_lookup:]
assert 'guard posts.count <= 1, posts.allSatisfy({ target.matches($0, dealID: dealID) })' in notified_post[provider_lookup:]
assert notified_post.count('authClient.auth.currentSession?.user.id == expectedUserID') == 4
assert notified_post.count('try Task.checkCancellation()') == 3
assert 'static func list(' not in notified_post
notification_service = "\n\n".join((
    declaration("private struct BrandDealCreatorPostLinksParameters: Encodable"),
    declaration("private struct BrandDealCampaignPostNoticeParameters: Encodable"),
    "enum BrandDealCreatorPostLinksService {\n" + notified_post + "\n}",
))
output_path.write_text("\n\n".join((
    "import Foundation", deal_timestamp_rules, policies, notification_service, test_path.read_text(),
)))

candidate = declaration("private struct CreatorCampaignPostCandidate: Decodable, Identifiable {")
if "CreatorCampaignPostTimestampPolicy.hasValidLastSuccessTimestamp(last_success_at)" not in candidate:
    raise AssertionError("Candidate reads must reject malformed last-success timestamps")
if "isLinked || canLinkFromCurrentFeed" not in candidate:
    raise AssertionError("Saved linked historical copies remain valid while unlinked posts require current scope/feed membership")
if "CreatorCampaignPostTimestampPolicy.shouldDisplayLastSuccessTimestamp(" not in source:
    raise AssertionError("Future local dates must not be rendered as a last-success label")

access_policy = declaration("enum CreatorCampaignPostAccessPolicy {")
if "static let visibleReadInterval: Duration = .seconds(15)" not in access_policy or \
   'errorCode == "42501" && errorMessage == "campaign_post_tracking_unavailable"' not in access_policy:
    raise AssertionError("Visible access checks must be timed and only the named 42501 denial clears private rows")
if "canCheckSavedLink && !needsFreshAccess && !accessDenied && !loading && !failed" not in source:
    raise AssertionError("Candidate write actions must be disabled while access freshness is unresolved")

watch_visible = declaration("@MainActor private func watchVisibleCandidateStatus() async {")
poll_loop = watch_visible[watch_visible.index("while !Task.isCancelled"):]
if "scenePhase == .active" not in watch_visible or \
   "Task.sleep(for: CreatorCampaignPostAccessPolicy.visibleReadInterval)" not in watch_visible or \
   "await reload(preserveMessage: true)" not in poll_loop or \
   "await refreshStaleSelectedAccountIfNeeded()" in poll_loop:
    raise AssertionError("Foreground polling must recheck candidates read-only every 15 seconds")
if "if !attemptedOpeningSync" not in watch_visible or \
   "attemptedOpeningSync = true" not in watch_visible or \
   "await refreshStaleSelectedAccountIfNeeded()" not in watch_visible:
    raise AssertionError("Only first opening may retain the once-per-sheet stale-feed sync")
hide_background = declaration("@MainActor private func hideCandidatesForBackground() {")
if "reloadRequestID = UUID()" not in hide_background or "rows = []" not in hide_background or \
   "needsFreshAccess = true" not in hide_background or "pendingLink = nil" in hide_background:
    raise AssertionError("Backgrounding must hide stale rows and fence reads without deleting the local saved link")

current_candidate_read = declaration("private func isCurrentCandidateRead(_ request: UUID, ownerID: UUID?) -> Bool {")
if "reloadRequestID == request" not in current_candidate_read or \
   "scenePhase != .background" not in current_candidate_read or \
   "isCurrentSession" not in current_candidate_read:
    raise AssertionError("Candidate read results must be fenced by request, lifecycle, and the initiating sign-in")

tracking_sheet = declaration("struct CreatorCampaignPostTrackingSheet: View {")
assert 'let route = CreatorCampaignPostTrackingRoute(' in calendar_view
assert 'dealID: item.deal_id, platform: item.post_tracking_platform ?? "tiktok", session: session' in calendar_view
assert 'visibleSession == session, visibleDeadlines.contains(where: route.matches)' in calendar_view
assert 'trackingRoute = route' in calendar_view
assert 'route: route, appearance: appearance, refreshOnOpen: true' in calendar_view
assert 'EmailAuthService.activeRecoveryIdentity == route.session' in calendar_view
assert 'private var expectedOwnerID: UUID { route.ownerID }' in tracking_sheet
assert 'private var isCurrentSession: Bool { EmailAuthService.activeRecoveryIdentity == route.session }' in tracking_sheet
assert 'scenePhase != .background && ownerID == expectedOwnerID && isCurrentSession' in tracking_sheet
assert 'if !attemptedOpeningSync, refreshOnOpen,' in watch_visible
assert watch_visible.index('if await checkSavedTikTokSetup() { attemptedOpeningSync = true }') < watch_visible.index('await refreshStaleSelectedAccountIfNeeded()')
tik_tok_recovery = declaration('@MainActor private func checkSavedTikTokSetup() async -> Bool {')
assert 'canUseCandidates' in tik_tok_recovery and 'Set(rows.map(\\.connection_id))' in tik_tok_recovery
assert 'scope: .campaign(route.dealID), expectedOwnerID: ownerID, allowedTargetIDs: selectedIDs' in tik_tok_recovery
assert 'EmailAuthService.activeRecoveryIdentity == identity' in tik_tok_recovery
assert 'rows.contains(where: { $0.connection_id == connectionID && $0.has_video_list_scope })' in tik_tok_recovery
assert 'await refresh(' not in tik_tok_recovery and 'connectForPerformance(' not in tik_tok_recovery
workspace_view = source_path.with_name('CreatorDealWorkspaceView.swift').read_text()
workspace_model = source_path.with_name('CreatorDealWorkspaceService.swift').read_text()
platform_policy = workspace_model.split('var campaignPostTrackingPlatform: String? {', 1)[1].split('\n    }', 1)[0]
for evidence in ('campaign_type == .ugc', '.signedPreStart', '.inProgress', '.creatorMarkedComplete', '.brandDispute',
                 'creator_account_setup == "existing_account"', '"creator posts to an existing account"',
                 'CreatorCampaignPostPlatform.supported.contains(platform)'):
    assert evidence in platform_policy
assert 'due_at' not in platform_policy
assert 'dealID: workspace.deal_id, platform: platform, session: session' in workspace_view
assert 'route.dealID == dealID && route.ownerID == currentActorID' in workspace_view
assert 'EmailAuthService.activeRecoveryIdentity == route.session' in workspace_view
assert 'CreatorCampaignPostTrackingSheet(route: route, appearance: .system, refreshOnOpen: false)' in workspace_view
sheet_auth = tracking_sheet[tracking_sheet.index('private func watchAuthChanges()'):]
assert 'guard !isCurrentSession else { continue }' in sheet_auth
assert 'closeForAuthChange()' in sheet_auth and 'await reload()' not in sheet_auth
assert all(step in sheet_auth for step in ('operationID = UUID()', 'hideCandidatesForBackground()', 'pendingLink = nil',
                                          'youtubeChannelSelection = nil', 'dismiss()'))

for provider, invocation in (
    ("Instagram", 'NativeInstagramConnectionService.connect(expectedOwnerID: ownerID)'),
    ("TikTok", 'targetConnectionID: connectionID, campaignDealID: route.dealID, expectedOwnerID: ownerID'),
    ("YouTube", 'forCampaignDealID: route.dealID, expectedOwnerID: ownerID'),
):
    assert invocation in tracking_sheet
    service = source_path.with_name(f'Native{provider}ConnectionService.swift').read_text()
    start = service.index('var attempt: NativeInstagramConnectionAttempt?' if provider == 'Instagram' else
                          'let start: NativeTikTokStartResponse' if provider == 'TikTok' else 'let start: NativeYouTubeStartResponse')
    active_owner_check = 'authClient.auth.currentSession?.user.id == expectedOwnerID'
    assert active_owner_check in service[:start]

reload = declaration("@MainActor private func reload(preserveMessage: Bool = false) async {")
scope_check = reload.index('guard EmailAuthService.recoveryIdentity(session) == route.session, isCurrentSession')
assert scope_check < reload.index('CreatorCampaignPostLinkAttemptStore.load(') < reload.index('CreatorCampaignPostTrackingService.list(')
if "CreatorCampaignPostTrackingService.list(" not in reload or \
   "CreatorCampaignPostTrackingService.receipt(" not in reload or \
   "CreatorCampaignPostTrackingService.refresh(" in reload or \
   "CreatorCampaignPostTrackingService.link(" in reload:
    raise AssertionError("Passive candidate reload may list and check an exact saved receipt, never sync or link")
denial_start = reload.index("if CreatorCampaignPostAccessPolicy.isDenied(")
denial_end = reload.index("} else {", denial_start)
denial_branch = reload[denial_start:denial_end]
if "errorMessage: serverError?.message" not in denial_branch or \
   "rows = []" not in denial_branch or "accessDenied = true" not in denial_branch or \
   "needsFreshAccess = true" not in denial_branch or "pendingLink = nil" in denial_branch:
    raise AssertionError("A confirmed campaign access denial clears cached rows but retains the exact local retry")
transient_branch = reload[denial_end:reload.index("if busyContentID == nil", denial_end)]
if "failed = true" not in transient_branch or "rows = []" in transient_branch:
    raise AssertionError("Transient candidate-list failure retains safe rows while the write gate closes")
assert 'return' not in transient_branch and reload.index('CreatorCampaignPostTrackingService.receipt(') > denial_end, \
    'Recovery must read the saved receipt after a failed or denied candidates read.'

provider_refresh = declaration("static func refresh(\n        dealID: UUID,")
if "catch let FunctionsError.httpError(_, data)" not in provider_refresh:
    raise AssertionError("Instagram post sync must decode typed provider failures")
if "InstagramCampaignPostSyncFailurePolicy.calendarError(for: failure?.error ?? \"\")" not in provider_refresh:
    raise AssertionError("Instagram provider failures must map to explicit retry/reconnect states")
if "calendarError.userMessage(platform: platform, platformName: platformName)" not in source:
    raise AssertionError("Post sync errors must use platform-specific recovery copy")

recovery = source[source.index("@MainActor private func link("):]
recovery = recovery[:recovery.index("@MainActor private func watchAuthChanges()")]
if "await reload()" not in recovery or "readbackContentID: $0.provider_content_id" not in recovery:
    raise AssertionError("Post-link error recovery must refresh and inspect the exact post")
if "operationID == request && self.ownerID == ownerID && pendingLink == attempt" not in recovery or \
   "attempt.dealID == route.dealID && attempt.platform == platform" not in recovery or \
   "&& canCheckSavedLink" not in recovery:
    raise AssertionError("Post-link reconciliation must remain session/operation scoped")
if recovery.index("CreatorCampaignPostLinkAttemptStore.save(") > recovery.index("await performLink(") or \
   "p_request_id: attempt.requestID" not in source:
    raise AssertionError("Persist the exact request before sending and reuse it on every retry")
reload = declaration("@MainActor private func reload(preserveMessage: Bool = false) async {")
if "CreatorCampaignPostLinkAttemptStore.load(" not in reload or \
   "CreatorCampaignPostTrackingService.receipt(" not in reload or \
   "CreatorCampaignPostTrackingService.link(" in reload:
    raise AssertionError("Reopening a pending link must recover it through reads alone")
for marker in ("@MainActor private func refresh(_ connectionID:",
               "@MainActor private func enablePostAccess(connectionID:"):
    operation = declaration(marker)
    if "!isPostOperationActive" not in operation.split("do {", 1)[0] or \
       "operationID = request" not in operation:
        raise AssertionError("Sync and reconnect must not supersede an active post link")
refresh_view = declaration("@MainActor private func refresh(_ connectionID:")
before_reload, after_reload = refresh_view.split("await reload()", 1)
assert "isCurrentSession, !Task.isCancelled" in before_reload[before_reload.index("CreatorCampaignPostTrackingService.refresh("):]
assert "isCurrentSession, !Task.isCancelled" in after_reload[:after_reload.index("if !automatically")]
if "YouTube post matching is off in this build. No post link was saved." not in source:
    raise AssertionError("A disabled YouTube post-matching attempt must explain that no link was saved")
if "YouTube post matching is off in this build. Previously saved campaign links remain visible, but new links can’t be created yet." not in source:
    raise AssertionError("The campaign calendar must describe the YouTube build gate and preserve saved links")
if "separate Google API and OAuth setup is complete" in source:
    raise AssertionError("YouTube campaign UI must not claim the configured API/OAuth setup is incomplete")
if "YouTube access isn’t available until Google sign-in setup is complete." in source:
    raise AssertionError("YouTube analytics authorization must not be confused with Cosign Google sign-in")
for stale_message in (
    "Refresh is unavailable until YouTube OAuth setup is complete.",
    "YouTube refresh is pending OAuth setup.",
    "YouTube analytics refresh is unavailable until OAuth setup is complete.",
):
    if stale_message in performance:
        raise AssertionError("YouTube analytics UI must describe the disabled build gate, not missing OAuth setup")
if "YouTube analytics refresh is off in this build. No new report was requested." not in performance:
    raise AssertionError("A disabled YouTube refresh attempt must clearly state that no report was requested")

post_row = declaration("private func postRow(_ post: CreatorCampaignPostCandidate) -> some View {")
account_section = declaration("private func accountSection(name: String, items: [CreatorCampaignPostCandidate]) -> some View {")
account_header = declaration("@ViewBuilder private func accountHeader(name: String, status: String) -> some View {")
post_heading = declaration("@ViewBuilder private func postHeading(_ post: CreatorCampaignPostCandidate) -> some View {")
post_metadata = declaration("@ViewBuilder private func postSupplementaryMetadata(_ post: CreatorCampaignPostCandidate) -> some View {")
linked_status = declaration("private func linkedPostStatus(_ post: CreatorCampaignPostCandidate) -> some View {")
if "if canCreatePostLinks {" not in post_row or "Text(permissionMessage)" not in post_row:
    raise AssertionError("Disabled YouTube post matching must hide link actions while preserving explanation")
if '.frame(minHeight: 44, alignment: .leading)' not in post_row or \
   '.contentShape(Rectangle())' not in post_row:
    raise AssertionError("Link post to campaign must expose a reliable 44pt target")
if "accountHeader(" not in account_section or 'status: first.has_video_list_scope ? "\\(platformName) posts" : "Access needed"' not in account_section:
    raise AssertionError("The provider account header must preserve its current access-state copy")
if "if dynamicTypeSize.isAccessibilitySize" not in account_header or \
   "VStack(alignment: .leading, spacing: 4)" not in account_header or \
   "HStack(alignment: .firstTextBaseline)" not in account_header or \
   "Text(name)" not in account_header or "Text(status)" not in account_header:
    raise AssertionError("Provider account identity and access status must stack only at accessibility sizes")
if "postHeading(post)" not in post_row or "Task { await link(post, contentID: contentID) }" not in post_row:
    raise AssertionError("Post-row layout must preserve the existing link action")
if "if dynamicTypeSize.isAccessibilitySize" not in post_heading or \
   "VStack(alignment: .leading, spacing: 4)" not in post_heading or \
   "HStack(alignment: .top, spacing: 10)" not in post_heading or \
   "Text(post.displayTitle)" not in post_heading or \
   "postSupplementaryMetadata(post)" not in post_heading or \
   "linkedPostStatus(post)" not in post_heading:
    raise AssertionError("Post title and Linked/Late status must stack only at accessibility sizes")
if 'post.is_late ? "Late" : "Linked"' not in linked_status:
    raise AssertionError("The stacked post status must preserve Late/Linked state copy")
refresh_button = declaration("private func refreshButton(_ connectionID: UUID) -> some View {")
if '.frame(minHeight: 44)' not in refresh_button or '.contentShape(Rectangle())' not in refresh_button:
    raise AssertionError("Refresh post sync must expose a reliable 44pt target")
open_post_start = post_metadata.index('Link("Open post on ')
open_post_end = post_metadata.index('if post.isLinked && !post.has_video_list_scope', open_post_start)
open_post_link = post_metadata[open_post_start:open_post_end]
if '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' not in open_post_link or \
   '.contentShape(Rectangle())' not in open_post_link:
    raise AssertionError("Open post links must expose a full-width 44pt target")
calendar_retry_start = source.index(
    'if failed {\n                            HStack(alignment: .firstTextBaseline, spacing: 8) {'
)
calendar_retry_end = source.index('if visibleSession != nil, nextCursor != nil', calendar_retry_start)
calendar_retry_row = source[calendar_retry_start:calendar_retry_end]
if '.frame(minWidth: 44, minHeight: 44)' not in calendar_retry_row or \
   '.accessibilityLabel("Retry calendar refresh")' not in calendar_retry_row:
    raise AssertionError("The inline calendar refresh retry must have an explicit accessible hit target")
link_action = source[source.index("@MainActor private func link(_ post: CreatorCampaignPostCandidate") :]
link_action = link_action[:link_action.index("@MainActor private func watchAuthChanges()")]
if "guard canCreatePostLinks else {" not in link_action:
    raise AssertionError("The post-link action must fail closed when YouTube matching is disabled")
new_link = declaration("@MainActor private func link(_ post: CreatorCampaignPostCandidate, contentID: String) async {")
if "canUseCandidates" not in new_link or \
   "rows.contains(where: { attempt.matches($0) && $0.canLinkFromCurrentFeed })" not in new_link or \
   "isCurrentSession" not in new_link:
    raise AssertionError("New links require the active owner and exact current unlinked candidate in the latest feed")
perform_link = declaration("@MainActor private func performLink(")
can_retry = declaration("private func canRetryLink(_ attempt: CreatorCampaignPostLinkAttempt) -> Bool {")
assert 'canCreatePostLinks && canUseCandidates && rows.contains { attempt.matches($0) && $0.canLinkFromCurrentFeed }' in can_retry
receipt_read = perform_link.index('try await CreatorCampaignPostTrackingService.receipt(')
assert receipt_read < perform_link.index('guard canRetryLink(attempt) else') < perform_link.index('try await CreatorCampaignPostTrackingService.link('), \
    'Retry must check the exact receipt and current eligible candidate before replay.'
check_saved = declaration('@MainActor private func checkSavedLink(')
assert 'CreatorCampaignPostTrackingService.receipt(' in check_saved and 'requireEndpoint: true' in check_saved
assert 'CreatorCampaignPostTrackingService.link(' not in check_saved and 'CreatorCampaignPostTrackingService.refresh(' not in check_saved
assert 'if canCheckSavedLink, let pendingLink, let ownerID' in tracking_sheet
assert 'Button("Check saved link")' in tracking_sheet and 'await checkSavedLink(pendingLink, ownerID: ownerID)' in tracking_sheet
assert 'Button("Retry linking post")' in tracking_sheet and 'if canRetryLink(pendingLink)' in tracking_sheet
discard = declaration("@MainActor private func discardSavedLink(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) async {")
if "requireEndpoint: true" not in discard or \
   discard.index("CreatorCampaignPostTrackingService.receipt(") > discard.index("await reload()") or \
   "isCurrentLink(attempt, ownerID: ownerID, request: request), canUseCandidates" not in discard or \
   "else {\n                clearSavedLink(attempt, ownerID: ownerID)" not in discard:
    raise AssertionError("Discard must require exact receipt absence, current-owner candidate reread, and current operation")
if "message = \"Cosign couldn’t verify the saved link. Check it again before discarding the retry.\"" not in discard or \
   "CreatorCampaignPostLinkAttemptStore.clear" in discard:
    raise AssertionError("A failed exact lookup must retain the retry; only the validated clear helper may delete it")
receipt_service = declaration("static func receipt(\n        for attempt: CreatorCampaignPostLinkAttempt, expectedSession: EmailRecoverySessionPolicy.Identity")
if "error.code == \"PGRST202\" && !requireEndpoint" not in receipt_service:
    raise AssertionError("Discard must fail closed if the exact receipt endpoint is unavailable")
if 'Button("Discard saved retry")' not in source or \
   'Task { await discardSavedLink(pendingLink, ownerID: ownerID) }' not in source or \
   '.disabled(!canUseCandidates)' not in source:
    raise AssertionError("Discard remains available only as an explicit owner- and freshness-gated action")
assert "dealID: route.dealID" in refresh_view
normalized_refresh = " ".join(provider_refresh.split())
for parameters in ("YouTubeCampaignPostRefreshParameters", "CreatorInstagramPostRefreshParameters"):
    assert f"{parameters}( deal_id: dealID, connection_id: connectionID )" in normalized_refresh
assert provider_refresh.count("withPinnedClient(expectedSession: expectedSession)") == 2

tracking_service = source[source.index("private enum CreatorCampaignPostTrackingService {") :]
tracking_service = tracking_service[:tracking_service.index("private struct YouTubeCampaignPostRefreshParameters")]
for method_name, downstream_marker in (
    ("static func link(", "withPinnedClient(expectedSession: expectedSession)"),
    ("static func refresh(", "withPinnedClient(expectedSession: expectedSession)"),
):
    method_start = tracking_service.index(method_name)
    method_end = tracking_service.find("\n    static func ", method_start + len(method_name))
    method_source = tracking_service[method_start:method_end if method_end >= 0 else len(tracking_service)]
    gate = "CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks("
    if gate not in method_source:
        raise AssertionError(f"YouTube {method_name.removeprefix('static func ').split('(')[0]} service must enforce the build gate")
    if method_source.index(gate) > method_source.index(downstream_marker):
        raise AssertionError("YouTube service gate must run before auth/RPC/provider work")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -parse-as-library \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/extracted.swift" \
    -o "$test_dir/campaign-post-link-reconciliation-tests"
"$test_dir/campaign-post-link-reconciliation-tests"

python3 "$repo_root/ios/tests/campaign-post-link-recovery/prepare-session-fixture.py" "$test_dir/session.swift"
"$swift_compiler" \
    -swift-version 6 \
    -parse-as-library \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/session.swift" \
    -o "$test_dir/campaign-post-link-session-tests"
"$test_dir/campaign-post-link-session-tests"
sh "$repo_root/ios/tests/creator-calendar-refresh/run.sh"
