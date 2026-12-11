#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-product-analytics-routes.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/ProductAnalyticsService.swift"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

printf '%s\n' 'import Foundation' > "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsRole: /,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsRouteKey: /,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsEventName: /,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsNestedRoutePolicy {/,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsOwnerPolicy {/,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsPreferenceRefreshPolicy {/,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"
sed -n '/^enum ProductAnalyticsRealtimeContract {/,/^}/p' "$source" >> "$test_dir/AnalyticsRouteModels.swift"

"$swift_compiler" -frontend -parse \
    "$repo_root/ios/Cosign/Sources/ProductAnalyticsService.swift" \
    "$repo_root/ios/Cosign/Sources/ProductAnalyticsSettingsView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift" \
    "$repo_root/ios/Cosign/Sources/DealConversationView.swift" \
    "$repo_root/ios/Cosign/Sources/CampaignRoomView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorBoardView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorDealsView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorCommunityView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorTrainingView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorFriendConversationView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandApplicantsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandContractsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift" \
    "$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift" \
    "$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift" \
    "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift" \
    "$repo_root/ios/Cosign/Sources/DealDeliverablesView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorProfileAccountsView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandBillingView.swift"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$test_dir/AnalyticsRouteModels.swift" \
    "$repo_root/ios/tests/product-analytics-routes/ProductAnalyticsRouteTests.swift" \
    -o "$test_dir/analytics-route-tests"
"$test_dir/analytics-route-tests"

python3 - "$repo_root" <<'PY'
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
service = (root / "ios/Cosign/Sources/ProductAnalyticsService.swift").read_text()
assert "static func recordPageView(" in service
assert "expectedActorID: UUID" in service[service.index("static func recordPageView("):service.index("static func record(", service.index("static func recordPageView("))]
assert "expectedActorID: expectedActorID" in service[service.index("static func recordPageView("):service.index("static func record(", service.index("static func recordPageView("))]
page_view_calls = []
for path in (root / "ios/Cosign/Sources").glob("*.swift"):
    lines = path.read_text().splitlines()
    for index, line in enumerate(lines):
        if "ProductAnalyticsService.recordPageView(" not in line:
            continue
        page_view_calls.append((path, index, line))
        assert (
            "expectedActorID: analyticsOwnerID" in line
            or (path.name == "BrandBillingView.swift" and "expectedActorID: expectedOwnerID" in line)
        ), \
            f"Route view is not pinned to its captured owner: {path}:{index + 1}"
        owner_guard = " ".join(lines[max(0, index - 2):index])
        assert (
            re.search(r"(?:\b(?:if|guard)|,)\s+let analyticsOwnerID = ProductAnalyticsService\.currentAuthenticatedActorID\b", owner_guard)
            or (
                path.name == "BrandBillingView.swift"
                and "guard surface == .billingPreview, let expectedOwnerID" in owner_guard
                and "expectedActorID: expectedOwnerID" in line
            )
        ), f"Route owner must be captured before the asynchronous analytics task: {path}:{index + 1}"
assert len(page_view_calls) == 22, f"Unexpected native page-view coverage count: {len(page_view_calls)}"

checks = {
    "ios/Cosign/Sources/CreatorBoardView.swift": (
        "recordPageView(.creatorBoard, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CreatorDealsView.swift": (
        "recordPageView(.creatorDeals, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CreatorCommunityView.swift": (
        "recordPageView(.creatorCommunity, expectedActorID: analyticsOwnerID)",
        "recordPageView(.creatorFriendProfile, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CreatorTrainingView.swift": (
        "recordPageView(.creatorTraining, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CreatorDealWorkspaceView.swift": (
        "recordPageView(.creatorDealDetail, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/DealConversationView.swift": (
        "ProductAnalyticsNestedRoutePolicy.dealConversation(",
        "isCreator: role == .creator",
        "recordPageView(route, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CampaignRoomView.swift": (
        "ProductAnalyticsNestedRoutePolicy.campaignRoom(",
        "isBrand: workspaceID != nil",
        "recordPageView(route, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CreatorFriendConversationView.swift": (
        "recordPageView(.creatorFriendMessages, expectedActorID: analyticsOwnerID)",
    ),
}
for filename, expected_values in checks.items():
    source = (root / filename).read_text()
    for expected in expected_values:
        assert expected in source, f"Missing nested page-view event in {filename}: {expected}"
print("Native nested screen page-view wiring checks passed.")

brand_desk = (root / "ios/Cosign/Sources/RoleDeskViews.swift").read_text()
brand_desk = brand_desk[brand_desk.index("struct BrandDeskView: View {"):]
brand_desk = brand_desk[:brand_desk.index("private var brandHomeHero: some View {")]
for expected in (
    ".onAppear { recordAnalyticsPageView() }",
    ".onChange(of: path)",
    "case .campaigns: .brandCampaigns",
    "case .creators: .brandCreators",
    "case .contracts: nil",
    "case .inbox: .brandInbox",
    "case .referrals: .brandReferrals",
    "case .publicProfile: .brandPublicProfile",
    "case .notifications: .brandNotifications",
    "case .profile: .brandProfileSettings",
    "case .none: .brandDesk",
    "recordPageView(route, expectedActorID: analyticsOwnerID)",
):
    assert expected in brand_desk, f"Missing Brand desk route analytics wiring: {expected}"
assert "BrandContractsView records its own appearance" in brand_desk, \
    "The Brand contracts route must be counted from its reusable native view."

contracts = (root / "ios/Cosign/Sources/BrandContractsView.swift").read_text()
assert ".onAppear {\n            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }\n            Task { await ProductAnalyticsService.recordPageView(.brandContracts, expectedActorID: analyticsOwnerID) }\n        }" in contracts, \
    "Every native Brand contracts entry point must record a consent-gated page view."

for filename, expected_values in {
    "ios/Cosign/Sources/BrandCampaignsView.swift": ("recordPageView(.brandCampaigns, expectedActorID: analyticsOwnerID)",),
    "ios/Cosign/Sources/BrandCreatorDiscoveryView.swift": ("recordPageView(.brandCreators, expectedActorID: analyticsOwnerID)",),
    "ios/Cosign/Sources/BrandPrivateInboxView.swift": ("recordPageView(.brandInbox, expectedActorID: analyticsOwnerID)",),
    "ios/Cosign/Sources/BrandApplicantsView.swift": ("recordPageView(.brandApplicants, expectedActorID: analyticsOwnerID)",),
    "ios/Cosign/Sources/BrandCampaignDraftEditorView.swift": ("recordPageView(.brandCampaignEditor, expectedActorID: analyticsOwnerID)",),
    "ios/Cosign/Sources/DealConversationView.swift": (
        "ProductAnalyticsNestedRoutePolicy.dealConversation(",
        "isCreator: role == .creator",
        "recordPageView(route, expectedActorID: analyticsOwnerID)",
    ),
    "ios/Cosign/Sources/CampaignRoomView.swift": (
        "ProductAnalyticsNestedRoutePolicy.campaignRoom(",
        "isBrand: workspaceID != nil",
        "recordPageView(route, expectedActorID: analyticsOwnerID)",
    ),
}.items():
    source = (root / filename).read_text()
    for expected in expected_values:
        assert expected in source, f"Missing Brand route analytics wiring in {filename}: {expected}"
print("All registered native Brand route categories have page-view wiring.")

campaign_room = (root / "ios/Cosign/Sources/CampaignRoomView.swift").read_text()
assert "ProductAnalyticsService.record(\n                    .campaignRoomMessageSent," in campaign_room, \
    "Native campaign-room sends must use the server-allowlisted campaign-room event."
assert ".dealMessageSent," not in campaign_room, \
    "Native campaign-room sends must stay distinct from deal-chat messages."

analytics_migrations = []
for path in sorted((root / "supabase/migrations").glob("*.sql")):
    source = path.read_text()
    if re.search(r"function\s+public\.record_my_product_analytics_event\s*\(", source, re.I):
        analytics_migrations.append((path.name, source))
assert analytics_migrations, "The product analytics event RPC migration must exist."
latest_analytics_migration_name, latest_analytics_migration = analytics_migrations[-1]
event_block = re.search(
    r"p_event_name not in\s*\((.*?)\)\s+or p_route_key not in",
    latest_analytics_migration,
    re.S,
)
route_block = re.search(
    r"p_route_key not in\s*\((.*?)\)\s+or\s+\(p_role",
    latest_analytics_migration,
    re.S,
)
assert event_block and route_block, \
    f"Could not read the current analytics event/route allowlists from {latest_analytics_migration_name}."
route_enum = service.split("enum ProductAnalyticsRouteKey:", 1)[1].split("fileprivate var role", 1)[0]
event_enum = service.split("enum ProductAnalyticsEventName:", 1)[1].split("fileprivate struct ProductAnalyticsPreferenceRecord", 1)[0]
swift_routes = set(re.findall(r'^\s*case\s+\w+\s*=\s*"([^"]+)"', route_enum, re.M))
swift_events = set(re.findall(r'^\s*case\s+\w+\s*=\s*"([^"]+)"', event_enum, re.M))
sql_routes = set(re.findall(r"'([a-z_]+)'", route_block.group(1)))
sql_events = set(re.findall(r"'([a-z_]+)'", event_block.group(1)))
assert swift_routes == sql_routes, \
    f"Native analytics route keys drifted from {latest_analytics_migration_name}: app-only={sorted(swift_routes-sql_routes)}, SQL-only={sorted(sql_routes-swift_routes)}"
assert swift_events == sql_events, \
    f"Native analytics events drifted from {latest_analytics_migration_name}: app-only={sorted(swift_events-sql_events)}, SQL-only={sorted(sql_events-swift_events)}"
print(f"Native analytics events/routes match {latest_analytics_migration_name}.")

community = (root / "ios/Cosign/Sources/CreatorCommunityView.swift").read_text()
shared_analytics = community[community.index("private struct CreatorFriendSharedAnalyticsView: View {"):]
assert "recordPageView(.creatorFriendSharedAnalytics, expectedActorID: analyticsOwnerID)" in shared_analytics, \
    "Shared analytics visits must be measured as their own consent-gated route."

applicants = (root / "ios/Cosign/Sources/BrandApplicantsView.swift").read_text()
start = applicants.index("@MainActor private func sendAccept(")
end = applicants.index("    private func acceptanceGateMessage(", start)
accept = applicants[start:end]
rpc = accept.index("let dealID = try await BrandApplicantsService.accept(attempt)")
current_guard = accept.index("guard decisionResponseIsCurrent(", rpc)
analytics = accept.index(".campaignApplicationAccepted", current_guard)
apply = accept.index("confirmAcceptance(savedAttempt)", current_guard)
confirm = applicants[applicants.index("@MainActor private func confirmAcceptance("):start]
assert "let applicationID = attempt.applicationID" in confirm and "applyDecision(.accepted, to: applicationID)" in confirm
assert rpc < current_guard < apply < analytics, \
    "Acceptance analytics must follow the confirmed RPC and current-owner response guard."
assert "at: .brandApplicants" in accept[analytics:]
assert "eventID: attempt.requestID" in accept[analytics:]
assert "expectedActorID: actorID" in accept[analytics:]
assert accept.count(".campaignApplicationAccepted") == 1, \
    "The event must be queued from only the confirmed accept branch."
assert "application_id:" not in accept[analytics:] and "deal_id:" not in accept[analytics:], \
    "Acceptance analytics must not include record identifiers."
print("Native confirmed Brand acceptance analytics wiring checks passed.")

deliverables = (root / "ios/Cosign/Sources/DealDeliverablesView.swift").read_text()
review = deliverables[deliverables.index("@MainActor private func review("):deliverables.index("@MainActor private func recordReviewAnalyticsIfRelevant(")]
confirmed_rpc = review.index("let result = try await DealDeliverablesService.performReview(")
direct_event = review.index("recordReviewAnalyticsIfRelevant(", confirmed_rpc)
assert confirmed_rpc < direct_event, \
    "Native review analytics must follow the validated review RPC result."
confirmed_history = review.index("if DealDeliverablesService.confirms(attempt, in: latest)")
recovered_event = review.index("recordReviewAnalyticsIfRelevant(", confirmed_history)
assert confirmed_history < recovered_event, \
    "Uncertain native reviews may be tracked only after saved history confirms them."
event_helper = deliverables[deliverables.index("@MainActor private func recordReviewAnalyticsIfRelevant("):deliverables.index("@MainActor private func discardSavedReview(")]
assert "guard role == .brand" in event_helper
assert "eventID: attempt.requestID" in event_helper
assert "guard currentSessionIdentity == session else { return }" in event_helper
assert "expectedActorID: session.ownerID" in event_helper
assert "at: .brandDealMessages" in event_helper
assert "feedback" not in event_helper and "dealID" not in event_helper, \
    "Review analytics must not include free text or record identifiers."
print("Native confirmed Brand deliverable outcome analytics wiring checks passed.")

analytics_service = (root / "ios/Cosign/Sources/ProductAnalyticsService.swift").read_text()
assert analytics_service.count("CosignBackend.client(accessToken: session.accessToken)") == 3, \
    "Preference reads, preference saves, and event writes must pin the captured session token."
assert "try await requestClient.auth.user()" not in analytics_service
assert "let _: Bool = try await requestClient" in analytics_service, \
    "Event dispatch must use the token-pinned request client."
assert analytics_service.count("ProductAnalyticsOwnerPolicy.canApplyResponse(") >= 3, \
    "Preference reads/saves and event preflight must reject stale owner results."
assert "preferenceCacheMaxAge: TimeInterval = 30" in analytics_service, \
    "A cached opt-in must expire promptly if another device changes the saved preference."
assert "static func invalidatePreference(actorID: UUID)" in analytics_service
assert "ProcessInfo.processInfo.systemUptime" in analytics_service, \
    "Preference-cache freshness must use monotonic process uptime."
print("Native analytics request owner-fencing source checks passed.")

collect = analytics_service[analytics_service.index("static func record("):
                            analytics_service.index("enum ProductAnalyticsError:")]
collection_gate = collect.index("guard CosignBackend.productAnalyticsCollectionEnabled else { return }")
auth_start = collect.index("let authClient = try CosignBackend.client")
preference_read = collect.index('.rpc("get_my_product_analytics_preference")')
consent_gate = collect.index("guard preference.enabled, preference.actorID == actorID else { return }")
event_write = collect.index('.rpc("record_my_product_analytics_event"')
assert collection_gate < auth_start < preference_read < consent_gate < event_write, \
    "The build gate must block collection before auth or reads; an eligible build still requires current owner consent."
backend = (root / "ios/Cosign/Sources/CosignBackend.swift").read_text()
collection_adapter = backend.split("static var productAnalyticsCollectionEnabled: Bool {", 1)[1].split("\n    }", 1)[0]
assert "NativeProductAnalyticsCollection.isEnabled(" in collection_adapter
assert "backendConfigured: (try? configuration.get()) != nil" in collection_adapter

load = analytics_service[analytics_service.index("static func loadPreference("):
                         analytics_service.index("static func savePreference(")]
save = analytics_service[analytics_service.index("static func savePreference("):
                         analytics_service.index("static func recordPageView(")]
assert '.rpc("get_my_product_analytics_preference")' in load
assert all("productAnalyticsCollectionEnabled" not in method for method in (load, save)), \
    "The collection switch must not block account consent reads or writes."
assert save.index('.rpc("save_my_product_analytics_preference"') < save.index(
    '.rpc("get_my_product_analytics_preference")') < save.index('return ProductAnalyticsPreferenceSaveResult(')
assert 'p_request_id: requestID' in save and 'cache(' not in save, \
    "An exact replay must use the same request ID and cannot refresh the analytics cache from its receipt."

creator_routes = (
    "creator_daily_featured", "creator_public_profile", "creator_referrals",
    "creator_calendar", "creator_wallet", "creator_performance", "creator_rank_path",
    "creator_quests", "creator_usage_analytics", "creator_profile_settings",
    "creator_social_accounts",
)
brand_routes = ("brand_billing", "brand_profile_settings", "brand_referrals", "brand_public_profile")
routes_migration = (root / "supabase/migrations/20261111000200_product_analytics_creator_workspace_routes.sql").read_text()
for route in (*creator_routes, *brand_routes):
    assert routes_migration.count(f"'{route}'") == 2, \
        f"Route must be allowlisted by both the table constraint and RPC: {route}"
print("Creator and Brand workspace subroutes are allowlisted in the table and RPC.")

analytics_settings = (root / "ios/Cosign/Sources/ProductAnalyticsSettingsView.swift").read_text()
profile_settings = (root / "ios/Cosign/Sources/ProfileEditorView.swift").read_text()
assert len(re.findall(r"NavigationLink\s*\{\s*ProductAnalyticsSettingsView\(\)", profile_settings)) == 2
assert "productAnalyticsCollectionEnabled" not in profile_settings
paused_start = analytics_settings.index("if !CosignBackend.productAnalyticsCollectionEnabled {")
paused_end = analytics_settings.index("\n                        }", paused_start)
paused_notice = analytics_settings[paused_start:paused_end]
assert 'Text("Usage collection is paused in this iOS build.")' in paused_notice
assert "Toggle(" not in paused_notice and "persist(" not in paused_notice
assert 'Toggle(isOn: $enabled)' in analytics_settings[paused_end:]
assert 'Task { await persist(next) }' in analytics_settings[paused_end:]
assert 'ProductAnalyticsService.loadPreference(' in analytics_settings and 'ProductAnalyticsService.savePreference(' in analytics_settings
print("Analytics collection is build-gated; Creator and Brand consent management is independent.")
for expected in (
    'ProductAnalyticsRealtimeContract.topic(for: ownerID)',
    'ProductAnalyticsRealtimeContract.event',
    'await refreshPreferenceFromServer(ownerID: ownerID)',
    '60_000_000_000',
    'await client.removeChannel(channel)',
):
    assert expected in analytics_settings, \
        f"Missing native preference-change propagation behavior: {expected}"
print("Native analytics preference-change Realtime and recovery checks passed.")

refresh = analytics_settings[analytics_settings.index("private func refreshPreferenceFromServer("):
                             analytics_settings.index("private func isCurrentPreferenceOwner(")]
assert 'attempt = nil' not in refresh and 'hasPendingAttempt: hasPendingAttempt' in refresh, \
    "A remote refresh cannot confirm a pending request from its value and version."
reload = analytics_settings[analytics_settings.index("private func reload("):
                            analytics_settings.index("private func watchAuthChanges(")]
assert 'attempt?.actorID == requestOwnerID ? attempt : nil' in reload and 'attempt = pendingAttempt' in reload, \
    "Reloading the same owner must preserve the original request for retry."
persist = analytics_settings[analytics_settings.index("private func persist("):]
assert 'requestID: value.requestID' in persist, "Retry must send the exact saved request ID."
assert 'let preference = result.currentPreference' in persist, \
    "After replay, the view must display the current preference instead of the original receipt."
assert 'ProductAnalyticsService.currentAuthenticatedActorID != value.actorID' in persist.split('} catch {', 1)[1], \
    "An error returning after an owner switch cannot update the old account's retry state."

migration = (root / "supabase/migrations/20261029000600_product_analytics_preference_realtime.sql").read_text()
sql_regression = (root / "supabase/tests/product_analytics_preference_realtime.sql").read_text()
for expected in (
    "cosign_product_analytics_broadcast_owner",
    "cosign_product_analytics_broadcast_owner_guard",
    "product_analytics_preference_changed",
    "realtime.send(",
    "'{}'::jsonb",
):
    assert expected in migration, f"Missing safe analytics-preference Broadcast migration rule: {expected}"
for expected in (
    "opted-in Creator event was not stored",
    "opt-out did not remove the owner’s previously stored events",
    "a broad permissive policy exposed another user’s topic",
    "anonymous user read private analytics broadcasts",
):
    assert expected in sql_regression, f"Missing preference Broadcast SQL regression: {expected}"
print("Analytics preference Broadcast migration and regression coverage checks passed.")
PY
