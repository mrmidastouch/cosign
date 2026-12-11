#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
community_source="$repo_root/ios/Cosign/Sources/CreatorCommunityView.swift"
circles_source="$repo_root/ios/Cosign/Sources/CreatorCirclesPanel.swift"
friends_service="$repo_root/ios/Cosign/Sources/CreatorFriendsService.swift"
circles_service="$repo_root/ios/Cosign/Sources/CreatorCirclesService.swift"
role_desk_source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
visibility_fixture="$repo_root/ios/tests/creator-community-circles/CircleVisibilityRefreshTests.swift"
channel_limit_migration="$repo_root/supabase/migrations/20261102000100_creator_circle_five_active_channel_limit.sql"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-community-circles.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

"$swift_compiler" -parse "$community_source" "$circles_source" "$friends_service" "$circles_service" "$role_desk_source"

python3 - "$community_source" "$circles_source" "$friends_service" "$circles_service" "$role_desk_source" "$channel_limit_migration" "$test_dir/AccountScopePolicyTests.swift" "$visibility_fixture" "$test_dir/CircleVisibilityRefreshTests.swift" <<'PY'
from pathlib import Path
import re
import sys

community_path, circles_path, friends_service_path, circles_service_path, role_desk_path, channel_limit_path = map(Path, sys.argv[1:7])
community = community_path.read_text()
circles = circles_path.read_text()
friends_service = friends_service_path.read_text()
circles_service = circles_service_path.read_text()
role_desk = role_desk_path.read_text()
channel_limit_sql = channel_limit_path.read_text()

def declaration(source, start):
    first = source.index(start)
    open_brace = source.index('{', first)
    depth = 0
    for index in range(open_brace, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[first:index + 1]
    raise AssertionError(f'Unclosed declaration: {start}')

def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first)]

community_route = section(
    role_desk,
    "case .community:\n            screenWithNavigationDock(CreatorCommunityView(",
    "case .deals:\n            screenWithNavigationDock(CreatorDealsView(",
)
assert "coversTopScrollContent: true" in community_route, \
    "Community's scrolling friend/Circle content must be masked beneath the pinned workspace header."
community_content = declaration(community, "private var communityContent: some View {")
assert community_content.index("sectionSwitcher") < community_content.index("CosignWorkspacePageHeading("), \
    "The Friends/Circles switcher must stay above the page heading at large text sizes."
switcher = declaration(community, "private var sectionSwitcher: some View {")
assert "dynamicTypeSize.isAccessibilitySize\n            ? AnyLayout(VStackLayout" in switcher, \
    "The Friends/Circles labels need full-width rows at accessibility sizes."

for text in (
    '.refreshable {\n                    guard section == .friends, !busy, !searching else { return }\n                    await refresh()',
    'Incoming friend requests appear here.',
    'Requests you send appear here.',
    'Search by username above to connect.',
    'Account access couldn’t be confirmed. Showing the last loaded list.',
    '.disabled(searching || busy || authenticationUncertain || signedOut || userID == nil)',
    'guard !searching && !busy && !authenticationUncertain else { return }',
    'Controls your sharing only. \\(profile.display_name) must share too for you to view their analytics.',
    'You and \\(friendName) share analytics with each other.',
    'Neither of you shares analytics.',
    '.accessibilityHint("Only analytics this Creator shares with you appear here.")',
    'if analyticsShareBusy, analyticsShareAttempt == nil {',
    'ProgressView("Checking account…")',
    'Only metrics this Creator shares can appear here.',
    'Text("Shared with you")',
    'Text("No verified metrics yet")',
    'Text("No verified metrics are available to show yet.")',
):
    assert text in community, f"Missing Community state/privacy contract: {text}"

search_button = section(community, 'private var searchButton: some View {', 'private var friendBucketSwitcher: some View {')
search_field = section(community, 'private var searchField: some View {', 'private var searchButton: some View {')
bucket_switcher = section(community, 'private var friendBucketSwitcher: some View {', 'private var friendList: some View {')
status_card = section(community, 'private func statusCard(', 'private func friendStateLabel(')
assert '.frame(minWidth: 76, minHeight: 44)' in search_button, \
    'Community search action should retain a 44-point touch target.'
assert '.frame(width: 44, height: 44)' in search_field and \
       '.contentShape(Rectangle())' in search_field and \
       '.accessibilityLabel("Clear username")' in search_field, \
    'Friend username clear must keep its label and expose a 44-by-44 hit area.'
assert bucket_switcher.count('minHeight: 44') >= 1 and 'minHeight: 42' not in bucket_switcher, \
    'Incoming/Sent/Friends tabs should retain 44-point touch targets.'
assert '.frame(minHeight: 44)' in status_card and 'minHeight: 40' not in status_card, \
    'Community error/retry actions should retain 44-point touch targets.'

for text in (
    '.accessibilityLabel("Add \\(profile.display_name) as a friend")',
    '.accessibilityHint("Sends a friend request to \\(profile.display_name)")',
    '.accessibilityLabel("Accept \\(item.display_name)’s friend request")',
    '.accessibilityLabel("Decline \\(item.display_name)’s friend request")',
    '.accessibilityLabel("Cancel friend request to \\(item.display_name)")',
    '.accessibilityLabel("Message \\(item.display_name)")',
    '.accessibilityLabel("Unblock \\(person.display_name)")',
):
    assert text in community, f"Missing person-specific friend action accessibility label: {text}"

connection_row = declaration(community, "@ViewBuilder private func connectionRow(")
connection_identity = declaration(community, "private func friendConnectionIdentity(")
profile_link = declaration(community, "private func friendConnectionProfileLink(")
assert "ViewThatFits(in: .horizontal)" in connection_row and \
       "friendConnectionIdentity(item)" in connection_row and \
       "friendConnectionProfileLink(item)" in connection_row, \
    "Friend request rows should switch to a stacked layout when identity and profile action do not fit."
assert ".fixedSize(horizontal: true, vertical: false)" in connection_row and \
       '.fixedSize(horizontal: false, vertical: true)' in connection_identity, \
    "The compact identity should preserve full labels and the stacked identity should wrap them."
assert ".frame(minWidth: 60, minHeight: 44)" in profile_link, \
    "The profile action should retain its readable minimum tap target in both row layouts."
notice_content = declaration(community, "private var friendNoticeContent:")
assert "connectionRow(connection)" in notice_content and 'Button("View all friends")' in notice_content
assert "friendList" not in notice_content
assert "pendingFriendAction.expectedVersion == connection.version" in notice_content
notice_refresh = declaration(community, "private func refreshFriendNotice(")
assert notice_refresh.index("route == activeFriendNotice") < notice_refresh.index("friendNoticeResult =")
assert notice_refresh.index("CreatorFriendListOwnerPolicy.accepts(") < notice_refresh.index("friendNoticeResult =")
notice_reader = declaration(friends_service, "static func notifiedConnection(")
assert 'p_event_id: route.eventID, p_connection_id: route.connectionID' in notice_reader
assert notice_reader.index("get_my_creator_friend_notice_connection") < notice_reader.index("try verifyOwner")

public_profile_details = section(
    community, 'private struct CreatorFriendPublicDetailsView: View {',
    'struct CreatorFriendProfileView: View {',
)
for text in (
    'PublishedProfileService.load(handle: handle)',
    'loaded.identity.id == profileID',
    'loaded.identity.kind == .creator',
    'publicFact("Niches"',
    'publicFact("Creative signature"',
    'Text("Selected work")',
    'Text("Featured accounts")',
    'PublishedProfileDisplayRules.externalURL($0)',
    'Button("Retry profile details")',
):
    assert text in public_profile_details, f"Missing published Creator profile detail: {text}"
assert 'Chart(' not in public_profile_details and 'Followers' not in public_profile_details, \
    'Friend profile must not invent or expose unconsented audience statistics.'
selected_work = section(public_profile_details, 'if !work.isEmpty {', 'if !profile.featuredAccounts.isEmpty {')
selected_work_accessible = selected_work[
    selected_work.index('if dynamicTypeSize.isAccessibilitySize {'):selected_work.index('} else {')
]
selected_work_standard = selected_work[selected_work.index('} else {'):]
featured_accounts = section(
    public_profile_details, 'if !profile.featuredAccounts.isEmpty {',
    '} else if profile.featuredAccountsUnavailable',
)
featured_accessible = featured_accounts[
    featured_accounts.index('if dynamicTypeSize.isAccessibilitySize {'):featured_accounts.index('} else {')
]
featured_standard = featured_accounts[featured_accounts.index('} else {'):]
assert '.fixedSize(horizontal: false, vertical: true)' in selected_work_accessible and \
       '.lineLimit(1)' not in selected_work_accessible and \
       '.lineLimit(1)' not in selected_work_standard and \
       selected_work_standard.count('.fixedSize(horizontal: false, vertical: true)') == 1 and \
       '.frame(minHeight: 44)' in selected_work, \
    'Long selected-work hosts must wrap at every text size and keep the link target.'
assert '.fixedSize(horizontal: false, vertical: true)' in featured_accessible and \
       '.lineLimit(1)' not in featured_accessible and \
       '.lineLimit(1)' not in featured_standard and \
       featured_standard.count('.fixedSize(horizontal: false, vertical: true)') == 1 and \
       'minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 36' in featured_accounts, \
    'Featured-account handles must wrap at every text size while retaining their minimum row height.'

friend_profile_view = section(
    community, 'struct CreatorFriendProfileView: View {',
    'private struct CreatorFriendReportSheet: View {',
)
friend_profile_actions = section(
    friend_profile_view, '@ViewBuilder private func actionPanel(',
    'private func addFriendButton(',
)
friend_profile_buttons = section(
    friend_profile_view, 'private func addFriendButton(',
    'private func profileSafetyMenu(',
)
assert '@Environment(\\.dynamicTypeSize) private var dynamicTypeSize' in friend_profile_view
assert 'if dynamicTypeSize.isAccessibilitySize {' in friend_profile_actions and \
    'VStack(alignment: .trailing, spacing: 8)' in friend_profile_actions and \
    friend_profile_actions.count('HStack(spacing: 9)') >= 3, \
    'Friend-profile actions must stack with safety options at accessibility sizes and retain their compact standard rows.'
assert 'addFriendButton(profile)' in friend_profile_actions
assert 'cancelFriendRequestButton(profile)' in friend_profile_actions
for button in ('addFriendButton', 'cancelFriendRequestButton'):
    assert f'private func {button}(_ profile: CreatorFriendProfile)' in friend_profile_buttons
for text in (
    '.frame(maxWidth: .infinity, minHeight: 48)',
    '.accessibilityLabel("Add \\(profile.display_name) as a friend")',
    '.accessibilityHint("Sends a friend request to \\(profile.display_name)")',
    '.accessibilityIdentifier("creator.friend-profile.add-friend")',
    '.accessibilityLabel("Cancel friend request to \\(profile.display_name)")',
    '.accessibilityHint("Cancels your pending friend request to \\(profile.display_name)")',
    '.accessibilityIdentifier("creator.friend-profile.cancel-request")',
):
    assert text in friend_profile_buttons, f'Missing accessible Friend Profile action contract: {text}'

friend_list = section(community, 'private var friendList: some View {', '@ViewBuilder private var safetyCard')
assert '.creatorCommunityInsetSurface' not in friend_list, 'Friend list loading/empty states should remain open.'
assert '.accessibilityAddTraits(.updatesFrequently)' in friend_list
assert 'else if !loadedPageMatchesBucket || (loading && connections.isEmpty)' in friend_list, \
    'Rows from another friend bucket must never remain actionable while the selected bucket loads.'
bucket_change = section(community, '.onChange(of: bucket) { _, _ in', '.onChange(of: section)')
assert 'connections = []' in bucket_change and 'nextCursor = nil' in bucket_change, \
    'Switching friend buckets must drop the old page and cursor immediately.'
assert 'CreatorFriendListBucketPolicy.canPresentRows(' in community
search_action = declaration(community, '@MainActor private func search() async')
assert search_action.count('CreatorFriendSearchRequestContext.accepts(') == 2, \
    'Both successful and failed friend searches must verify the authenticated owner before committing UI state.'
friend_list_action = declaration(community, '@MainActor private func perform(_ attempt: CreatorFriendActionAttempt) async')
assert 'let expectedOwnerID = userID' in friend_list_action
assert 'actorID == expectedOwnerID' in friend_list_action
assert 'CreatorFriendMutationOwnerPolicy.mayDispatch(' in friend_list_action
assert friend_list_action.index('actorID == expectedOwnerID') < friend_list_action.index('CreatorFriendActionAttemptStore.save(')
assert 'isCurrentCommunityActionRequest(' in friend_list_action
assert 'userID = actorID' not in friend_list_action, \
    'A friend-list action must not relabel previously rendered rows as belonging to the newly authenticated account.'
for text in (
    'let expectedOwnerID = userID',
    'query, expectedOwnerID: expectedOwnerID',
    'let responseOwnerID = try? CreatorFriendsService.currentOwnerID()',
    'CreatorFriendSearchRequestContext.accepts(',
    'currentOwnerID: userID',
    'authenticatedOwnerID: responseOwnerID',
    'Search results couldn’t be tied to the current account. Refresh Community and try again.',
    'await refresh()',
):
    assert text in search_action, f'Missing search account-context guard: {text}'
friends_content = section(community, 'private var friendsContent: some View {', 'private var signedOutCommunityCard: some View {')
assert 'if signedOut {\n                signedOutCommunityCard\n            } else {\n                searchCard' in friends_content, \
    'Signed-out Community must show a locked explanation instead of active search and friend controls.'
assert 'Sign in to use Community.' in community
assert 'Search, friend requests, and private conversations are available after you sign in.' in community
assert '.disabled(searching || busy || authenticationUncertain || signedOut || userID == nil)' in community, \
    'Search must stay unavailable until account access is confirmed.'
assert '.disabled(authenticationUncertain || signedOut || userID == nil)' in community, \
    'The username field must stay unavailable until account access is confirmed.'
assert '.disabled(loadingMore || busy || authenticationUncertain || signedOut || userID == nil)' in community, \
    'Pagination must stay unavailable when account access is unconfirmed.'
sharing_panel = section(community, '@ViewBuilder private func analyticsSharingPanel(', 'private func analyticsShareSummary(')
assert '.creatorCommunityInsetSurface' not in sharing_panel, 'Friend profile sharing controls should be a separate section.'
assert 'Controls your sharing only. \\(profile.display_name) must share too for you to view their analytics.' in sharing_panel
shared_empty = section(community, 'private var verifiedMetricsEmptyState: some View {', '@MainActor private func refresh() async')
assert 'Text("Shared with you")' in shared_empty and 'No verified metrics yet' in shared_empty
assert 'No verified metrics are available to show yet.' in shared_empty
assert 'provider data is connected' not in shared_empty
assert 'Chart(' not in shared_empty and 'CreatorFriendAnalyticsEmptyPlot' not in shared_empty
shared_view = community[community.index('private struct CreatorFriendSharedAnalyticsView: View {'):]
shared_refresh = section(shared_view, '@MainActor private func refresh() async {', '@MainActor private func watchAuthChanges() async {')
shared_auth_watch = section(shared_view, '@MainActor private func watchAuthChanges() async {', '\n}')
shared_scene_change = declaration(shared_view, '.onChange(of: scenePhase)')
assert '@State private var refreshGeneration = 0' in shared_view
assert 'if phase != .active {' in shared_scene_change, \
    'Shared analytics must clear private data as soon as the app leaves the active state.'
assert 'refreshGeneration += 1' in shared_scene_change, \
    'Backgrounding must invalidate profile/consent reads already in flight.'
for state in ('profile = nil', 'sharing = nil', 'profileFailed = false', 'sharingFailed = false'):
    assert state in shared_scene_change, f'Shared analytics must clear {state} when leaving the active state.'
assert 'loading = !signedOut' in shared_scene_change, \
    'Returning to active must not reveal cached sharing data while a fresh owner-scoped read starts.'
assert 'else if !signedOut, userID != nil {' in shared_scene_change, \
    'Shared analytics must refresh after foregrounding only for a confirmed signed-in owner.'
assert 'Task { await refresh() }' in shared_scene_change
assert shared_refresh.count('guard request == refreshGeneration') >= 4, \
    'Shared analytics refresh must discard stale profile and consent responses.'
assert 'let currentUserID = try CreatorFriendsService.currentOwnerID()' in shared_refresh
assert 'currentUserID == expectedUserID' in shared_refresh, \
    'Shared analytics must verify the authenticated owner before loading profile data.'
assert shared_refresh.count('responseUserID == expectedUserID') >= 2, \
    'Shared analytics must recheck auth after profile and consent requests.'
assert 'guard request == refreshGeneration, userID == expectedUserID else { return }' in shared_refresh, \
    'Shared analytics responses must remain scoped to the current account.'
assert 'if loadedProfile?.friendship_state == "friends" {' in shared_refresh, \
    'Shared analytics permission must be requested only for accepted friends.'
assert 'profileID: profileID, expectedOwnerID: expectedUserID' in shared_refresh
assert 'title: "Sign in to view shared analytics."' in shared_view
assert '.task { await watchAuthChanges() }' in shared_view
assert 'refreshGeneration += 1' in shared_auth_watch and 'sharing = nil' in shared_auth_watch, \
    'Shared analytics must clear account-scoped values when auth changes.'
assert 'let responseUserID = try? CreatorFriendsService.currentOwnerID()' in shared_refresh
assert 'profile = nil\n                    sharing = nil\n                    profileFailed = true\n                    sharingFailed = false\n                    loading = false' in shared_refresh, \
    'If auth cannot be re-confirmed after a sharing read fails, show retry instead of an indefinite spinner.'
assert 'Chart(' not in shared_view, 'Unapproved analytics values must remain absent.'
profile_view = section(community, 'struct CreatorFriendProfileView: View {', 'struct CreatorFriendAvatar: View {')
profile_refresh = section(profile_view, '@MainActor private func refresh() async {', '@MainActor private func watchAuthChanges() async {')
profile_auth_watch = section(profile_view, '@MainActor private func watchAuthChanges() async {', '@MainActor private func clearAnalyticsShareAttempt(')
assert '.task { await watchAuthChanges() }' in profile_view
assert '@Environment(\\.scenePhase) private var scenePhase' in profile_view
assert '.onChange(of: scenePhase)' in profile_view
profile_scene_change = declaration(profile_view, '.onChange(of: scenePhase)')
assert 'if phase != .active {\n                hidePrivateProfileWhileInactive()' in profile_scene_change and \
    'else if !signedOut, userID != nil {\n                Task { await refresh() }' in profile_scene_change, \
    'Creator profile should clear private state while inactive and reload for a confirmed owner on return.'
profile_background = section(
    profile_view, '@MainActor private func hidePrivateProfileWhileInactive()',
    '@MainActor private func watchAuthChanges() async {',
)
for text in (
    'refreshGeneration += 1', 'profile = nil', 'analyticsSharing = nil',
    'analyticsShareAttempt = nil', 'pendingFriendAction = nil',
    'busy = false', 'analyticsShareBusy = false',
):
    assert text in profile_background, f'Friend profile background privacy must clear {text}.'
assert 'guard scenePhase == .active else {' in profile_refresh, \
    'A session event while backgrounded must not reload private Friend Profile state.'
assert 'Task { await refresh() }' in profile_view
assert 'Sign in to view this Creator profile.' in profile_view
assert 'CreatorFriendPublicDetailsView(' in profile_view, \
    'Friend profile should show public profile details and selected work.'
assert 'let expectedUserID = userID' in profile_refresh
assert 'currentUserID == expectedUserID' in profile_refresh
assert profile_refresh.count('responseUserID == expectedUserID') >= 2, \
    'Creator profile refresh must recheck auth after profile and consent requests.'
assert 'guard request == refreshGeneration, userID == expectedUserID else { return }' in profile_refresh, \
    'Profile and consent responses must be discarded after an account change.'
assert 'refreshGeneration += 1' in profile_auth_watch
assert 'profile = nil' in profile_auth_watch and 'analyticsSharing = nil' in profile_auth_watch, \
    'Creator profile and sharing state must clear when the signed-in account changes.'
profile_action = declaration(profile_view, '@MainActor private func performFriendAction(')
action_guard = profile_action.index(
    'guard !busy, !signedOut, !actionStorageUnavailable, !anotherProfileActionPending,')
action_reservation = profile_action.index('busy = true')
owner_lookup = profile_action.index('actorID = try CreatorFriendsService.currentOwnerID()')
owner_policy = profile_action.index('CreatorFriendActionRequestPolicy.accepts(')
saved_attempt = profile_action.index('CreatorFriendActionAttemptStore.save(attempt, userID: actorID)')
send_request = profile_action.index('try await attempt.perform(expectedOwnerID: expectedOwnerID)')
assert action_guard < action_reservation < owner_lookup < owner_policy < saved_attempt < send_request, \
    'Friend action must reserve before auth lookup and validate owner/profile before saving or sending.'
assert 'pendingFriendAction == nil || pendingFriendAction == attempt' in profile_action, \
    'A pending action must only be retried with its original request and profile.'
assert 'if requestGeneration == refreshGeneration, userID == expectedOwnerID {\n                busy = false' in profile_action, \
    'A stale action must not clear the newer account’s in-flight state.'
assert 'CreatorFriendActionAttemptStore.clear(userID: actorID)' in profile_action, \
    'Confirmed actions must clear the attempt from the initiating owner.'
assert profile_action.count('await isCurrentFriendActionRequest(') >= 4, \
    'Mutation and block reconciliation responses must be rechecked against the original owner/profile.'
assert 'busy = false\n            await refresh()' in profile_action, \
    'Refresh advances the request generation, so the finished action must release busy state first.'
report_sheet = declaration(community, 'private struct CreatorFriendReportSheet: View {')
assert 'let expectedOwnerID: UUID?' in report_sheet
assert 'guard let expectedOwnerID, actorID == expectedOwnerID else {' in report_sheet
assert 'guard let ownerID = expectedOwnerID, userID == expectedOwnerID else {' in report_sheet
assert 'guard actorID == ownerID else {' in report_sheet
assert 'attempt.perform(expectedOwnerID: ownerID)' in report_sheet
assert 'CreatorFriendReportSheet(profileID: profileID, expectedOwnerID: userID)' in community, \
    'A profile report must be tied to the account that opened the Creator profile.'
assert 'func perform(expectedOwnerID: UUID) async throws' in community, \
    'A persisted friend action must carry the owner that saved its retry request.'
for method_start, method_end, rpc_name in (
    ('static func sendRequest(', 'static func transition(', 'send_creator_friend_request'),
    ('static func transition(', 'static func block(', 'transition_creator_friend_connection'),
    ('static func block(', 'static func unblock(', 'block_creator'),
    ('static func unblock(', 'static func report(', 'unblock_creator'),
    ('static func report(', 'static func thread(', 'report_creator'),
):
    method = section(friends_service, method_start, method_end)
    assert 'expectedOwnerID: UUID' in method and 'mutate(' in method and rpc_name in method, \
        f'{rpc_name} must use the initiating owner-bound mutation helper.'
friend_mutation = declaration(friends_service, 'private static func mutate<')
assert 'ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)' in friend_mutation
assert 'context.requestClient' in friend_mutation and 'verifyOwner(context' in friend_mutation, \
    'Friend mutations must use the owner-pinned client and verify the active owner after completion.'
friend_request_context = declaration(friends_service, 'private static func ownerPinnedRequestContext(')
assert 'authClient.auth.session' in friend_request_context
assert 'CosignBackend.client(accessToken: session.accessToken)' in friend_request_context
assert 'verifyOwner(context, expectedOwnerID: expectedOwnerID)' in friend_request_context, \
    'Every private Creator Friend request must be pinned before dispatch and verify ownership.'
assert 'if let savedAction, savedAction.profileID != profileID {' in profile_refresh
assert 'anotherProfileActionPending = true' in profile_refresh
assert 'else if anotherProfileActionPending {' in profile_view, \
    'A saved retry for another Creator must be explained without exposing a misleading retry action.'
community_refresh = section(community, '@MainActor private func refresh() async {', '@MainActor private func loadMore() async')
assert 'guard CreatorFriendListBucketPolicy.canCommitPage(' in community_refresh and 'if userID != actorID {' in community_refresh, \
    'Stale Community auth checks must not overwrite the current account state.'
assert 'userID = actorID' in community_refresh
assert 'loading = connections.isEmpty' in community_refresh, \
    'Refreshing an already populated friend list should keep its rows visible.'
assert community_refresh.index('let requestedBucket = bucket') < community_refresh.index(
    'actorID = try CreatorFriendsService.currentOwnerID()')
assert community_refresh.count('CreatorFriendListBucketPolicy.canCommitPage(') >= 4, \
    'Friend refresh success and failure responses must still match the selected bucket and generation.'
assert 'bucket: requestedBucket.rawValue, expectedOwnerID: actorID' in community_refresh
friend_page_loader = section(friends_service, 'static func page(', 'static func blocked(')
assert 'CreatorFriendListBucketPolicy.matchesConnectionState(' in friend_page_loader, \
    'Friend rows must match the selected bucket before exposing accept, cancel, or message actions.'
friend_search_loader = section(friends_service, 'static func search(', 'static func profile(')
friend_profile_loader = section(friends_service, 'static func profile(', 'static func analyticsSharing(')
assert 'CreatorFriendProfileResultPolicy.acceptsSearchResult(' in friend_search_loader, \
    'Sparse handle-search rows must have a relationship state consistent with their connection ID.'
assert 'validProfile($0, expectedProfileID: profileID)' in friend_profile_loader, \
    'Friend profile action state must be validated before showing profile actions.'
valid_profile = section(friends_service, 'private static func validProfile(', 'private static func mutate<')
assert 'CreatorFriendProfileResultPolicy.acceptsProfileResult(' in valid_profile and \
    'expectedProfileID: expectedProfileID' in valid_profile and \
    'returnedProfileID: profile.profile_id' in valid_profile and \
    'connectionDirection: profile.connection_direction' in valid_profile, \
    'Profile actions require the requested Creator identity and matching connection direction/version.'
assert 'connections = friends.connections' in community_refresh
assert 'loadedBucket = requestedBucket' in community_refresh, \
    'A friend page must be marked as belonging to the bucket that requested it.'
assert 'defer {\n            if request == generation {\n                loading = false' in community_refresh, \
    'Only the current refresh may clear the list loading state.'
refresh_failure = section(community_refresh, '} catch {\n            guard CreatorFriendListBucketPolicy.canCommitPage(', '\n        }')
assert 'connections = []' not in refresh_failure, \
    'A transient refresh failure must not discard the last visible friend list.'
auth_verification_failure = section(
    community_refresh,
    '} catch {\n            guard CreatorFriendListBucketPolicy.canCommitPage(',
    '\n        let friends: CreatorFriendPage',
)
assert 'currentSession?.user.id' in auth_verification_failure
assert 'if sessionUserID == nil || userID != sessionUserID' in auth_verification_failure
assert 'resetAccountScopedCommunityData()' in auth_verification_failure
assert 'signedOut = sessionUserID == nil' in auth_verification_failure
assert 'if signedOut {' in auth_verification_failure and 'notice = nil' in auth_verification_failure, \
    'A confirmed missing session must clear stale Community rows and show the signed-out state.'
assert 'authenticationUncertain = true' in auth_verification_failure
reset_account_state = section(community, '@MainActor private func resetAccountScopedCommunityData()', '@MainActor private func loadMore() async')
assert 'searchGeneration += 1' in reset_account_state
assert 'connections = []' in reset_account_state and 'blocked = []' in reset_account_state

auth_watch = section(community, '@MainActor private func watchAuthChanges() async {', '@MainActor private func loadMore() async')
for text in (
    '.task { await watchAuthChanges() }',
    '.onChange(of: scenePhase)',
    'guard phase == .active, section == .friends',
    'connections = []',
    'results = []',
    'signedOut = nextUserID == nil',
):
    assert text in community, f'Missing Community freshness/account-scope behavior: {text}'
assert 'generation += 1' in auth_watch and 'resetAccountScopedCommunityData()' in auth_watch, \
    'Account changes must invalidate in-flight friend and search responses.'

for removed_demo in ('CreatorFriendAnalyticsEmptyPlot', 'No data plotted'):
    assert removed_demo not in community, f"Synthetic analytics placeholder remains: {removed_demo}"

for text in (
    '.task { await watchAuthChanges() }',
    'Sign in to view Circles.',
    'Memberships, invitations, and messages stay private to your account.',
    'directoryRequestID = UUID()',
    'roomRequestID = UUID()',
    'access = nil',
    'circles = []',
    'invitations = []',
    'messages = []',
    'await isCurrentOwner(expectedOwnerID)',
    'guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID) else {',
    'clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)',
):
    assert text in circles, f'Missing Circle account-scope behavior: {text}'

create_form = section(circles, 'private var createSheet: some View {', 'private var isActionLocked: Bool {')
for text in (
    'CreatorCircleCreateFormPolicy.sanitizePurposeInput($0)',
    'CreatorCircleCreateFormPolicy.isValid(',
    'Button(busy ? "Checking…" : "Retry create")',
    'Use 3 to 48 characters.',
    'Use 2 to 60 characters.',
    'Use 1 to 240 characters. Line breaks become spaces.',
    '.presentationDetents([.large])',
    '.interactiveDismissDisabled(busy)',
):
    assert text in create_form, f'Missing Create Circle form behavior: {text}'
for text in (
    'if role == .owner && room.state == "active"',
    'Label("Membership settings", systemImage:',
    'creator-circle-invite-policy-update',
    'expected: room.invite_policy',
):
    assert text in circles, f'Missing owner-scoped Circle invite-policy control: {text}'
assert 'update_creator_circle_invite_policy' in circles_service, \
    'Circle policy change must call the authenticated server RPC.'
assert 'p_expected_invite_policy' in circles_service, \
    'Circle policy changes must reject stale settings instead of last-write-wins.'
assert 'if access?.create_unlocked == true' in circles, \
    'Create must remain gated by server-returned rank authorization.'
assert 'Button(pending?.operation == .create ? "Close" : "Cancel") { activeSheet = nil }' in create_form, \
    'A saved uncertain creation should be labeled Close rather than Cancel.'
assert '.disabled(busy)' in create_form, \
    'Create form cannot be dismissed by its toolbar while the server request is in flight.'
assert 'Wait for Circle creation to finish before closing.' in create_form, \
    'The disabled dismissal control should explain the in-flight state.'
assert 'Closes this form. The saved Circle request remains available to retry.' in create_form, \
    'Closing an uncertain request should explain that its idempotent retry remains available.'

for text in (
    'enum CreatorCircleResumePolicy {',
    'Task { await refreshAfterResume() }',
    '@MainActor private func refreshAfterResume() async {',
    'resumeValidationInProgress = true',
    'resumeValidationQueued = true',
    '.onChange(of: busy)',
    'await loadDirectory()',
    'await loadRoom(expectedCircleID)',
    '&& !resumeValidationInProgress',
):
    assert text in circles, f'Missing Circle foreground revalidation behavior: {text}'

for text in (
    '.accessibilityLabel("Refresh Circles")',
    '.accessibilityHint("Reload your Circle access, invitations, and directory.")',
    '.accessibilityLabel("Refresh Circle room")',
    '@Environment(\\.scenePhase) private var scenePhase',
    '.task(id: roomRefreshTaskKey) { await refreshRoomWhileActive() }',
    '.task(id: messageRefreshTaskKey) { await watchCircleMessageInvalidations() }',
    '.onChange(of: scenePhase)',
    'guard phase == .active else { return }',
    'CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds',
    'private func refreshRoomWhileActive() async',
    'private func watchCircleMessageInvalidations() async',
    'channel.broadcastStream(\n                    event: CreatorCircleMessageRealtimePolicy.event\n                )',
    'config.isPrivate = true',
    'scheduleRealtimeMessageRefresh(',
    'CreatorCircleMessageRealtimePolicy.debounceNanoseconds',
    'Text("Checking for new messages…")',
    'Couldn’t refresh messages. Showing previous messages.',
    'CreatorCircleMessageRefreshPolicy.mergeLatestPage(',
    'messages = merged.messages',
    'if merged.canAdvanceCursor {',
    'Only members can read messages. Private Circles are invitation-only; reports go to staff.',
    'Only Circle members can read messages.',
    'Public Circles appear in the directory. Only members can read messages.',
    'Invitations can go only to accepted Cosign friends.',
    'if directoryLoading {',
    '} else if directoryFailed {',
    'errorCard("This Circle room could not load."',
    'errorCard("Messages could not load."',
):
    assert text in circles, f"Missing Circles state/privacy contract: {text}"

circle_search_layout = section(
    circles, 'private var publicCircleSearchSection: some View {',
    '@MainActor private func searchPublicCircles() async'
)
assert 'if dynamicTypeSize.isAccessibilitySize {' in circle_search_layout and \
       'VStack(alignment: .leading, spacing: 8)' in circle_search_layout, \
    'Circle search must stack the field and trailing controls at accessibility text sizes.'
assert 'circleSearchField' in circle_search_layout and 'clearCircleSearchButton' in circle_search_layout and \
       'searchPublicCirclesButton' in circle_search_layout, \
    'Both responsive Circle search layouts must retain the same field and actions.'
assert 'TextField("Circle name", text: $circleSearchText)' in circles and \
       '.accessibilityLabel("Search public Circles by name")' in circles, \
    'Circle search should use concise visible placeholder copy and keep its descriptive accessibility label.'
circle_membership_summary = declaration(circles, 'private func circleMembershipSummary(')
circle_membership_accessible = circle_membership_summary[
    circle_membership_summary.index('if dynamicTypeSize.isAccessibilitySize {'):
    circle_membership_summary.index('} else {')
]
circle_membership_standard = circle_membership_summary[circle_membership_summary.index('} else {'):]
circle_role_badge = declaration(circles, 'private func circleRoleBadge(')
assert 'VStack(alignment: .leading, spacing: 8)' in circle_membership_accessible and \
       '.fixedSize(horizontal: false, vertical: true)' in circle_membership_accessible and \
       '.fixedSize(horizontal: true, vertical: false)' not in circle_membership_accessible, \
    'Circle member count and role must reflow and wrap at accessibility sizes.'
assert 'HStack(spacing: 8)' in circle_membership_standard and \
       '.fixedSize(horizontal: true, vertical: false)' in circle_membership_standard and \
       'circleRoleBadge(role)' in circle_membership_summary and \
       '.frame(minHeight: 28)' in circle_role_badge, \
    'The compact Circle member/role row and its role badge must remain available at standard sizes.'
join_request_metadata = declaration(circles, 'private func joinRequestMetadata(')
join_request_metadata_accessible = join_request_metadata[
    join_request_metadata.index('if dynamicTypeSize.isAccessibilitySize {'):
    join_request_metadata.index('} else {')
]
join_request_metadata_standard = join_request_metadata[join_request_metadata.index('} else {'):]
assert 'VStack(alignment: .leading, spacing: 5)' in join_request_metadata_accessible and \
       'Label(request.rank_name, systemImage: "seal")' in join_request_metadata_accessible and \
       'Label("\\(request.mutual_friend_count) mutual friends", systemImage: "person.2")' in join_request_metadata_accessible, \
    'Circle join-request rank and mutual-friend metadata must remain separately readable at accessibility sizes.'
assert 'ViewThatFits(in: .horizontal)' in join_request_metadata_standard and \
       'HStack(spacing: 8)' in join_request_metadata_standard and \
       'VStack(alignment: .leading, spacing: 5)' in join_request_metadata_standard, \
    'Join-request metadata must retain its compact row when it fits and stack on narrow standard-size screens.'
circle_refresh_failure = declaration(circles, 'private var directoryRefreshFailure: some View')
circle_refresh_message = declaration(circles, 'private var directoryRefreshFailureMessage: some View')
circle_refresh_retry = declaration(circles, 'private var directoryRefreshRetryButton: some View')
assert 'if dynamicTypeSize.isAccessibilitySize {' in circle_refresh_failure and \
       'VStack(alignment: .leading, spacing: 6)' in circle_refresh_failure and \
       'HStack(alignment: .center, spacing: 10)' in circle_refresh_failure, \
    'Circle refresh failure copy and retry must stack at accessibility sizes while preserving the compact row.'
assert 'directoryRefreshFailureMessage' in circle_refresh_failure and \
       'directoryRefreshRetryButton' in circle_refresh_failure and \
       '.fixedSize(horizontal: false, vertical: true)' in circle_refresh_message and \
       '.font(.footnote.weight(.semibold)).frame(minHeight: 44)' in circle_refresh_retry and \
       'Task { await loadDirectory() }' in circle_refresh_retry, \
    'Circle refresh warning must wrap and retain the same 44pt Retry action.'

channel_change = section(
    circles, '.onChange(of: selectedChannelID)', '.sheet(item: $activeSheet)')
assert channel_change.index('clearMessages()') < channel_change.index('Task {') < \
    channel_change.index('await restoreMessageDraft(circleID: circleID, channelID: newValue)') < \
    channel_change.index('await loadMessages(aroundMessageID: targetMessageID)'), \
    'Changing Circle channels must clear the previous channel history before loading the new channel.'
assert 'if let newValue, let circleID = selectedCircleID {' in channel_change, \
    'A channel change should fetch messages only when a channel is selected.'
message_load = declaration(circles, 'private func loadMessages(aroundMessageID:')
room_poll = declaration(circles, 'private func refreshRoomWhileActive()')
room_access_refresh = declaration(circles, 'private func refreshRoomAccess(')
room_access_read = declaration(circles_service, 'static func roomAccess(')
room_clear = declaration(circles, 'private func clearRoomDataAfterAccessFailure(')
clear_messages = declaration(circles, 'private func clearMessages()')
assert room_poll.index('await refreshRoomAccess(') < room_poll.index('guard !isActionLocked') < \
    room_poll.index('await loadMessages()'), 'A saved retry may pause message refresh but must not pause rechecking room access.'
assert room_access_refresh.index('await isCurrentOwner(ownerID)') < room_access_refresh.index('role = access.viewer_role')
assert 'roomRequestID == requestID' in room_access_refresh and 'isCurrentRoomRefresh(' in room_access_refresh
assert 'clearRoomDataAfterAccessFailure(accessDenied: true)' in room_access_refresh
assert room_access_refresh.index('clearMessages()') < room_access_refresh.index('selectedChannelID = channels.first')
assert room_clear.index('flushMessageDraft()') < room_clear.index('messageDraft = ""') < room_clear.index('clearMessages()')
assert 'roomRequestID = UUID()' in room_clear and 'clearJoinRequests()' in room_clear and 'members = []' in room_clear
assert 'get_my_creator_circle_room_access' in room_access_read and 'rows[0].isValid(for: circleID)' in room_access_read
assert 'error.code == "PGRST202"' in room_access_read, 'Older Staging builds must still refresh messages through the existing RPC.'
assert room_access_read.index('ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)') < \
       room_access_read.index('"get_my_creator_circle_room_access"') < \
       room_access_read.index('verifyOwner(context, expectedOwnerID: expectedOwnerID)') and \
       room_access_read.count('verifyOwner(context, expectedOwnerID: expectedOwnerID)') >= 2, \
    'Both new and PGRST202 legacy room-access paths must verify the original authenticated owner.'
room_load = declaration(circles, 'private func loadRoom(_ circleID: UUID,')
assert room_load.index('CreatorCirclesService.roomAccess(') < \
       room_load.index('CreatorCirclesService.room(') < \
       room_load.index('CreatorCirclesService.channels(') and \
       'if let nextAccess {' in room_load and 'else {' in room_load, \
    'Room access should provide the revision when available and preserve the existing readers for old Staging RPCs.'
assert room_load.index('guard userID == expectedOwnerID, await isCurrentOwner(expectedOwnerID)') < \
       room_load.index('clearCircleVisibilityCacheIfChanged(to: nextRoom.visibility_revision)') < \
       room_load.index('room = nextRoom; role = viewer.role; channels = c; members = m'), \
    'Do not apply a visibility revision or replace the Circle room cache after the account owner changes.'

visibility_cache_change = declaration(circles, '@discardableResult\n    private func clearCircleVisibilityCacheIfChanged(')
visibility_cache_purge = declaration(circles, 'private func clearCircleVisibilityCache()')
unchanged_revision_guard = visibility_cache_change.index(
    'guard let room, let revision, room.visibility_revision != revision else { return false }'
)
assert unchanged_revision_guard < visibility_cache_change.index('clearCircleVisibilityCache()'), \
    'An unchanged or legacy-missing visibility revision must retain the current room history.'
assert visibility_cache_purge.index('if case .report? = activeSheet { activeSheet = nil }') < \
       visibility_cache_purge.index('switch confirmation {') < \
       visibility_cache_purge.index('members = []') < visibility_cache_purge.index('clearMessages()') and \
       'case .blockCreator?, .redact?: confirmation = nil' in visibility_cache_purge, \
    'A changed visibility revision must dismiss stale report/block/redact actions and clear member/message caches.'
assert 'messageRequestID = UUID()' in clear_messages and 'messages = []' in clear_messages and \
       'messageEcho = nil' in clear_messages and 'mentionedMessage = nil' in clear_messages, \
    'Visibility invalidation must reject in-flight message reads and drop cached message/mention content.'
assert room_access_refresh.index('let visibilityChanged = clearCircleVisibilityCacheIfChanged(') < \
       room_access_refresh.index('let needsRosterRefresh = visibilityChanged') < \
       room_access_refresh.index('members = []') < room_access_refresh.index('await loadRoom(circleID)'), \
    'A changed revision in the poll path must clear and reload the scoped member list before content resumes.'

notifications_view = circles_path.with_name('InAppNotificationsView.swift').read_text()
notification_realtime = declaration(notifications_view, 'enum InAppNotificationRealtimeContract {')
assert 'static let circleVisibilityEvent = "creator_circle_visibility_changed"' in notification_realtime
assert '"user:\\(ownerID.uuidString.lowercased()):notifications"' in notification_realtime
circle_visibility_watch = declaration(circles, '@MainActor private func watchCircleVisibility(')
assert 'CosignBackend.privateRealtimeClient(expectedOwnerID: scope.session.ownerID)' in circle_visibility_watch
assert 'InAppNotificationRealtimeContract.topic(for: scope.session.ownerID)' in circle_visibility_watch
assert '$0.isPrivate = true' in circle_visibility_watch
assert 'channel.broadcastStream(event: InAppNotificationRealtimeContract.circleVisibilityEvent)' in circle_visibility_watch
assert 'for await _ in changes' in circle_visibility_watch, 'The visibility event carries no client data.'
assert circle_visibility_watch.index('guard !Task.isCancelled, visibilityScope == scope') < \
       circle_visibility_watch.index('await revalidateCircleVisibility(in: scope)') < \
       circle_visibility_watch.index('await client.removeChannel(channel)')
assert 'CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds' in room_poll
assert '.task(id: visibilityScope)' in circles and 'await watchCircleVisibility(in: scope)' in circles
circle_auth_watch = declaration(circles, '@MainActor private func watchAuthChanges()')
assert circle_auth_watch.index('observedVisibilitySession = EmailAuthService.activeRecoveryIdentity') < \
       circle_auth_watch.index('CreatorCircleAccountScopePolicy.didChangeOwner('), \
    'Track same-owner session replacement before the owner-only guard.'
for reader in ('roomAccess', 'room', 'channels', 'members', 'creatorProfileID'):
    assert re.search(rf'CreatorCirclesService\.{reader}\([^)]*expectedSession: expectedVisibility\?\.session', room_load)
    assert 'ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)' in \
        declaration(circles_service, f'static func {reader}(')
room_scope_check = 'expectedVisibility == nil || visibilityScope == expectedVisibility else { return }'
assert room_load.index('guard await isCurrentOwner(expectedOwnerID)') < \
       room_load.rindex(room_scope_check, 0, room_load.index('CreatorCirclesService.roomAccess('))
assert room_load.index('CreatorCirclesService.roomAccess(') < \
       room_load.rindex(room_scope_check, 0, room_load.index('CreatorCirclesService.channels('))
assert room_load.index('CreatorCirclesService.channels(') < \
       room_load.rindex(room_scope_check, 0, room_load.index('CreatorCirclesService.members('))
assert room_load.index('let (m, profileID) = try await (nextMembers, nextProfileID)') < \
       room_load.rindex(room_scope_check, 0, room_load.index('room = nextRoom; role = viewer.role; channels = c; members = m'))
circle_visibility_revalidate = declaration(circles, '@MainActor private func revalidateCircleVisibility(')
assert all(flag not in circle_visibility_revalidate for flag in ('isActionLocked', 'busy', 'pending'))

backend = circles_path.with_name('CosignBackend.swift').read_text()
visibility_fixture, visibility_test_path = map(Path, sys.argv[8:10])
visibility_test_path.write_text(visibility_fixture.read_text().replace(
    '// Insert model declarations.',
    declaration(backend, 'enum EmailRecoverySessionPolicy {') + '\n\n' +
    declaration(circles, 'struct CreatorCircleVisibilityScope:'),
).replace('// Insert panel declarations.', '\n\n'.join((
    declaration(circles, 'private var visibilityScope:'),
    visibility_cache_change, visibility_cache_purge, circle_visibility_revalidate,
    clear_messages, declaration(circles, 'private func clearJoinRequests()'),
))))
redact_confirmation = section(
    declaration(circles, 'private func confirm(_ action: CreatorCircleConfirmation) async'),
    'case let .redact(circleID, messageID):', 'case let .blockCreator(target):'
)
assert 'selectedCircleID == circleID' in redact_confirmation and 'canManage' in redact_confirmation and \
       'messages.contains(where: { $0.message_id == messageID && !$0.is_redacted })' in redact_confirmation, \
    'A stale message-redaction confirmation must recheck the current room, moderator access, and exact visible message.'
mention_refresh = declaration(circles, 'private func refreshMention(')
mention_reader = declaration(circles_service, 'static func mentionedMessage(')
mention_panel = declaration(circles, 'private func messagePanel(')
assert 'current: messages, latest: latestMessages' in message_load and \
       message_load.index('messageCursor = page.nextCursor') < message_load.index('await refreshMention('), \
    'Circle history must page backward from the latest page, independently of the mention.'
assert message_load.split('messages = merged.messages', 1)[0].count('requestID == messageRequestID') >= 2, \
    'An in-flight latest page cannot publish after visibility invalidation rotates its request.'
assert message_load.index('messagesFailed = true') < message_load.index('await refreshMention(') and \
       'clearRoomDataAfterAccessFailure(accessDenied: true)' in message_load, \
    'A transient history error must allow the exact notice read. Access denial must clear the cached room.'
assert 'get_my_creator_circle_mention' in mention_reader and 'p_notification_id: notificationID' in mention_reader and \
       'error.code == "PGRST202"' in mention_reader and '&& !$0.is_redacted' in mention_reader, \
    'Use the exact recipient notice and keep a scoped legacy read for older deployments.'
assert 'initialRoomRouteKey == route' in mention_refresh and 'currentSession?.user.id' in mention_refresh and \
       'messages.removeAll' in mention_refresh, \
    'Exact mention updates must be account and channel scoped and remove unavailable cached content.'
assert '!messages.contains(where: { $0.message_id == mentionedMessage.message_id })' in mention_panel and \
       'Text(verbatim: mentionedMessage.body)' in mention_panel, \
    'Render the mentioned message exactly once, with its original text.'
channel_tabs = section(circles, 'if visibleChannels.isEmpty {', 'messagePanel(room)')
assert '.padding(.horizontal, 14).frame(minHeight: 44)' in channel_tabs and \
       'minHeight: 42' not in channel_tabs, \
    'Circle channel selectors should retain 44-point touch targets.'
message_card = declaration(circles, 'private func messageCard(')
message_actions = declaration(circles, 'private func messageActionsMenu(')
assert 'if dynamicTypeSize.isAccessibilitySize {' in message_card and \
       'VStack(alignment: isMine ? .trailing : .leading, spacing: 3)' in message_card and \
       '.fixedSize(horizontal: false, vertical: true)' in message_card and \
       'HStack(spacing: 6)' in message_card and \
       'messageActionsMenu(message, circle: circle)' in message_card, \
    'Circle message sender identity must wrap at accessibility sizes while preserving the compact header row.'
assert '.accessibilityLabel("Message actions")' in message_actions and \
       'Image(systemName: "ellipsis.circle.fill").frame(width: 44, height: 44)' in message_actions and \
       'frame(width: 36, height: 36)' not in message_actions and \
       'activeSheet = .report(circleID: circle.circle_id, profileID: nil, messageID: message.message_id)' in message_actions and \
       'confirmation = .redact(circle.circle_id, message.message_id)' in message_actions, \
    'Circle message actions must meet the 44-point touch target minimum.'

block_target = declaration(circles, 'private struct CreatorCircleBlockTarget {')
assert all(f'let {field}: UUID' in block_target for field in (
    'ownerID', 'circleID', 'channelID', 'profileID', 'messageID'
)), 'A Circle block confirmation must retain the exact owner, room, channel, Creator, and source message.'
assert 'let ownerID = userID' in message_actions and \
       'let channelID = selectedChannelID' in message_actions and \
       'let viewerProfileID, viewerProfileID != message.profile_id' in message_actions and \
       'ownerID: ownerID, circleID: circle.circle_id, channelID: channelID' in message_actions and \
       'profileID: message.profile_id, messageID: message.message_id' in message_actions and \
       '.disabled(isActionLocked || !accountVerified)' in message_actions, \
    'Only a verified, non-self Creator message may open the block confirmation in its exact room and channel.'
confirmation_action = declaration(circles, 'private func confirm(_ action: CreatorCircleConfirmation) async')
block_confirmation = section(
    confirmation_action, 'case let .blockCreator(target):', 'case let .updateInvitePolicy('
)
assert all(text in block_confirmation for text in (
    'scenePhase == .active', 'accountVerified', 'userID == target.ownerID',
    'selectedCircleID == target.circleID', 'selectedChannelID == target.channelID',
    'viewerProfileID != target.profileID',
    '$0.message_id == target.messageID && $0.profile_id == target.profileID && !$0.is_redacted',
    'attempt = .relation(.blockCreator, circleID: target.circleID, profileID: target.profileID)',
)), 'Confirm only the still-visible, non-redacted message from another Creator in the original active scope.'
block_dialog = section(
    circles, '.confirmationDialog(confirmation?.title', 'private var directory: some View')
assert 'Block this Creator?' in circles and \
       'This hides their Circle messages and removes any existing friendship. You can unblock them from Friends.' in block_dialog, \
    'The block confirmation must explain its message and existing-friendship effect before submission.'

circle_submit = declaration(circles, 'private func submit(')
circle_retry = declaration(circles, 'private func retryPending()')
assert circle_submit.index('CreatorCircleActionAttemptStore.save(newAttempt, userID: userID)') < \
       circle_submit.index('pending = newAttempt') < circle_submit.index('dispatch(userID: userID, attempt: newAttempt'), \
    'A Circle block must persist its idempotency request before sending it.'
assert 'CreatorCircleActionAttemptStore.save(' not in circle_retry and \
       'CreatorCircleActionAttemptStore.load(' not in circle_retry and \
       'dispatch(userID: userID, attempt: pending' in circle_retry, \
    'Retry must dispatch the original Keychain attempt and preserve its request ID and target.'
circle_account_restore = declaration(circles, '@MainActor private func updateAccount(to nextOwnerID: UUID?) async')
assert 'CreatorCircleActionAttemptStore.load(userID: nextOwnerID)' in circle_account_restore and \
       'pending = saved' in circle_account_restore, \
    'A confirmed or interrupted block must resume from the initiating account’s saved attempt.'
circle_dispatch = declaration(circles, 'private func dispatch(')
assert 'CreatorCirclesService.perform(\n                attempt, expectedOwnerID: userID' in circle_dispatch
block_cache_cleanup = section(
    circle_dispatch, 'if attempt.operation == .blockCreator, let profileID = attempt.profileID {', 'await loadDirectory()'
)
assert block_cache_cleanup.index('roomRequestID = UUID()') < \
       block_cache_cleanup.index('members.removeAll { $0.profile_id == profileID }') < \
       block_cache_cleanup.index('clearMessages()'), \
    'Confirmed block must invalidate the room request and clear the blocked Creator and cached messages immediately.'
circle_block_service = section(circles_service, 'case .blockCreator:', 'case .report:')
assert 'client.rpc("block_creator", params:' in circle_block_service and \
       'p_target_profile_id: profileID, p_request_id: requestID' in circle_block_service and \
       'return CreatorCircleActionResult(circleID: circleID, resourceID: profileID, version: nil)' in circle_block_service, \
    'The block RPC must receive the exact saved target and request key, without a newly generated retry ID.'
circle_action_owner = declaration(circles_service, 'static func perform(\n        _ attempt: CreatorCircleActionAttempt, expectedOwnerID: UUID')
assert 'CreatorCircleActionOwnerPolicy.mayDispatch(' in circle_action_owner and \
       'authClient.auth.session' in circle_action_owner and \
       'CosignBackend.client(accessToken: session.accessToken)' in circle_action_owner and \
       'perform(attempt, client: requestClient)' in circle_action_owner and \
       circle_action_owner.count('activeOwnerID: authClient.auth.currentSession?.user.id') == 2, \
    'Blocking must use the current authenticated owner context and reject account changes after the RPC.'

older_message_page = section(
    circles, 'private func loadOlderMessages() async {', 'private func submit(')
assert 'let loadedMessageIDs = Set(page.messages.map(\\.message_id))' in older_message_page
assert 'Set(messages.map(\\.message_id)).union(loadedMessageIDs)' in older_message_page
assert 'CreatorCircleMessageEchoPolicy.shouldClear(' in older_message_page and \
    'messageEcho = nil' in older_message_page, \
    'If pagination loads the server row matching a previously confirmed local echo, remove the echo to avoid displaying it twice.'
assert older_message_page.split('messages = page.messages.reversed()', 1)[0].count('requestID == messageRequestID') >= 2, \
    'An older page sent before visibility invalidation must never merge into the new history.'

assert 'Text("Refresh")' not in circles and 'Label("Refresh", systemImage: "arrow.clockwise")' not in circles
assert 'requestedHandle, expectedOwnerID: expectedOwnerID' in circles
assert 'friend.friendship_state == "friends"' in circles
assert 'attempt, expectedOwnerID: currentUserID' in community
assert 'if profile.friendship_state == "friends" {' in community
analytics_submit = community[community.index('@MainActor private func submitAnalyticsShare('):
    community.index('\n}\n\nstruct CreatorFriendAvatar')]
assert 'CreatorFriendAnalyticsShareRequestPolicy.accepts(' in analytics_submit
assert 'await isCurrentAnalyticsShareRequest(' in analytics_submit
assert analytics_submit.count('await isCurrentAnalyticsShareRequest(') >= 5, \
    'Consent writes and reconciliation responses must stay bound to the initiating account.'
assert analytics_submit.index('guard !analyticsShareBusy') < analytics_submit.index(
    'analyticsShareBusy = true') < analytics_submit.index(
    'let authenticatedOwnerID = try CreatorFriendsService.currentOwnerID()'
), 'Consent writes must reserve the control before the first suspending auth lookup.'
assert 'let expectedOwnerID = userID' in analytics_submit and \
    'userID == expectedOwnerID' in analytics_submit, \
    'The consent lock must only release into the account that initiated the update.'
assert 'if requestGeneration == refreshGeneration, userID == expectedOwnerID' in analytics_submit, \
    'An earlier account request must not clear a newer account’s busy state.'
assert 'CreatorCirclesService.directory(expectedOwnerID: expectedOwnerID)' in circles
assert 'Mock' not in circles and 'Demo' not in circles
assert 'Mock' not in community and 'Demo' not in community

circle_dispatch = section(circles, 'private func dispatch(', 'private func inviteFriend(')
assert circle_dispatch.index('try await CreatorCirclesService.perform(') < circle_dispatch.index(
    'CreatorCircleAccountScopePolicy.mayApplyMutationResult('
) < circle_dispatch.index('pending = nil'), \
    'A confirmed Circle mutation must check the active session and displayed owner before committing UI state.'
assert 'expectedOwnerID: userID' in circle_dispatch, \
    'Circle actions must stay bound to the account that secured their retry attempt.'
assert 'currentSession?.user.id' in circle_dispatch
invite_action = section(circles, '@MainActor private func inviteFriend(', '\n    private func confirm(')
assert invite_action.index('guard !isActionLocked, !inviteSearching') < invite_action.index(
    'inviteSearching = true') < invite_action.index('await isCurrentOwner(expectedOwnerID)') < invite_action.index(
    'requestedHandle, expectedOwnerID: expectedOwnerID') < invite_action.index(
    'CreatorCircleInviteRequestPolicy.mayContinue(') < invite_action.index(
    'submit(.relation(.invite, circleID: room.circle_id, profileID: friend.profile_id)'
), 'Circle invites must revalidate the initiating owner and selected room after friend lookup.'
circle_change = section(circles, '.onChange(of: selectedCircleID)', '.sheet(item: $activeSheet)')
assert 'inviteSearchRequestID = UUID()' in circle_change and 'inviteSearching = false' in circle_change, \
    'Leaving a Circle must invalidate its in-flight friend lookup before it can invite into that Circle.'
assert 'requestID == inviteSearchRequestID' in invite_action
assert 'activeSessionOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil' in invite_action
assert '.disabled(isActionLocked || inviteSearching)' in circles, \
    'Friend handle edits must stop while the invitation lookup is in flight.'
assert '.disabled(isActionLocked || inviteSearching || inviteHandle.trimmingCharacters' in circles, \
    'The invite action must prevent duplicate concurrent friend lookups.'
assert 'Checking friend…' in circles, 'The invite lookup must show visible progress.'

circle_action_perform = section(
    circles_service,
    'static func perform(\n        _ attempt: CreatorCircleActionAttempt, expectedOwnerID: UUID',
    '    private static func perform('
)
assert circle_action_perform.index('let session = try await authClient.auth.session') < \
    circle_action_perform.index('CosignBackend.client(accessToken: session.accessToken)') < \
    circle_action_perform.index('try await perform(attempt, client: requestClient)') < \
    circle_action_perform.rindex('activeOwnerID: authClient.auth.currentSession?.user.id'), \
    'Circle mutations must use the initiating owner’s captured token and recheck auth after completion.'
assert 'expectedOwnerID: UUID' in circle_action_perform

for rpc in ('list_my_creator_circles', 'get_creator_circle_room'):
    assert rpc in circles_service, f"Expected existing server contract is missing: {rpc}"

joined_entry = declaration(circles_service, 'static func joinedCircles(')
assert joined_entry.index('ownerRequestContext') < joined_entry.index(
    'joinedCircles(before: before, context: context)')
joined_reader = declaration(circles_service, 'private static func joinedCircles(')
assert joined_reader.index('context.requestClient') < joined_reader.index(
    'list_my_joined_creator_circle_page') < joined_reader.index('try verifyOwner')
for route in ('openInitialCircleRoute(', 'openInitialMessageRoute()'):
    route_body = declaration(circles, '@MainActor private func ' + route)
    assert 'await openCircle(circleID)' in route_body and 'circles.contains' not in route_body
room_loader = declaration(circles, 'private func loadRoom(')
assert room_loader.index('CreatorCirclesService.room(') < room_loader.index(
    'CreatorCirclesService.members(') < room_loader.index('role = viewer.role')
assert 'm.first(where: { $0.profile_id == profileID })' in room_loader
joined_loader = declaration(circles, '@MainActor private func loadJoinedCircles()')
assert joined_loader.index('CreatorCirclesService.joinedCircles(') < joined_loader.index(
    'await isCurrentOwner(expectedOwnerID)') < joined_loader.index('joinedCircles = existing + page.circles')

invitation_model = declaration(circles_service, 'struct CreatorCircleInvitation:')
invitation_reader = section(
    circles_service,
    'static func invitations(expectedOwnerID: UUID) async throws -> [CreatorCircleInvitation] {',
    'static func room(',
)
room_reader = declaration(circles_service, 'static func room(')
assert 'expectedSession: EmailRecoverySessionPolicy.Identity? = nil' in room_reader
assert 'ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)' in room_reader
member_reader = section(
    circles_service,
    'static func members(',
    'static func joinRequests(',
)
join_request_reader = section(
    circles_service,
    'static func joinRequests(',
    'static func channels(',
)
member_model = declaration(circles_service, 'struct CreatorCircleMember:')
join_request_model = declaration(circles_service, 'struct CreatorCircleJoinRequest:')
circle_role = declaration(circles_service, 'enum CreatorCircleRole:')
controls_helper = declaration(circles_service, 'private func hasControls(_ value: String) -> Bool {')
assert 'guard let joined_at, CreatorCircleDate.isValid(joined_at)' in member_model, \
    'Member rows must contain a real joined timestamp from the server contract.'
assert 'CreatorCircleDate.isValid(requested_at)' in join_request_model
assert 'rank_name == rank_name.trimmingCharacters(in: .whitespacesAndNewlines)' in join_request_model and \
       '!hasControls(rank_name)' in join_request_model, \
    'Moderator-facing rank labels must be trimmed and free of control characters.'
join_request_page = declaration(circles_service, 'struct CreatorCircleJoinRequestPage {')
assert 'Set(rows.map(\\.profile_id)).count == rows.count' in member_reader and \
       'Set(rows.map(\\.profile_id)).count == rows.count' in join_request_page, \
    'Circle member and join-request readbacks must reject duplicate profiles.'
assert 'list_creator_circle_join_request_page' in join_request_reader
assert 'error.code == "PGRST202" && after == nil' in join_request_reader
queue_loader = declaration(circles, '@MainActor private func loadJoinRequests(')
assert queue_loader.index('await isCurrentOwner(expectedOwnerID)') < queue_loader.index('joinRequestCursor = page.nextCursor')
assert 'requestID == roomRequestID' in queue_loader and 'selectedCircleID == circleID' in queue_loader
assert 'room?.visibility == .public' in queue_loader
for view_name in ('joinRequestsPanel', 'notifiedJoinRequestCard'):
    button_container = declaration(circles, f'private func {view_name}(')
    assert 'profileID: request.profile_id' in button_container and 'expectedVersion: request.membership_version' in button_container
for method in ('approveJoinRequestButton', 'declineJoinRequestButton'):
    assert 'expectedVersion: expectedVersion' in declaration(circles, f'private func {method}(')
notice_reader = declaration(circles_service, 'static func notifiedJoinRequest(')
assert notice_reader.index('ownerRequestContext') < notice_reader.index(
    'get_my_creator_circle_join_request_notice') < notice_reader.index('try verifyOwner')
assert 'p_notification_id: notificationID, p_circle_id: circleID' in notice_reader
notice_loader = declaration(circles, '@MainActor private func loadNotifiedJoinRequest(')
assert notice_loader.index('initialJoinRequestNoticeID == notificationID') < notice_loader.index('notifiedJoinRequest = request')
assert notice_loader.index('activeOwnerID == expectedOwnerID') < notice_loader.index('notifiedJoinRequest = request')
assert 'initialJoinRequestNoticeID: initialJoinRequestNoticeID' in community
respond = section(circles_service, 'case .respondJoinRequest:\n', 'case .invite:\n')
assert 'respond_to_creator_circle_join_request_version' in respond and 'p_expected_version: expectedVersion' in respond
assert 'rows[0].profile_id == profileID' in respond and 'rows[0].membership_version > (expectedVersion ?? 0)' in respond
assert 'let other_focus: String?' in invitation_model and 'var isValid: Bool {' in invitation_model, \
    'Circle invitations must retain and validate their custom focus context.'
assert 'focusTitle(invitation.focus, other: invitation.other_focus)' in circles, \
    'The invitation card must display a Circle’s custom focus instead of the generic Other label.'
assert 'rows.allSatisfy({ $0.isValid })' in invitation_reader, \
    'Invitation rows must pass the same complete model validation before reaching the UI.'
assert 'Set(rows.map(\\.invitation_id)).count == rows.count' in invitation_reader and \
       'Set(rows.map(\\.circle_id)).count == rows.count' in invitation_reader, \
    'The bounded invitation response must not contain duplicate IDs or Circles.'
invitation_policy = declaration(
    circles_service, 'enum CreatorCircleInvitationPolicy {')
circle_date = declaration(circles_service, 'private enum CreatorCircleDate {')
assert 'CreatorCircleInvitationPolicy.isValid(' in invitation_model
assert 'CreatorCircleDate.isValid(createdAt)' in invitation_policy

policy_start = circles.index('enum CreatorCircleAccountScopePolicy {')
policy_open = circles.index('{', policy_start)
depth = 0
policy_end = None
for index in range(policy_open, len(circles)):
    if circles[index] == '{':
        depth += 1
    elif circles[index] == '}':
        depth -= 1
        if depth == 0:
            policy_end = index + 1
            break
assert policy_end is not None
policy = circles[policy_start:policy_end]
refresh_policy_start = circles.index('enum CreatorCircleMessageRefreshPolicy {')
refresh_policy_open = circles.index('{', refresh_policy_start)
depth = 0
refresh_policy_end = None
for index in range(refresh_policy_open, len(circles)):
    if circles[index] == '{':
        depth += 1
    elif circles[index] == '}':
        depth -= 1
        if depth == 0:
            refresh_policy_end = index + 1
            break
assert refresh_policy_end is not None
refresh_policy = circles[refresh_policy_start:refresh_policy_end]
resume_policy = declaration(circles, 'enum CreatorCircleResumePolicy {')
realtime_policy = declaration(circles, 'enum CreatorCircleMessageRealtimePolicy {')
invite_policy = declaration(circles, 'enum CreatorCircleInviteRequestPolicy {')
message_echo_status = declaration(circles, 'enum CreatorCircleMessageEchoStatus:')
message_echo = declaration(circles, 'struct CreatorCircleMessageEcho:')
message_echo_policy = declaration(circles, 'enum CreatorCircleMessageEchoPolicy {')
circle_action_owner_policy = declaration(
    circles_service, 'enum CreatorCircleActionOwnerPolicy {')
friend_share_policy = declaration(
    friends_service, 'enum CreatorFriendAnalyticsShareRequestPolicy {')
friend_action_policy = declaration(
    friends_service, 'enum CreatorFriendActionRequestPolicy {')
friend_mutation_owner_policy = declaration(
    friends_service, 'enum CreatorFriendMutationOwnerPolicy {')
friend_list_bucket_policy = declaration(
    friends_service, 'enum CreatorFriendListBucketPolicy {')
friend_profile_result_policy = declaration(
    friends_service, 'enum CreatorFriendProfileResultPolicy {')
friend_search_context = declaration(
    friends_service, 'enum CreatorFriendSearchRequestContext {')
create_form_policy = declaration(
    circles_service, 'enum CreatorCircleCreateFormPolicy {')
channel_limit_policy = declaration(
    circles, 'enum CreatorCircleChannelLimitPolicy {')
channel_controls = declaration(circles, 'private func channelControls(_ room: CreatorCircleRoom) -> some View {')
add_channel_button = declaration(circles, 'private func addChannelButton(_ room: CreatorCircleRoom) -> some View {')
assert 'channels.filter { $0.state == "active" }.count' in circles, \
    'The channel ceiling must count active channels only, including seeded Main chat and Announcements.'
assert 'CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: activeChannelCount)' in channel_controls
assert 'CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: activeChannelCount)' in add_channel_button
assert 'This Circle has reached its five-channel limit.' in channel_controls
assert 'v_active_count >= 5' in channel_limit_sql and "channel.state = 'active'" in channel_limit_sql, \
    'The database trigger must reject the sixth active channel and permit archived channels to be excluded.'
assert 'channel.id <> new.id' in channel_limit_sql and 'for update' in channel_limit_sql, \
    'The database trigger must exclude the row being updated and serialize changes per Circle.'
invite_policy_update = declaration(
    circles_service, 'enum CreatorCircleInvitePolicyUpdatePolicy {')
invitation_policy = declaration(
    circles_service, 'enum CreatorCircleInvitationPolicy {')
circle_date = declaration(circles_service, 'private enum CreatorCircleDate {')
joined_declarations = '\n\n'.join(declaration(circles_service, name) for name in (
    'enum CreatorCircleFocus:',
    'enum CreatorCircleVisibility:',
    'struct CreatorCircle:',
    'struct CreatorJoinedCircleCursor:',
    'struct CreatorJoinedCirclePage {',
    'enum CreatorCircleServiceError:',
))
text_limit = declaration(
    circles_service, 'enum CreatorCircleTextLimit {')
Path(sys.argv[7]).write_text('''import Foundation\n\n''' + policy + '\n\n' + refresh_policy
    + '\n\n' + resume_policy + '\n\n' + realtime_policy + '\n\n' + friend_share_policy
    + '\n\n' + friend_action_policy + '\n\n' + friend_mutation_owner_policy
    + '\n\n' + friend_list_bucket_policy + '\n\n' + friend_profile_result_policy
    + '\n\n' + declaration(friends_service, 'struct CreatorFriendNoticeRoute:')
    + '\n\n' + friend_search_context
    + '\n\n' + text_limit + '\n\n' + circle_date + '\n\n' + invitation_policy
    + '\n\n' + create_form_policy + '\n\n' + invite_policy_update + '\n\n' + invite_policy
    + '\n\n' + circle_role + '\n\n' + controls_helper + '\n\n' + member_model
    + '\n\n' + joined_declarations
    + '\n\n' + declaration(circles_service, 'struct CreatorCircleRoom:')
    + '\n\n' + declaration(circles_service, 'struct CreatorCircleChannel:')
    + '\n\n' + declaration(circles_service, 'struct CreatorCircleRoomAccess:')
    + '\n\n' + join_request_model + '\n\n' + join_request_page
    + '\n\n' + declaration(circles_service, 'struct CreatorCircleNotifiedJoinRequest:')
    + '\n\n' + declaration(circles_service, 'private func isValidCircleApplicantIdentity(')
    + '\n\n' + declaration(circles_service, 'struct CreatorCircleJoinRequestCursor:')
    + '\n\n' + declaration(circles_service, 'enum CreatorCircleOperation:')
    + '\n\n' + declaration(circles_service, 'struct CreatorCircleActionAttempt:')
    + '\n\n' + circle_action_owner_policy + '\n\n' + message_echo_status
    + '\n\n' + channel_limit_policy
    + '\n\n' + message_echo + '\n\n' + message_echo_policy + '''

struct CircleTestMessage: Identifiable, Equatable {
    let id: Int
    let body: String
}

@main enum CreatorCircleWorkspacePolicyTests {
    static func main() throws {
        let connectionID = UUID()
        let exactRequest = CreatorFriendNoticeRoute(eventID: UUID(), connectionID: connectionID, bucket: "incoming")
        precondition(exactRequest.matches(connectionID: connectionID, state: "pending", direction: "incoming", version: 2))
        precondition(!exactRequest.matches(connectionID: connectionID, state: "accepted", direction: "friends", version: 3))
        precondition(!exactRequest.matches(connectionID: UUID(), state: "pending", direction: "incoming", version: 2))
        precondition(!exactRequest.matches(connectionID: connectionID, state: "pending", direction: "incoming", version: 0))
        let exactAccepted = CreatorFriendNoticeRoute(eventID: UUID(), connectionID: connectionID, bucket: "friends")
        precondition(exactAccepted.matches(connectionID: connectionID, state: "accepted", direction: "friends", version: 3))
        precondition(!exactAccepted.matches(connectionID: connectionID, state: "pending", direction: "incoming", version: 4))
        try checkJoinedCirclePages()
        try checkJoinRequestPages()
        try checkMountedRoomAccess()
        let notifiedRequest = CreatorCircleNotifiedJoinRequest(
            profile_id: UUID(), display_name: "Circle applicant", handle: "applicant", membership_version: 4
        )
        precondition(notifiedRequest.isValid)
        precondition(!CreatorCircleNotifiedJoinRequest(
            profile_id: UUID(), display_name: "Circle applicant", handle: "applicant", membership_version: 0
        ).isValid)
        precondition(!CreatorCircleNotifiedJoinRequest(
            profile_id: UUID(), display_name: " ", handle: "applicant", membership_version: 4
        ).isValid)
        precondition(CreatorCircleCreateFormPolicy.sanitizePurposeInput("Learn\\n and share")
            == "Learn  and share")
        precondition(CreatorCircleCreateFormPolicy.isValid(
            name: "Creator circle", focus: "shop", otherFocus: nil,
            purpose: "Learn together", visibility: "public", invitePolicy: "managers_only"))
        precondition(CreatorCircleCreateFormPolicy.isValid(
            name: "Creator circle", focus: "other", otherFocus: "Film",
            purpose: CreatorCircleCreateFormPolicy.sanitizePurposeInput("Learn\\nand share"),
            visibility: "private", invitePolicy: "members"))
        let invitationDate = "2026-11-22T12:00:00Z"
        precondition(CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "other", otherFocus: "Live video",
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(CreatorCircleInvitationPolicy.isValid(
            circleName: "UGC creators", focus: "ugc", otherFocus: nil,
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: " Live creators", focus: "other", otherFocus: "Live video",
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "other", otherFocus: "Live\\nvideo",
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "other", otherFocus: "Live video",
            purpose: "Share production tips.\\n", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "other", otherFocus: "Live video",
            purpose: "Share production tips.", inviterHandle: "circle\\nowner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "UGC creators", focus: "ugc", otherFocus: "Live video",
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "other", otherFocus: nil,
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "unknown", otherFocus: nil,
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: invitationDate))
        precondition(!CreatorCircleInvitationPolicy.isValid(
            circleName: "Live creators", focus: "other", otherFocus: "Live video",
            purpose: "Share production tips.", inviterHandle: "circle_owner",
            createdAt: "not-a-timestamp"))
        let memberID = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
        let validMember = CreatorCircleMember(
            profile_id: memberID, handle: "member", display_name: "Circle Member",
            avatar_path: nil, role: .member, joined_at: invitationDate)
        precondition(validMember.isValid, "A member row with a valid server timestamp should be accepted.")
        precondition(!CreatorCircleMember(
            profile_id: memberID, handle: "member", display_name: "Circle Member",
            avatar_path: nil, role: .member, joined_at: nil).isValid,
            "A member row without its server-required joined timestamp must fail closed.")
        precondition(!CreatorCircleMember(
            profile_id: memberID, handle: "member", display_name: "Circle Member",
            avatar_path: nil, role: .member, joined_at: "not-a-timestamp").isValid,
            "A malformed membership timestamp must fail closed.")
        precondition(!CreatorCircleMember(
            profile_id: memberID, handle: "member", display_name: "  ",
            avatar_path: nil, role: .member, joined_at: invitationDate).isValid,
            "Blank member display names must fail closed.")
        let validJoinRequest = CreatorCircleJoinRequest(
            profile_id: memberID, handle: "member", display_name: "Circle Member",
            avatar_path: nil, rank_name: "Starter", mutual_friend_count: 0,
            requested_at: invitationDate)
        precondition(validJoinRequest.isValid)
        precondition(!CreatorCircleJoinRequest(
            profile_id: memberID, handle: "member", display_name: "Circle Member",
            avatar_path: nil, rank_name: "   ", mutual_friend_count: 0,
            requested_at: invitationDate).isValid,
            "Blank rank labels must fail closed before moderators see them.")
        precondition(!CreatorCircleJoinRequest(
            profile_id: memberID, handle: "member", display_name: "Circle Member",
            avatar_path: nil, rank_name: "New\\nRank", mutual_friend_count: 0,
            requested_at: invitationDate).isValid,
            "Control characters in rank labels must fail closed.")
        precondition(!CreatorCircleCreateFormPolicy.isValid(
            name: "Creator circle", focus: "shop", otherFocus: nil,
            purpose: "Learn\\ntogether", visibility: "public", invitePolicy: "managers_only"))
        precondition(!CreatorCircleCreateFormPolicy.isValid(
            name: "Creator circle", focus: "other", otherFocus: "X",
            purpose: "Learn together", visibility: "public", invitePolicy: "managers_only"))
        precondition(!CreatorCircleCreateFormPolicy.isValid(
            name: "Creator circle", focus: "shop", otherFocus: nil,
            purpose: "Learn together", visibility: "public", invitePolicy: "anyone"))
        precondition(CreatorCircleInvitePolicyUpdatePolicy.isValid(
            expected: "managers_only", updated: "members"))
        precondition(CreatorCircleInvitePolicyUpdatePolicy.isValid(
            expected: "members", updated: "managers_only"))
        precondition(!CreatorCircleInvitePolicyUpdatePolicy.isValid(
            expected: "managers_only", updated: "managers_only"))
        precondition(!CreatorCircleInvitePolicyUpdatePolicy.isValid(
            expected: "members", updated: "unrestricted"))
        let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let circle = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
        let channel = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
        precondition(CreatorCircleChannelLimitPolicy.maximumActiveChannels == 5)
        precondition(CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: 2),
            "The two seeded channels leave three custom active-channel slots.")
        precondition(CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: 4),
            "Four active channels may add the fifth total channel.")
        precondition(!CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: 5),
            "Five active channels must disable a sixth channel.")
        precondition(!CreatorCircleChannelLimitPolicy.canCreate(activeChannelCount: -1),
            "An invalid negative channel count must fail closed.")
        precondition(CreatorCircleAccountScopePolicy.didChangeOwner(previousOwnerID: nil, nextOwnerID: first))
        precondition(!CreatorCircleAccountScopePolicy.didChangeOwner(previousOwnerID: first, nextOwnerID: first))
        precondition(CreatorCircleAccountScopePolicy.didChangeOwner(previousOwnerID: first, nextOwnerID: second))
        precondition(CreatorCircleAccountScopePolicy.didChangeOwner(previousOwnerID: first, nextOwnerID: nil))
        precondition(CreatorCircleAccountScopePolicy.mayApplyMutationResult(
            expectedOwnerID: first, displayedOwnerID: first, activeSessionOwnerID: first))
        precondition(!CreatorCircleAccountScopePolicy.mayApplyMutationResult(
            expectedOwnerID: first, displayedOwnerID: first, activeSessionOwnerID: second))
        precondition(!CreatorCircleAccountScopePolicy.mayApplyMutationResult(
            expectedOwnerID: first, displayedOwnerID: second, activeSessionOwnerID: second))
        precondition(!CreatorCircleAccountScopePolicy.mayApplyMutationResult(
            expectedOwnerID: first, displayedOwnerID: first, activeSessionOwnerID: nil))
        precondition(CreatorCircleInviteRequestPolicy.mayContinue(
            expectedOwnerID: first, displayedOwnerID: first, activeSessionOwnerID: first,
            expectedCircleID: circle, selectedCircleID: circle))
        precondition(!CreatorCircleInviteRequestPolicy.mayContinue(
            expectedOwnerID: first, displayedOwnerID: second, activeSessionOwnerID: second,
            expectedCircleID: circle, selectedCircleID: circle))
        precondition(!CreatorCircleInviteRequestPolicy.mayContinue(
            expectedOwnerID: first, displayedOwnerID: first, activeSessionOwnerID: first,
            expectedCircleID: circle, selectedCircleID: nil))
        precondition(!CreatorCircleInviteRequestPolicy.mayContinue(
            expectedOwnerID: first, displayedOwnerID: first, activeSessionOwnerID: first,
            expectedCircleID: circle, selectedCircleID: channel))
        precondition(CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: first, activeOwnerID: first))
        precondition(!CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: first, activeOwnerID: second))
        precondition(!CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: first, activeOwnerID: nil))
        precondition(CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: first, accountVerified: true, isMutating: false))
        precondition(!CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: false, isCancelled: false,
            ownerID: first, accountVerified: true, isMutating: false))
        precondition(!CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: true, isCancelled: true,
            ownerID: first, accountVerified: true, isMutating: false))
        precondition(!CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: nil, accountVerified: true, isMutating: false))
        precondition(!CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: first, accountVerified: false, isMutating: false))
        precondition(!CreatorCircleResumePolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: first, accountVerified: true, isMutating: true))
        precondition(CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: false, isCancelled: false,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: true,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: nil, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: first, circleID: nil, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false,
            ownerID: first, circleID: circle, channelID: nil))
        precondition(CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: false,
            isSceneActive: true, isCancelled: false,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: false, isCancelled: false,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: true,
            ownerID: first, circleID: circle, channelID: channel))
        precondition(!CreatorCircleMessageRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false,
            ownerID: nil, circleID: circle, channelID: channel))
        precondition(CreatorCircleMessageRefreshPolicy.realtimeReconnectGraceNanoseconds == 5_000_000_000)
        precondition(CreatorCircleMessageRefreshPolicy.fallbackRefreshIntervalNanoseconds == 15_000_000_000)
        precondition(CreatorCircleMessageRealtimePolicy.event == "circle_messages_changed")
        precondition(CreatorCircleMessageRealtimePolicy.topic(circleID: circle, channelID: channel)
            == "circle:33333333-3333-4333-8333-333333333333:channel:44444444-4444-4444-8444-444444444444:messages")
        precondition(CreatorCircleMessageRealtimePolicy.matchesScope(
            expectedOwnerID: first, currentOwnerID: first,
            expectedCircleID: circle, currentCircleID: circle,
            expectedChannelID: channel, currentChannelID: channel))
        precondition(!CreatorCircleMessageRealtimePolicy.matchesScope(
            expectedOwnerID: first, currentOwnerID: second,
            expectedCircleID: circle, currentCircleID: circle,
            expectedChannelID: channel, currentChannelID: channel))
        precondition(!CreatorCircleMessageRealtimePolicy.matchesScope(
            expectedOwnerID: first, currentOwnerID: first,
            expectedCircleID: circle, currentCircleID: second,
            expectedChannelID: channel, currentChannelID: channel))
        precondition(!CreatorCircleMessageRealtimePolicy.matchesScope(
            expectedOwnerID: first, currentOwnerID: first,
            expectedCircleID: circle, currentCircleID: circle,
            expectedChannelID: channel, currentChannelID: nil))
        precondition(CreatorFriendListBucketPolicy.canPresentRows(
            loadedBucket: "incoming", selectedBucket: "incoming"))
        precondition(CreatorFriendListBucketPolicy.canPresentRows(
            loadedBucket: "friends", selectedBucket: "friends"))
        precondition(!CreatorFriendListBucketPolicy.canPresentRows(
            loadedBucket: "incoming", selectedBucket: "sent"))
        precondition(!CreatorFriendListBucketPolicy.canPresentRows(
            loadedBucket: nil, selectedBucket: "incoming"))
        precondition(CreatorFriendListBucketPolicy.matchesConnectionState(
            bucket: "incoming", state: "pending", direction: "incoming"))
        precondition(CreatorFriendListBucketPolicy.matchesConnectionState(
            bucket: "sent", state: "pending", direction: "sent"))
        precondition(CreatorFriendListBucketPolicy.matchesConnectionState(
            bucket: "friends", state: "accepted", direction: "friends"))
        precondition(!CreatorFriendListBucketPolicy.matchesConnectionState(
            bucket: "incoming", state: "accepted", direction: "friends"))
        precondition(!CreatorFriendListBucketPolicy.matchesConnectionState(
            bucket: "sent", state: "accepted", direction: "friends"))
        precondition(!CreatorFriendListBucketPolicy.matchesConnectionState(
            bucket: "friends", state: "pending", direction: "sent"))
        precondition(CreatorFriendProfileResultPolicy.acceptsSearchResult(
            friendshipState: "none", hasConnectionID: false))
        precondition(CreatorFriendProfileResultPolicy.acceptsSearchResult(
            friendshipState: "incoming_pending", hasConnectionID: true))
        precondition(!CreatorFriendProfileResultPolicy.acceptsSearchResult(
            friendshipState: "none", hasConnectionID: true))
        precondition(!CreatorFriendProfileResultPolicy.acceptsSearchResult(
            friendshipState: "friends", hasConnectionID: false))
        precondition(!CreatorFriendProfileResultPolicy.acceptsSearchResult(
            friendshipState: "unknown", hasConnectionID: false))
        precondition(CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "none", hasConnectionID: false,
            connectionVersion: nil, connectionDirection: nil))
        precondition(CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "friends", hasConnectionID: true,
            connectionVersion: 2, connectionDirection: "friends"))
        precondition(CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "incoming_pending", hasConnectionID: true,
            connectionVersion: 1, connectionDirection: "incoming"))
        precondition(CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "outgoing_pending", hasConnectionID: true,
            connectionVersion: 3, connectionDirection: "sent"))
        precondition(!CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "none", hasConnectionID: true,
            connectionVersion: 1, connectionDirection: "friends"))
        precondition(!CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "friends", hasConnectionID: true,
            connectionVersion: 2, connectionDirection: "incoming"))
        precondition(!CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "incoming_pending", hasConnectionID: true,
            connectionVersion: 1, connectionDirection: "sent"))
        precondition(!CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "outgoing_pending", hasConnectionID: true,
            connectionVersion: 0, connectionDirection: "sent"))
        precondition(!CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: first,
            friendshipState: "unknown", hasConnectionID: true,
            connectionVersion: 1, connectionDirection: "friends"))
        precondition(!CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: first, returnedProfileID: second,
            friendshipState: "friends", hasConnectionID: true,
            connectionVersion: 2, connectionDirection: "friends"))
        precondition(CreatorFriendListBucketPolicy.canCommitPage(
            requestedBucket: "sent", selectedBucket: "sent",
            requestGeneration: 4, currentGeneration: 4))
        precondition(!CreatorFriendListBucketPolicy.canCommitPage(
            requestedBucket: "incoming", selectedBucket: "sent",
            requestGeneration: 4, currentGeneration: 4))
        precondition(!CreatorFriendListBucketPolicy.canCommitPage(
            requestedBucket: "sent", selectedBucket: "sent",
            requestGeneration: 4, currentGeneration: 5))
        precondition(CreatorFriendSearchRequestContext.accepts(
            requestGeneration: 6, currentGeneration: 6,
            requestOwnerID: first, currentOwnerID: first, authenticatedOwnerID: first))
        precondition(!CreatorFriendSearchRequestContext.accepts(
            requestGeneration: 6, currentGeneration: 6,
            requestOwnerID: first, currentOwnerID: second, authenticatedOwnerID: first))
        precondition(!CreatorFriendSearchRequestContext.accepts(
            requestGeneration: 6, currentGeneration: 6,
            requestOwnerID: first, currentOwnerID: first, authenticatedOwnerID: second))
        precondition(!CreatorFriendSearchRequestContext.accepts(
            requestGeneration: 5, currentGeneration: 6,
            requestOwnerID: first, currentOwnerID: first, authenticatedOwnerID: first))
        precondition(!CreatorFriendSearchRequestContext.accepts(
            requestGeneration: 6, currentGeneration: 6,
            requestOwnerID: first, currentOwnerID: nil, authenticatedOwnerID: first))
        precondition(!CreatorFriendSearchRequestContext.accepts(
            requestGeneration: 6, currentGeneration: 6,
            requestOwnerID: first, currentOwnerID: first, authenticatedOwnerID: nil))
        let friend = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
        precondition(CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: first, activeOwnerID: first, suppliedOwnerID: first,
            requestGeneration: 3, activeGeneration: 3))
        precondition(CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: first, activeOwnerID: first, suppliedOwnerID: nil,
            requestGeneration: 3, activeGeneration: 3))
        precondition(!CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: second, activeOwnerID: first, suppliedOwnerID: first,
            requestGeneration: 3, activeGeneration: 3))
        precondition(!CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: first, activeOwnerID: second, suppliedOwnerID: first,
            requestGeneration: 3, activeGeneration: 3))
        precondition(!CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: first, activeOwnerID: first, suppliedOwnerID: second,
            requestGeneration: 3, activeGeneration: 3))
        precondition(!CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: second, profileID: friend,
            authenticatedOwnerID: first, activeOwnerID: first, suppliedOwnerID: first,
            requestGeneration: 3, activeGeneration: 3))
        precondition(!CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: first, activeOwnerID: first, suppliedOwnerID: first,
            requestGeneration: 2, activeGeneration: 3))
        precondition(!CreatorFriendAnalyticsShareRequestPolicy.accepts(
            attemptProfileID: friend, profileID: friend,
            authenticatedOwnerID: nil, activeOwnerID: nil, suppliedOwnerID: nil,
            requestGeneration: 3, activeGeneration: 3))
        precondition(CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: friend, expectedProfileID: friend,
            authenticatedOwnerID: first, expectedOwnerID: first, activeOwnerID: first,
            requestGeneration: 8, activeGeneration: 8))
        precondition(!CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: friend, expectedProfileID: friend,
            authenticatedOwnerID: second, expectedOwnerID: first, activeOwnerID: first,
            requestGeneration: 8, activeGeneration: 8))
        precondition(!CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: friend, expectedProfileID: friend,
            authenticatedOwnerID: first, expectedOwnerID: first, activeOwnerID: second,
            requestGeneration: 8, activeGeneration: 8))
        precondition(!CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: second, expectedProfileID: friend,
            authenticatedOwnerID: first, expectedOwnerID: first, activeOwnerID: first,
            requestGeneration: 8, activeGeneration: 8))
        precondition(!CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: friend, expectedProfileID: friend,
            authenticatedOwnerID: first, expectedOwnerID: first, activeOwnerID: first,
            requestGeneration: 7, activeGeneration: 8))
        precondition(!CreatorFriendActionRequestPolicy.accepts(
            attemptProfileID: friend, expectedProfileID: friend,
            authenticatedOwnerID: nil, expectedOwnerID: first, activeOwnerID: first,
            requestGeneration: 8, activeGeneration: 8))
        precondition(CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: first, activeOwnerID: first))
        precondition(!CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: first, activeOwnerID: second))
        precondition(!CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: first, activeOwnerID: nil))
        let older = CircleTestMessage(id: 1, body: "older")
        let updated = CircleTestMessage(id: 2, body: "redacted")
        let newest = CircleTestMessage(id: 3, body: "newest")
        let added = CircleTestMessage(id: 4, body: "added")
        let merged = CreatorCircleMessageRefreshPolicy.mergeLatestPage(
            current: [older, CircleTestMessage(id: 2, body: "before"), newest],
            latest: [updated, newest, added])
        precondition(merged.messages == [older, updated, newest, added])
        precondition(!merged.canAdvanceCursor)
        let firstPage = CreatorCircleMessageRefreshPolicy.mergeLatestPage(
            current: [], latest: [newest, added])
        precondition(firstPage.messages == [newest, added])
        precondition(firstPage.canAdvanceCursor)
        let confirmedMessageID = UUID()
        let echo = CreatorCircleMessageEcho(
            ownerID: first, circleID: circle, channelID: channel,
            requestID: UUID(), body: "A message confirmed after retry",
            serverMessageID: confirmedMessageID, status: .sent)
        let latestPageIDs: Set<UUID> = [UUID()]
        precondition(!CreatorCircleMessageEchoPolicy.shouldClear(
            serverMessageID: echo.serverMessageID, visibleMessageIDs: latestPageIDs))
        let olderPageIDs: Set<UUID> = [confirmedMessageID]
        precondition(CreatorCircleMessageEchoPolicy.shouldClear(
            serverMessageID: echo.serverMessageID,
            visibleMessageIDs: latestPageIDs.union(olderPageIDs)))
        print("Creator Circle channel-limit and account-scope policy checks passed.")
    }

    static func checkMountedRoomAccess() throws {
        let circleID = UUID()
        let room: [String: Any] = [
            "circle_id": circleID.uuidString, "name": "Creator Circle", "focus": "ugc",
            "purpose": "Share creative work", "visibility": "private", "invite_policy": "managers_only",
            "state": "active", "owner_profile_id": UUID().uuidString, "owner_handle": "creator",
            "owner_display_name": "QA Creator", "member_count": 2,
        ]
        let main = ["channel_id": UUID().uuidString, "name": "Main chat", "kind": "main", "state": "active"]
        let archived = ["channel_id": UUID().uuidString, "name": "Old work", "kind": "custom", "state": "archived"]

        func decode(_ role: String, channels: [[String: String]], room: [String: Any]) throws -> CreatorCircleRoomAccess {
            let data = try JSONSerialization.data(withJSONObject: [
                "room": room, "viewer_role": role, "channels": channels,
            ])
            return try JSONDecoder().decode(CreatorCircleRoomAccess.self, from: data)
        }

        let legacyModerator = try decode("moderator", channels: [main, archived], room: room)
        precondition(legacyModerator.isValid(for: circleID) && legacyModerator.room.visibility_revision == nil,
                     "Older room-access responses without a visibility revision remain readable.")
        var revisedRoom = room
        let revision = UUID()
        revisedRoom["visibility_revision"] = revision.uuidString
        let moderator = try decode("moderator", channels: [main, archived], room: revisedRoom)
        precondition(moderator.room.visibility_revision == revision,
                     "New room-access responses preserve the opaque visibility revision.")
        precondition(moderator.isValid(for: circleID))
        precondition(!moderator.isValid(for: UUID()))
        let member = try decode("member", channels: [main], room: revisedRoom)
        precondition(member.isValid(for: circleID))
        let archivedForMember = try decode("member", channels: [main, archived], room: revisedRoom)
        precondition(!archivedForMember.isValid(for: circleID))
        let duplicate = try decode("moderator", channels: [main, main], room: revisedRoom)
        precondition(!duplicate.isValid(for: circleID))
    }

    static func checkJoinRequestPages() throws {
        let requestedAt = "2026-11-25T12:00:00.123456+00:00"
        let rows = (0...CreatorCircleJoinRequestPage.size).map { _ in
            CreatorCircleJoinRequest(profile_id: UUID(), handle: "applicant", display_name: "Applicant",
                avatar_path: nil, rank_name: "Rising", mutual_friend_count: 0,
                requested_at: requestedAt, membership_version: 3)
        }.sorted { $0.profile_id.uuidString < $1.profile_id.uuidString }
        let first = try CreatorCircleJoinRequestPage(rows: rows, after: nil)
        precondition(first.requests.count == CreatorCircleJoinRequestPage.size)
        precondition(first.nextCursor == CreatorCircleJoinRequestCursor(
            requestedAt: requestedAt, profileID: first.requests.last!.profile_id))
        let last = try CreatorCircleJoinRequestPage(rows: Array(rows.suffix(1)), after: first.nextCursor)
        precondition(last.requests.map(\\.profile_id) == [rows.last!.profile_id] && last.nextCursor == nil)
        precondition((try? CreatorCircleJoinRequestPage(rows: [rows[0], rows[0]], after: nil)) == nil)
        precondition((try? CreatorCircleJoinRequestPage(rows: [first.requests.last!], after: first.nextCursor)) == nil)
        precondition((try? CreatorCircleJoinRequestPage(rows: [rows[0]], after: first.nextCursor)) == nil)
        precondition((try? CreatorCircleJoinRequestPage(rows: [rows[1], rows[0]], after: nil)) == nil)
        let equivalentBoundary = CreatorCircleJoinRequestCursor(
            requestedAt: "2026-11-25T13:00:00.123456+01:00", profileID: first.requests.last!.profile_id)
        precondition((try? CreatorCircleJoinRequestPage(rows: [first.requests.last!], after: equivalentBoundary)) == nil)
        _ = try CreatorCircleJoinRequestPage(rows: Array(rows.suffix(1)), after: equivalentBoundary)
        let reapplied = CreatorCircleJoinRequest(
            profile_id: first.requests.last!.profile_id, handle: "applicant", display_name: "Applicant",
            avatar_path: nil, rank_name: "Rising", mutual_friend_count: 0,
            requested_at: "2026-11-25T12:00:00.123457+00:00", membership_version: 4)
        let updated = try CreatorCircleJoinRequestPage(rows: [reapplied], after: first.nextCursor)
        precondition(updated.requests.first?.membership_version == 4)
        let wireJSON = """
            {"profile_id":"\\(rows[0].profile_id)","handle":"applicant","display_name":"Applicant",
             "membership_version":3,"requested_at":"\\(requestedAt)","rank_name":"Rising","mutual_friend_count":0}
            """
        let wireRow = try JSONDecoder().decode(CreatorCircleJoinRequest.self, from: Data(wireJSON.utf8))
        precondition(wireRow.isValid && wireRow.membership_version == 3 && wireRow.avatar_path == nil)
        var legacyRow = rows[0]
        legacyRow.membership_version = nil
        precondition((try? CreatorCircleJoinRequestPage(rows: [legacyRow], after: nil)) == nil)
        let legacy = try CreatorCircleJoinRequestPage(rows: [legacyRow], after: nil, legacy: true)
        precondition(legacy.requests.count == 1 && legacy.nextCursor == nil)
        var invalidRow = rows[0]
        invalidRow.membership_version = 0
        precondition((try? CreatorCircleJoinRequestPage(rows: [invalidRow], after: nil)) == nil)

        let attempt = CreatorCircleActionAttempt.joinRequestResponse(
            circleID: UUID(), profileID: rows[0].profile_id, action: "approve",
            expectedVersion: rows[0].membership_version)
        let saved = try JSONEncoder().encode(attempt)
        let restored = try JSONDecoder().decode(CreatorCircleActionAttempt.self, from: saved)
        precondition(restored == attempt && restored.expectedMembershipVersion == 3)
        var olderRecord = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        olderRecord.removeValue(forKey: "expectedMembershipVersion")
        let older = try JSONDecoder().decode(
            CreatorCircleActionAttempt.self, from: JSONSerialization.data(withJSONObject: olderRecord))
        precondition(older.requestID == attempt.requestID && older.expectedMembershipVersion == nil)
    }

    static func checkJoinedCirclePages() throws {
        let joinedAt = "2026-11-25T12:00:00.123456+00:00"
        func memberCircle(state: String = "active", membership: String = "member") -> CreatorCircle {
            CreatorCircle(circle_id: UUID(), name: "Older private circle", focus: .shop,
                other_focus: nil, purpose: "Share work", visibility: .private,
                invite_policy: "managers_only", member_count: 2, my_state: membership,
                my_role: membership == "member" ? .member : nil, can_join: false,
                state: state, joined_at: joinedAt)
        }
        let rows = (0..<CreatorJoinedCirclePage.size).map { _ in memberCircle() } + [
            memberCircle(state: "closed")
        ]
        let first = try CreatorJoinedCirclePage(rows: rows, before: nil)
        precondition(first.circles.count == CreatorJoinedCirclePage.size)
        precondition(first.nextCursor == CreatorJoinedCircleCursor(
            joinedAt: joinedAt, circleID: rows[CreatorJoinedCirclePage.size - 1].circle_id))
        let last = try CreatorJoinedCirclePage(rows: Array(rows.suffix(1)), before: first.nextCursor)
        precondition(last.circles.first?.state == "closed" && last.nextCursor == nil)
        precondition((try? CreatorJoinedCirclePage(rows: [rows[0], rows[0]], before: nil)) == nil)
        precondition((try? CreatorJoinedCirclePage(
            rows: Array(rows.dropFirst()), before: first.nextCursor)) == nil)
        precondition((try? CreatorJoinedCirclePage(
            rows: [memberCircle(membership: "requested")], before: nil)) == nil)
        precondition((try? CreatorJoinedCirclePage(
            rows: [memberCircle(state: "pending")], before: nil)) == nil)
    }
}
''')
print("Creator Community and Circle presentation contracts passed.")
PY

"$swift_compiler" -sdk "$macos_sdk" -parse-as-library \
    "$test_dir/AccountScopePolicyTests.swift" -o "$test_dir/account-scope-tests"
"$test_dir/account-scope-tests"

"$swift_compiler" -sdk "$macos_sdk" -swift-version 6 -parse-as-library \
    "$test_dir/CircleVisibilityRefreshTests.swift" -o "$test_dir/visibility-refresh-tests"
"$test_dir/visibility-refresh-tests"
