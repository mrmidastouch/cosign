#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-application-resume.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
service_source="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
view_source="$repo_root/ios/Cosign/Sources/CampaignApplicationView.swift"

# Compile only the pure request and recovery models; the test does not require
# a backend session, simulator account, or fabricated campaign data.
printf '%s\n' 'import Foundation' > "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CosignApplicationState:/,/^}/p' "$service_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^struct CreatorApplicationStatus:/,/^}/p' "$service_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CreatorApplicationStatusPresentation /,/^}/p' "$service_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^struct CampaignApplicationAttempt:/,/^enum CampaignApplicationReceiptLookup/ { /^enum CampaignApplicationReceiptLookup/d; p; }' \
    "$service_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CampaignApplicationReceiptLookup/,/^enum CampaignApplicationAttemptStoreError/ { /^enum CampaignApplicationAttemptStoreError/d; p; }' \
    "$service_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CampaignApplicationContextPolicy {/,/^}/p' "$view_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CampaignApplicationForegroundRefreshPolicy {/,/^}/p' "$view_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CampaignApplicationForegroundBriefPolicy {/,/^}/p' "$view_source" >> "$test_dir/CampaignApplicationModels.swift"
sed -n '/^enum CampaignApplicationAccountRefreshPolicy {/,/^}/p' "$view_source" >> "$test_dir/CampaignApplicationModels.swift"

"$swift_compiler" -parse "$view_source"

python3 - "$view_source" "$service_source" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
for text in (
    ".task(id: loadTaskID)",
    "if loading || !loadedContextMatches",
    "attemptBelongsToCurrentContext(",
    "guard submissionContextIsCurrent(",
    "requestID: attempt.requestID",
    "The Brand will see the accounts you select and your pitch.",
    "Retry sends the same saved accounts and pitch.",
    'accessibilityIdentifier("campaign.application.receipt")',
    "CreatorApplicationStatusPresentation.title(for: $0)",
    "CreatorApplicationStatusPresentation.detail(for: $0)",
    'accessibilityIdentifier("campaign.application.open-deals")',
    'accessibilityIdentifier("campaign.application.refresh-status")',
    'accessibilityIdentifier("campaign.application.submit")',
    'accessibilityIdentifier("campaign.application.manage-accounts")',
    'navigationDestination(isPresented: $showingSocialAccounts)',
    'private var structuredAccountSelectionSummary: String?',
    'CampaignApplicationAccountRequirementPresentation.summary(',
    'selectionSummary: structuredAccountSelectionSummary,',
    'notes: detail.account_requirements',
    'detailText("Account requirements", value: campaignAccountRequirementSummary)',
    'reviewDetailText("Account requirements", value: campaignAccountRequirementSummary)',
    'detailText("Featured product", value: detail.shop?.product_name)',
    'reviewDetailText("Featured product", value: detail.shop?.product_name)',
    'private var shopProductURL: URL?',
    'private var shopProductVideoURL: URL?',
    'Link("View product", destination: shopProductURL)',
    'Link("View product video", destination: shopProductVideoURL)',
    'private func safeExternalURL(_ value: String?) -> URL?',
    ': "campaign.application.review")',
):
    assert text in view, f"Missing campaign-application context or consent behavior: {text}"
load = view.split("@MainActor private func load(saveCurrentDraft: Bool = true) async {", 1)[1].split(
    "@MainActor private func submit(retry: Bool) async {", 1
)[0]
assert "receipt = own?.application_id" in load and "applicationState = own?.application_state" in load, \
    "A return visit must display the owner-scoped current application state."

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

load_body = block(view, "@MainActor private func load(saveCurrentDraft: Bool = true) async")
receipt_lookup = block(service, "static func submissionReceipt(")
status_lookup = block(service, "static func applicationStatus(")
retire_attempt = block(view, "@MainActor private func retireConfirmedAttempt(")
show_confirmed = block(view, "@MainActor private func showConfirmedSubmission(")
submit = block(view, "@MainActor private func submit(retry: Bool)")
unique_recovery = block(submit, 'if error.code == "23505" {')

assert "CampaignApplicationAttemptStore.load(" in load_body
assert load_body.index("CampaignApplicationAttemptStore.load(") < load_body.index("submissionReceipt(for: savedAttempt)")
assert "CampaignApplicationService.submissionReceipt(for: savedAttempt)" in load_body
assert "CampaignApplicationService.submit(" not in load_body and "submit(retry:" not in load_body, \
    "Reopening a saved attempt must be read-only and must never submit it automatically."
for exact_field in (
    "p_campaign_id: attempt.campaignID",
    "p_expected_published_version: attempt.version",
    "p_selected_connection_ids: attempt.accountIDs",
    "p_pitch: attempt.pitch ?? \"\"",
    "p_request_id: attempt.requestID",
):
    assert exact_field in receipt_lookup, f"Exact saved submission receipt is missing {exact_field}"
assert "ownerPinnedClients(" in receipt_lookup and "verifyOwner(" in receipt_lookup
assert 'error.code == "PGRST202"' in receipt_lookup and "return nil" in receipt_lookup
assert "CampaignApplicationService.submit" not in receipt_lookup, \
    "A missing receipt endpoint must leave the attempt unresolved rather than replaying a write."
legacy_load = block(service, "static func load(\n        campaignID: UUID, creatorID: UUID\n    ) throws -> CampaignApplicationAttempt?")
assert "legacy.creatorID == creatorID" in legacy_load
assert "try saveCurrent(legacy)" in legacy_load and "try deleteLegacy" in legacy_load
assert "return nil" in legacy_load, "A legacy attempt from another Creator must not be resumed."

assert "if recovered != nil" in load_body and "retireConfirmedAttempt(savedAttempt)" in load_body
assert "CampaignApplicationReceiptLookup.initialVersion(" in load_body
assert "savedAttempt: pending" in load_body and "currentPublishedVersion: publishedVersion" in load_body
assert "if let recovered, savedAttempt?.version == publishedVersion" in load_body
assert "applicationStatus(\n                    campaignID: campaignID,\n                    campaignVersion: receiptVersion,\n                    expectedCreatorID: creatorID" in load_body
assert "if pending == nil, own == nil" in load_body
assert "version: publishedVersion" in load_body and "selectedIDs = savedDraft.accountIDs" in load_body
assert "receipt = own?.application_id" in load_body and "applicationState = own?.application_state" in load_body
assert "applicationState = recovered" not in load_body, \
    "A receipt from an older brief version must not overwrite the current application state."

assert "CampaignApplicationAttemptStore.clear(attempt)" in retire_attempt
assert "pending = nil" in retire_attempt
assert "draft.accountIDs == attempt.accountIDs" in retire_attempt
assert "draft.pitch.trimmingCharacters(in: .whitespacesAndNewlines) == (attempt.pitch ?? \"\")" in retire_attempt
assert "version: attempt.version" in retire_attempt, "Only the exact saved attempt's draft may be cleared."
assert "if attempt.version == publishedVersion" in show_confirmed
assert "onReceived(applicationID, status, attempt.creatorID)" in show_confirmed
assert "else if cleared" in show_confirmed and "await load(saveCurrentDraft: false)" in show_confirmed
assert "CampaignApplicationService.applicationStatus(" in submit
assert "campaignVersion: attempt.version" in submit
assert "status: current?.application_id == confirmed ? current?.application_state : nil" in submit
assert "applicationState = .submitted" not in submit, \
    "Explicit submit and retries must display the latest matching server decision, or unknown."
assert "CampaignApplicationService.submissionReceipt(for: attempt)" in unique_recovery
assert "CampaignApplicationService.applicationStatus(" not in unique_recovery, \
    "A generic campaign/version row cannot confirm an exact pending request after a uniqueness error."
assert "if let confirmed" in unique_recovery
assert "confirmed.application_id" in unique_recovery
assert "confirmed.application_state" in unique_recovery
assert 'else if ["already_applied", "application_request_conflict"].contains(error.message)' in unique_recovery
assert 'error.message == "already_applied"' in unique_recovery
assert "await load(saveCurrentDraft: false)" in unique_recovery, \
    "Only `already_applied` may reload the current brief, without overwriting the stored draft."
assert '"Your saved application couldn’t be confirmed. Check its status again."' in unique_recovery
assert "CampaignApplicationService.submit(" not in unique_recovery
assert "CampaignApplicationAttemptStore.clear(" not in unique_recovery, \
    "Unknown uniqueness errors must preserve the saved request for an explicit retry."
application_header = view.split('Text("Applying to")', 1)
assert len(application_header) == 1, "Application title should lead without a redundant 'Applying to' label."
assert 'Text(detail.brand_display_name)' in view and 'Text(campaignTypeLabel)' in view
assert 'guard detail.campaign_type == .tiktokShop else { return nil }' in view, \
    "Shop-only product references must not appear for UGC or Meta Ads campaigns."
external_url = view.split('private func safeExternalURL(_ value: String?) -> URL?', 1)[1].split(
    'private func nonempty(_ value: String?)', 1
)[0]
for scheme in ('"http"', '"https"'):
    assert scheme in external_url
assert 'let host = components.host, !host.isEmpty' in external_url, \
    "Product links must be valid external web URLs before they become tappable."
assert "Social accounts to connect or verify one." in view and "Manage social accounts" in view, \
    "A Creator blocked by verified-account requirements should be able to reach account settings."
social_accounts_return = view.split('.onChange(of: showingSocialAccounts)', 1)[1].split(
    '.onChange(of: selectedIDs)', 1
)[0]
assert "guard wasShowing, !isShowing" in social_accounts_return and "Task { await load() }" in social_accounts_return, \
    "Returning from social account settings must refresh eligibility before the Creator can apply."
for text in (
    "private var campaignCompensationSummary: String",
    'terms.append("Commission terms")',
    'terms.append("Product terms")',
    'terms.append("Reimbursement terms")',
    'return terms.isEmpty ? "Compensation not listed"',
    'panel("Verified accounts")',
    "private var selectedAccountsCount: some View",
    'Text("No additional public brief details are available.")',
    'CreatorApplicationStatusPresentation.symbol(for: applicationState)',
):
    assert text in view, f"Missing campaign-application presentation state: {text}"
guidance = view.split("private var accountSelectionGuidance: String? {", 1)[1].split("\n    private var eligibleConnections", 1)[0]
assert "selectedAccountCount(for: $0) != 2" in guidance
assert 'return "Select two verified \\(platformLabel(platform)) accounts' in guidance
assert 'return "Select one verified account to apply."' in guidance
assert "if let accountSelectionGuidance" in view
assert "two verified accounts selected." not in view, \
    "Completed account requirements should not keep a redundant status row on screen."
assert '.rpc("get_creator_application_status"' in service
assert 'p_campaign_id: campaignID' in service and 'p_campaign_version: campaignVersion' in service
assert 'rows.count <= 1' in service
assert 'get_application_receipt' not in service
assert 'com.cosign.campaign-application-attempt.v2' in service, \
    "Saved submission attempts must be isolated by Creator and campaign."
assert 'com.cosign.campaign-application-attempt.v1' in service and \
       'guard legacy.creatorID == creatorID else { return nil }' in service, \
    "Legacy attempts should migrate only for their original Creator."
session_lookup = view.index('let authClient = try CosignBackend.client')
session_lookup = view.index('let session = try await authClient.auth.session', session_lookup)
attempt_lookup = view.index('let savedAttempt = try CampaignApplicationAttemptStore.load(')
assert session_lookup < attempt_lookup and 'campaignID: campaignID, creatorID: creatorID' in view, \
    "The form must authenticate before loading a Creator-scoped pending request."
assert 'CosignBackend.client.auth.user()' not in view, \
    "Application recovery should use the authenticated session, not a redundant Auth user request."
def block(marker: str) -> str:
    start = view.index(marker)
    opening = view.index("{", start)
    depth = 0
    for index in range(opening, len(view)):
        if view[index] == "{":
            depth += 1
        elif view[index] == "}":
            depth -= 1
            if depth == 0:
                return view[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

eligible_connections = block("private var eligibleConnections:")
assert "NativeTikTokConnectionPolicy.isVerifiedTimestamp(connection.ownership_verified_at)" in eligible_connections, \
    "Applications may only use ownership timestamps that parse and are not future-dated."

usage_rights = block("private var campaignUsageRights:")
assert 'terms.append(("Usage rights", general))' in usage_rights
assert 'if let ugc, ugc != general' in usage_rights
assert 'if let meta, meta != general, meta != ugc' in usage_rights
assert view.count('ForEach(Array(campaignUsageRights.enumerated()), id: \\.offset)') == 2, \
    "Both the campaign details and final review must show every distinct usage-rights clause."

auth_watch = block("@MainActor private func watchAuthChanges()")
assert auth_watch.index("showingApplicationReview = false") < auth_watch.index("await load()"), \
    "A Creator account change must dismiss the private account/pitch review before reloading another identity."
foreground_refresh = block(".onChange(of: scenePhase)")
assert "CampaignApplicationForegroundRefreshPolicy.shouldRefresh(" in foreground_refresh
assert "hasSavedSubmission: receipt != nil || pending != nil" in foreground_refresh
assert "authenticatedCreatorID == currentCreatorID" in foreground_refresh
assert "Task { await load() }" in foreground_refresh, \
    "Returning to a pending or submitted application should refresh its server status."
brief_check_start = block("@MainActor private func beginCampaignAvailabilityCheck()")
assert "checkingCampaignBrief = true" in brief_check_start
assert "showingApplicationReview = false" in brief_check_start, \
    "Starting a background brief read must synchronously dismiss review and reserve the apply action."
brief_refresh = block("@MainActor private func refreshCampaignAvailability(")
assert "PublicCampaignDetailService.load(" in brief_refresh
assert "CampaignApplicationForegroundBriefPolicy.matchesAvailability(" in brief_refresh
assert "CampaignApplicationService.listCreatorConnections(" in brief_refresh, \
    "Returning to a fresh application must refresh verified-account eligibility as well as the brief."
assert "CampaignApplicationAccountRefreshPolicy.retainedSelectedIDs(" in brief_refresh, \
    "A successful refresh must remove selections that are no longer eligible without clearing valid selections."
assert "briefRequest == campaignBriefRefreshGeneration" in brief_refresh
assert "loadRequest == loadGeneration" in brief_refresh
assert "!Task.isCancelled" in brief_refresh
assert "loadedContextMatches, currentCreatorID == creatorID" in brief_refresh
assert "campaignVersionStale = true" in brief_refresh
assert "campaignBriefRefreshFailed = true" in brief_refresh
assert "campaignConnectionsRefreshFailed = true" in brief_refresh
assert 'accessibilityIdentifier("campaign.application.refresh-accounts")' in view
assert "CampaignApplicationAccountRefreshPolicy.blocksSubmission(" in block("private func canSubmit(at now: Date)")
assert 'accessibilityIdentifier("campaign.application.refresh-brief")' in view
assert "!campaignBriefRefreshFailed" in view and "!checkingCampaignBrief" in view, \
    "A fresh application cannot send until the resumed brief has been confirmed current."
assert "intakeNow = Date()" in foreground_refresh, \
    "The live deadline must be reevaluated immediately when the app returns."
assert "if checkingCampaignBrief { campaignBriefRefreshFailed = true }" in load, \
    "An overlapping form reload must fail closed until availability can be rechecked."
context_reset = block("if contextChanged {")
assert "campaignBriefRefreshFailed = false" in context_reset, \
    "A failed read for the previous Creator/campaign must not block a newly loaded context."

footer = block("private var submitFooter")
review = block("private var applicationReviewDestination")
review_footer = block("private var reviewFooter")
assert "showingApplicationReview = true" in footer
assert "Task { await submit(retry: true) }" in footer, \
    "Retry must continue sending the same saved request without changing its idempotency key."
assert 'Text("Review application")' in review
assert 'Text("Your application")' in review and 'Text("Campaign terms")' in review
assert '.frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)' in review, \
    "Application review should use the shared workspace content width."
assert "selectedConnections" in review and 'nonempty(pitch) ?? "No pitch added"' in review
assert 'reviewDetailText("Brief", value: detail.brief)' in review
assert "campaignUsageRights.enumerated()" in review
assert 'Label("Send application", systemImage: "paperplane.fill")' in review_footer
assert "Task { await submit(retry: false) }" in review_footer, \
    "The final review action must use the existing validated submission path."
deadline_clock = block(".task {\n                while !Task.isCancelled {")
assert "Task.sleep(nanoseconds: 30_000_000_000)" in deadline_clock and \
       "intakeNow = Date()" in deadline_clock and "Task.isCancelled" in deadline_clock, \
    "An open application form must refresh its availability state and cancel the clock when dismissed."
assert 'CampaignIntakePresentation.isOpen(' in view and 'now: intakeNow' in view, \
    "Visible eligibility and deadline copy should use the refreshed intake clock."
assert 'guard canSubmit(at: actionTime) else {' in view and 'let actionTime = Date()' in view, \
    "Submission must re-check the actual deadline at tap time, even between UI refresh ticks."
submit = block("@MainActor private func submit(retry: Bool)")
fresh, saved_retry = submit.split("} else if let pending {", 1)
assert fresh.index("await refreshCampaignAvailability(") < fresh.index("attempt = Attempt(")
assert fresh.index("guard selectedIDs == reviewedIDs, pitch == reviewedPitch") < fresh.index("attempt = Attempt(")
assert fresh.index("guard canSubmit(at: checkedAt)") < fresh.index("attempt = Attempt(")
assert "!wasReviewing || showingApplicationReview" in fresh and "accountIDs: reviewedIDs" in fresh
assert "attempt = pending" in saved_retry and "await refreshCampaignAvailability(" not in saved_retry
assert "latest?.ugc?.required_platform == expected.ugc?.required_platform" in brief_refresh
assert "Set(latest?.required_two_account_platforms ?? [])" in brief_refresh
assert 'ProgressView("Checking application…")' in review_footer
print("Campaign application view context and submit disclosure checks passed.")
PY

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CampaignApplicationModels.swift" \
    "$repo_root/ios/Cosign/Tests/CampaignApplicationResumePolicyTests.swift" \
    -o "$test_dir/campaign-application-resume-tests"
"$test_dir/campaign-application-resume-tests"
