#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cards="$repo_root/ios/Cosign/Sources/PublicCampaignCardsService.swift"
detail_service="$repo_root/ios/Cosign/Sources/PublicCampaignDetailService.swift"
detail_view="$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift"
application_view="$repo_root/ios/Cosign/Sources/CampaignApplicationView.swift"
application_service="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
campaign_snapshot="$repo_root/ios/Cosign/Sources/CampaignSnapshotService.swift"
intake_presentation="$repo_root/ios/Cosign/Sources/CampaignIntakePresentation.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-public-campaign-experience.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CosignApplicationIntake:/,/^}/p' "$campaign_snapshot"
  sed -n '/^enum CampaignIntakePresentation {/,/^}/p' "$intake_presentation"
  sed -n '/^enum CosignSocialPlatform:/,/^}/p' "$application_service"
  sed -n '/^enum PublicCampaignPageRules {/,/^}/p' "$cards"
  sed -n '/^enum PublicCampaignDetailStructureRules {/,/^}/p' "$detail_service"
  sed -n '/^enum CampaignApplicationEntryPolicy {/,/^}/p' "$detail_view"
  sed -n '/^enum CampaignApplicationStatusRetryPolicy {/,/^}/p' "$detail_view"
  sed -n '/^enum CampaignApplicationForegroundStatusRefreshPolicy {/,/^}/p' "$detail_view"
  sed -n '/^enum CampaignApplicationDetailRealtimePolicy {/,/^}/p' "$detail_view"
  sed -n '/^enum CampaignApplicationStatusRules {/,/^}/p' "$application_view"
  sed -n '/^enum CampaignApplicationAccountRequirementPresentation {/,/^}/p' "$application_view"
  sed -n '/^enum CampaignApplicationReceiptContext {/,/^}/p' "$application_service"
} > "$test_dir/PublicCampaignExperienceRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/PublicCampaignExperienceRules.swift" \
  "$repo_root/ios/Cosign/Tests/PublicCampaignExperienceRulesTests.swift" \
  -o "$test_dir/public-campaign-experience-tests"
"$test_dir/public-campaign-experience-tests"

python3 - "$cards" "$detail_service" "$detail_view" "$application_view" "$application_service" <<'PY'
from pathlib import Path
import sys

cards, detail_service, detail_view, application_view, application_service = map(
    lambda item: Path(item).read_text(), sys.argv[1:]
)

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

for service, marker in [
    (cards, "enum PublicBrandCampaignCardsService"),
    (cards, "enum PublicCampaignCardsService"),
]:
    service_block = block(service, marker)
    assert "isValidPage(rows, limit: limit, before: before)" in service_block
    assert "mismatchedResult" in service_block

detail_load = block(detail_service, "static func load(")
assert "published_version > 0" in detail_load
assert "PublicCampaignPageRules.timestamp(detail.published_at) != nil" in detail_load
for rule in ["hasUniqueValues", "hasUniquePositivePositions"]:
    assert f"PublicCampaignDetailStructureRules.{rule}" in detail_load

assert ".refreshable { await refresh() }" in detail_view
assert 'accessibilityIdentifier("campaign.detail.retry")' in detail_view
assert 'accessibilityIdentifier("campaign.detail.load-current")' in detail_view
assert 'accessibilityIdentifier("campaign.detail.apply")' in detail_view
assert 'accessibilityIdentifier("campaign.detail.state")' in detail_view
check_status_button = detail_view.split('Button("Check application status")', 1)[1].split(
    'accessibilityIdentifier("campaign.detail.check-status")', 1
)[0]
assert 'Task { await checkApplicationStatus() }' in check_status_button
assert 'showingApplication = true' not in check_status_button
assert 'Checks for an existing application without opening the application form.' in check_status_button
status_retry = block(detail_view, "private func checkApplicationStatus() async")
assert status_retry.index("CampaignApplicationStatusRetryPolicy.canBegin(") < status_retry.index("checkingApplicationStatus = true"), \
    "Reserve a status read synchronously before awaiting the owner-scoped RPC."
assert 'CampaignApplicationService.applicationStatus(' in status_retry
assert 'CampaignApplicationStatusRetryPolicy.matches(' in status_retry
assert 'applicationReceiptCreatorID = status == nil ? nil : creatorID' in status_retry
assert 'applicationState = status?.application_state' in status_retry
assert 'CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(' in detail_view
assert 'Task { await checkApplicationStatus() }' in detail_view
foreground_refresh = block(detail_view, '.onChange(of: scenePhase)')
assert 'CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(' in foreground_refresh
assert 'Task { await refresh() }' in foreground_refresh, \
    "Returning to campaign detail must refresh the published brief and private receipt together."
assert 'Task { await checkApplicationStatus() }' not in foreground_refresh, \
    "A receipt-only refresh must not leave the Apply action on a stale brief version."
assert 'applicationFlowPresented: showingApplication || showingWithdrawalConfirmation' in detail_view
assert 'hasSignedInCreator: currentCreatorID != nil' in detail_view
realtime_listener = block(detail_view, "@MainActor private func refreshApplicationStatusWhileActive()")
assert 'InAppNotificationRealtimeContract.topic(for: ownerID)' in realtime_listener
assert 'InAppNotificationRealtimeContract.event' in realtime_listener
assert 'activeOwnerID == ownerID, currentCreatorID == ownerID' in realtime_listener
assert 'scheduleRealtimeStatusRefresh()' in realtime_listener
assert 'guard case .unsubscribed = status, hasSubscribed else { continue }' in realtime_listener
assert 'CampaignApplicationDetailRealtimePolicy.reconnectGraceNanoseconds' in realtime_listener
assert 'CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(' in realtime_listener
assert 'await client.removeChannel(channel)' in realtime_listener
assert 'applicationStatusRealtimeGeneration += 1' in realtime_listener
assert 'applicationStatusRealtimeGeneration' in detail_view[detail_view.index('private var applicationStatusRealtimeTaskKey:'):detail_view.index('private var dark:')]
assert 'await flushPendingRealtimeStatusRefresh()' in detail_view
assert 'CampaignApplicationDetailRealtimePolicy.canRefresh(' in detail_view

next_status = block(application_view, "private func nextActionStatus(at now: Date)")
assert "if campaignVersionStale" in next_status
assert "guard ruleAvailable else" in next_status
assert "CampaignApplicationStatusRules.requiresVerifiedAccount(" in next_status
assert "accountLinkingMessage ??" in next_status
requirement_summary = block(application_view, "private var accountRequirementSummary")
assert requirement_summary.count("CampaignApplicationStatusRules.needsStandaloneAccountRequirement(") == 3
assert 'requirements += requiredTwoAccountPlatforms.map {' in requirement_summary
assert 'accessibilityIdentifier("campaign.application.load-retry")' in application_view
assert 'accessibilityIdentifier("campaign.application.retry-confirmation")' in application_view
assert 'accessibilityIdentifier("campaign.application.open-deals")' in application_view
assert 'accessibilityIdentifier("campaign.application.refresh-status")' in application_view
assert 'accessibilityIdentifier("campaign.application.submit")' in application_view
assert 'status.map { CreatorApplicationStatusPresentation.title(for: $0) }' in application_view
assert 'status.map { CreatorApplicationStatusPresentation.detail(for: $0) }' in application_view
assert "requestID: UUID()" in application_view
assert "attempt = pending" in application_view
assert "requestID: attempt.requestID" in application_view
assert 'p_request_id: requestID' in application_service
print("Campaign discovery, application status/accessibility, and idempotency checks passed.")
PY
