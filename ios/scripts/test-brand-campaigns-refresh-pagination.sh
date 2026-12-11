#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift"
service="$repo_root/ios/Cosign/Sources/BrandCampaignSummariesService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-campaigns-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum BrandCampaignSummaryPageRules {/,/^}/p' "$service"
  sed -n '/^enum BrandCampaignSummaryOwnerContext {/,/^}/p' "$service"
  sed -n '/^enum BrandCampaignRouteContextPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandCampaignAuthContextPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandCampaignMembershipPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandCampaignResumeRefreshPolicy {/,/^}/p' "$view"
} > "$test_dir/BrandCampaignSummaryPageRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandCampaignSummaryPageRules.swift" \
  "$repo_root/ios/Cosign/Tests/BrandCampaignSummaryPageRulesTests.swift" \
  -o "$test_dir/brand-campaign-page-rules-tests"
"$test_dir/brand-campaign-page-rules-tests"

python3 - "$view" "$service" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()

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
    raise AssertionError(f"Unclosed block: {marker}")

refresh = block(view, "@MainActor private func refresh()")
owner_access = block(view, "@MainActor private func refreshOwnerAccess(")
clear_unavailable = block(view, "@MainActor private func clearCampaignDataForUnavailableWorkspace()")
load_more = block(view, "@MainActor private func loadMore()")
summary_list = block(service, "static func list(")
summary_owner_access = block(view, "@MainActor private func refreshOwnerAccess(")
send_create = block(view, "@MainActor private func sendCreate()")
watch_auth = block(view, "@MainActor private func watchAuthChanges()")
reset_identity = block(view, "@MainActor private func resetForIdentityChange()")
assert ".refreshable { await refresh() }" in view
assert ".task { await watchAuthChanges() }" in view
assert "for await (event, session) in client.auth.authStateChanges" in watch_auth
assert "event == .initialSession" in watch_auth
assert "BrandCampaignAuthContextPolicy.shouldReset(" in watch_auth
assert "resetForIdentityChange()" in watch_auth
assert watch_auth.index("resetForIdentityChange()") < watch_auth.index("await refresh()")
for private_state in (
    "campaigns = []", "selected = nil", "createdCampaignID = nil",
    "pendingCreate = nil", "canManageCampaigns = false", "campaignActorID = nil",
    "campaignSearch = \"\"", "statusFilter = .all"
):
    assert private_state in reset_identity, f"Identity change must clear {private_state}"
assert "@Environment(\\.scenePhase) private var scenePhase" in view
assert '.onChange(of: scenePhase) { _, phase in' in view
assert 'BrandCampaignResumeRefreshPolicy.shouldRefresh(' in view
assert 'Task { await refresh() }' in block(view, '.onChange(of: scenePhase)')
assert "let requestWorkspaceID = workspaceID" in refresh
assert "if loadedWorkspaceID != requestWorkspaceID" in refresh
assert "workspaceID: requestWorkspaceID" in refresh
assert "acceptsRouteResponse(" in refresh
assert refresh.count("campaigns = []") == 1, "Only a workspace switch should clear cached campaigns before refresh"
assert refresh.index("let page = try await BrandCampaignSummariesService.list") < refresh.index("campaigns = page.campaigns")
assert "refreshFailed = !campaigns.isEmpty" in refresh
assert "loadingMore = false" in refresh, "Refresh must invalidate an in-flight pagination spinner"
assert "campaignMembershipActive, !campaignAccessCheckFailed" in refresh, \
    "Do not request or display campaign summaries before confirming active workspace membership."
assert "guard let requestOwnerID = campaignActorID" in refresh
assert "workspaceID: requestWorkspaceID, ownerID: requestOwnerID" in refresh
assert "workspaceID requestedWorkspaceID" in owner_access
assert "let session = try await authClient.auth.session" in summary_owner_access
assert "let requestClient = try CosignBackend.client(accessToken: session.accessToken)" in summary_owner_access
assert '.eq("workspace_id", value: requestedWorkspaceID.uuidString)' in summary_owner_access
assert "let activeOwnerID = try? await authClient.auth.session.user.id" in summary_owner_access
assert "BrandCampaignSummaryOwnerContext.matches(" in summary_owner_access
assert "BrandCampaignMembershipPolicy.mayReadCampaigns(" in owner_access
assert "campaignMembershipActive = false" in owner_access
assert "clearCampaignDataForUnavailableWorkspace()" in owner_access
assert "campaigns = []" in clear_unavailable and "selected = nil" in clear_unavailable
assert "pendingCreate = nil" in clear_unavailable
assert "acceptsRouteResponse(" in owner_access
assert "let requestWorkspaceID = workspaceID" in load_more
assert "guard let cursor, let requestOwnerID = campaignActorID" in load_more
assert "workspaceID: requestWorkspaceID, ownerID: requestOwnerID, before: cursor" in load_more
assert "acceptsRouteResponse(" in load_more
assert "CampaignDraftService.create(" in send_create
assert "workspaceID: attempt.workspaceID" in send_create
assert "requestID: attempt.requestID" in send_create
assert "acceptsCreateResponse(" in send_create
assert "activeCreateOperationID == operationID" in send_create
assert "creating = false" in send_create
assert 'let rpcUnavailable = ["PGRST202", "42883"].contains(error.code)' in send_create
assert 'rpcUnavailable || ["22023", "23505", "42501", "28000"].contains(error.code)' in send_create
assert "BrandCampaignCreateAttemptStore.clear(attempt)" in send_create
assert 'pendingCreate = nil' in send_create
assert '"Campaign creation isn’t available yet. Try again after the server update."' in send_create, \
    "A missing create RPC did not create a campaign; release its attempt and explain the blocker."
assert 'statePanel("Loading campaigns…", isLoading: true)' in view
assert 'accessibilityIdentifier("brand.campaigns.refresh-retry")' in view
assert 'accessibilityLabel(loadingMore ? "Loading more campaigns"' in view
assert "!campaignMembershipActive || campaignAccessCheckFailed" in view

assert "ownerID: UUID" in summary_list
assert "let session = try await authClient.auth.session" in summary_list
assert "BrandCampaignSummaryOwnerContext.matches(" in summary_list
assert "let requestClient = try CosignBackend.client(accessToken: session.accessToken)" in summary_list
assert "try await requestClient" in summary_list
assert '.rpc("list_brand_campaign_summaries"' in summary_list
assert "let activeOwnerID = try? await authClient.auth.session.user.id" in summary_list
assert 'CosignBackend.client\n            .rpc("list_brand_campaign_summaries"' not in summary_list
assert "let queryLimit = min(limit + 1, 50)" in service
assert "p_limit: queryLimit" in service
assert "Array(rows.prefix(limit))" in service
assert "Set(rows.map(\\.campaign_id)).count == rows.count" in service
assert "BrandCampaignSummaryPageRules.hasMore(" in service
print("Brand campaign refresh, workspace, pagination, and accessibility wiring checks passed.")
PY
