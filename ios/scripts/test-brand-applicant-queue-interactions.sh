#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/BrandApplicantsView.swift"
service="$repo_root/ios/Cosign/Sources/BrandApplicantsService.swift"
application_service="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
deep_link="$repo_root/ios/Cosign/Sources/BrandApplicantDeepLinkView.swift"
attempt_store="$repo_root/ios/Cosign/Sources/BrandApplicantDecisionAttemptStore.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-applicant-queue-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CosignApplicationState: /,/^}/p' "$application_service"
  sed -n '/^enum BrandApplicantsRealtimeRefreshPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandApplicantDecisionFreshnessPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandApplicantContextPolicy {/,/^}/p' "$view"
  sed -n '/^enum BrandApplicantQueueAccessibility {/,/^}/p' "$service"
  sed -n '/^enum BrandApplicantOwnerPolicy {/,/^}/p' "$service"
  sed -n '/^struct BrandApplicantSavedDeal: /,/^}/p' "$service"
} > "$test_dir/BrandApplicantQueueAccessibility.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandApplicantQueueAccessibility.swift" \
  "$repo_root/ios/Cosign/Tests/BrandApplicantQueueAccessibilityTests.swift" \
  -o "$test_dir/brand-applicant-queue-tests"
"$test_dir/brand-applicant-queue-tests"

python3 - "$view" "$service" "$deep_link" "$attempt_store" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
deep_link = Path(sys.argv[3]).read_text()
attempt_store = Path(sys.argv[4]).read_text()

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

assert ".refreshable { await refresh() }" in view
assert "ForEach(BrandApplicantFilter.queueCases, id: \\.self)" in view, \
    "The Brand queue must expose every server-supported application state filter."
filter_source = block(service, "enum BrandApplicantFilter:")
for value in (
    "case submitted", "case underReview = \"under_review\"", "case accepted", "case passed",
    "case withdrawnByCreator = \"withdrawn_by_creator\"", "case campaignClosed = \"campaign_closed\"",
):
    assert value in filter_source, f"Missing Brand applicant filter: {value}"
for queue_case in (
    ".toReview", ".all", ".submitted", ".underReview", ".accepted", ".passed",
    ".withdrawnByCreator", ".campaignClosed",
):
    assert queue_case in filter_source, f"Missing applicant state from visible filters: {queue_case}"
for label in ("Submitted", "In review", "Withdrawn", "Closed"):
    assert f'"{label}"' in filter_source, \
        f"Missing readable applicant filter label: {label}"
for title in (
    '"No submitted applications"', '"No applications in review"',
    '"No withdrawn applications"', '"No closed applications"',
):
    assert title in view, f"Missing empty state for an applicant filter: {title}"
assert "initialFilter: BrandApplicantFilter = .all" in view, \
    "Direct links keep the complete queue unless the campaign list provides a focused filter."
assert "self._filter = State(initialValue: initialFilter)" in view
assert "let campaignVersion: Int" in view and "self.campaignVersion = version" in view, \
    "The applicant route must retain the published or deep-link brief version it was opened for."
review_header = block(view, "private var reviewHeader:")
assert 'Text(campaignVersion.map { "\\(kindLabel) · Brief v\\($0)" }' in review_header \
    and '?? "\\(kindLabel) · All brief versions")' in review_header, \
    "The applicant header must identify whether the queue spans one or all brief versions."
assert "filter = initialFilter" in view, "Campaign reuse must restore the caller's requested queue filter."
campaign_reset = block(view, "@MainActor private func resetForContextChange()")
assert "filter = initialFilter" in campaign_reset, \
    "Opening or switching campaigns must preserve the caller's requested applicant filter."
clear_filters = block(view, "private func clearFilters()")
assert "filter = .all" in clear_filters, \
    "Clear filters must remove the caller's initial status filter too."
search = block(view, "private func applySearch()")
assert search.index("query = next") < search.index("guard next != search"), "The field must reflect the normalized server query"

decision = block(view, "private func applyDecision(")
assert "BrandApplicantsService.matches(state, filter: filter)" in decision
assert "applicants.removeAll" in decision, "Successful decisions must leave filters they no longer match"
queue_failure = block(view, "private func queueFailure(for error: Error)")
assert "BrandApplicantContextPolicy.isSignInFailure(code: error.code)" in queue_failure, \
    "Invalid PostgREST JWTs must clear previously loaded applicant details."
assert "case .accessDenied = applicantError" in queue_failure, \
    "An exact applicant detail read denied by workspace access must clear the private queue."
access_denied_copy = block(view, "private enum QueueFailure:")
assert "Ask the workspace owner to confirm your review access and campaign assignment" in access_denied_copy, \
    "An authorization denial must give a non-leaking path to restore assigned review access."
assert view.count("BrandApplicantContextPolicy.isAuthorizationFailure(") == 6, \
    "Each decision action must check access before mutation and preserve retries on auth errors."
refresh = block(view, "private func refresh(clearResults: Bool = false)")
assert '.task(id: "\\(campaignID.uuidString):\\(workspaceID.uuidString):\\(campaignVersion.map { String($0) } ?? "all")")' in view, \
    "A campaign, Brand workspace, or pinned brief version change must reset and reload the queue"
assert "requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID" in refresh, \
    "Queue requests must discard responses from a previous workspace context."
assert "requestCampaignVersion: requestCampaignVersion" in refresh \
    and "currentCampaignVersion: campaignVersion" in refresh, \
    "Refresh responses must be fenced by the pinned brief version."
assert "campaignID: requestCampaignID, expectedOwnerID: actorID,\n                version: requestCampaignVersion" in refresh, \
    "The first applicant page must match the campaign version shown by the entry route."
assert 'private var scopedInitialApplicant: BrandApplicantRow?' in view
assert 'initialApplicant.campaign_id == campaignID' in view, "Deep links must stay inside the active campaign"
assert 'BrandApplicantContextPolicy.acceptsQueueRequest(' in refresh
assert 'BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(' in refresh, \
    "The open application sheet must reconcile to an exact same-campaign, same-version queue row."
assert 'refreshedInitialApplicant' in refresh
assert 'if refreshedInitialApplicant == nil {' in refresh, \
    "Exact deep links outside the current page need their own fresh server read."
assert 'let detail = try await BrandApplicantsService.get(' in refresh, \
    "A filtered or paged-out deep link must refresh its exact application state."
assert 'refreshedInitialApplicant = detail?.applicant' in refresh
assert 'var refreshedOpenApplicant: BrandApplicantRow?' in refresh, \
    "A review sheet opened from the queue must also have a refresh target."
assert 'if let openApplicant = sheetRoute?.applicant' in refresh
assert 'let openSheetApplicationID = sheetRoute?.applicant?.id' in refresh, \
    "A refresh must not replace or dismiss a different sheet opened while its request was in flight."
assert 'openApplicant.id != scopedInitialApplicant?.id' in refresh, \
    "An open deep-link sheet must not trigger a duplicate exact detail read."
assert 'initialApplicationID: openApplicant.application_id' in refresh, \
    "The open sheet may be replaced only by its exact application and pinned brief version."
assert 'applicationID: openApplicant.application_id' in refresh, \
    "A filtered or paged-out open sheet must refresh through the authorized exact-detail route."
assert 'refreshedOpenApplicant = detail?.applicant' in refresh
assert 'sheetRoute = .applicant(refreshedOpenApplicant)' in refresh, \
    "Realtime and pull-to-refresh must update the currently open applicant status/details."
assert 'currentlyOpen.id == openSheetApplicationID' in refresh
assert 'If the exact application was removed or is no longer' in refresh
assert 'sheetRoute = nil' in refresh and 'The exact route no longer resolves.' in refresh, \
    "An application that no longer resolves must not leave stale private details open."
assert '} ?? initial' not in refresh, \
    "A missing first-page match must not silently reuse the original stale deep-link snapshot."
assert 'sheetRoute = .applicant(initialApplicant)' in refresh, \
    "A refreshed decision state must replace the stale deep-link sheet snapshot."
assert 'BrandApplicantContextPolicy.acceptsQueueRequest(' in view[view.index('private func loadMore()'):]
load_more = block(view, "private func loadMore()")
assert "campaignID: requestCampaignID, expectedOwnerID: requestActorID,\n                version: requestCampaignVersion" in load_more, \
    "Later pages must keep the same pinned brief version as the first page."
assert "requestCampaignVersion: requestCampaignVersion" in load_more \
    and "currentCampaignVersion: campaignVersion" in load_more, \
    "Pagination responses must be fenced by the pinned brief version."
assert "queueOwnerIsCurrent(requestActorID)" in load_more, \
    "A page response must not append private applicants after a Brand account switch."
assert refresh.count("queueOwnerIsCurrent(actorID)") == 3, \
    "List and exact-detail responses must remain scoped to the Brand account that started refresh."
assert 'BrandApplicantContextPolicy.acceptsDecisionResponse(' in view
decision_context = block(view, "private func decisionResponseIsCurrent(")
assert "requestWorkspaceID: requestWorkspaceID" in decision_context
assert "currentWorkspaceID: workspaceID" in decision_context
assert 'activeDecisionOperationID = operationID' in view
assert 'confirmAccept' in view and 'confirmPass' in view, "Decision confirmation gates must remain"
assert view.count('try BrandApplicantDecisionAttemptStore.save(savedAttempt)') == 3, "Each action must save one immutable retry"

recovery = block(view, "private func recoverDecisionAttempts(")
assert "BrandApplicantContextPolicy.matchesDecisionAttemptContext(" in recovery, \
    "Every recovered action must match its original campaign, workspace, application, and pinned brief version."
terminal_recovery = block(recovery, "if [.accepted, .passed, .withdrawnByCreator, .campaignClosed]")
assert "do {" in terminal_recovery and "try BrandApplicantDecisionAttemptStore.clearAll(" in terminal_recovery
assert "catch {" in terminal_recovery and "decisionRecoveryBlocked.insert(applicant.id)" in terminal_recovery, \
    "A failed terminal-attempt cleanup must block actions instead of silently releasing recovery state."
assert "decisionRecoveryMessages[applicant.id]" in terminal_recovery and \
    "Reload before taking another action." in terminal_recovery
assert "try? BrandApplicantDecisionAttemptStore.clearAll(" not in terminal_recovery, \
    "Terminal attempt cleanup failures must remain visible and recoverable."
assert "if applicant.application_state != .accepted" in terminal_recovery, \
    "An accepted deal's read must remain available after a local retry cleanup failure."
assert "attemptWorkspaceID: attempt.workspaceID" in recovery
assert "attemptCampaignVersion: attempt.campaignVersion" in recovery
assert '"The saved decision belongs to a different campaign, workspace, or brief version. Reload before taking another action."' in recovery

pass_action = block(view, "@MainActor private func sendPass(")
assert "applicant.campaign_id == campaignID, applicant.campaign_version > 0" in pass_action
assert "original.applicationID == applicant.id" in pass_action
assert pass_action.index("BrandApplicantsService.workspaceID(") < pass_action.index(
    "try BrandApplicantDecisionAttemptStore.save(savedAttempt)"
), "Pass must confirm the campaign still belongs to this workspace before saving or sending a decision."
assert pass_action.index("try BrandApplicantDecisionAttemptStore.save(savedAttempt)") < pass_action.index(
    "BrandApplicantsService.pass(attempt)"
)
assert "matchesDecisionWorkspace(" in pass_action
pass_success = pass_action[pass_action.index("_ = try await BrandApplicantsService.pass(attempt)"):]
assert pass_success.index("guard decisionResponseIsCurrent(") < pass_success.index(
    "let attemptCleared = clearDecisionAttempt(savedAttempt)"
), "A stale pass response must keep its idempotency key until the response can be reconciled."
pass_cleanup_failure = pass_success[pass_success.index("} else {", pass_success.index("let attemptCleared = clearDecisionAttempt(savedAttempt)")):pass_success.index("await refresh()")]
assert "decisionRecoveryBlocked.insert(applicant.id)" in pass_cleanup_failure
assert '"The application passed, but its saved retry couldn’t be cleared. Reload before taking another action."' in pass_cleanup_failure, \
    "A confirmed pass must keep another decision blocked when its local idempotency record cannot be cleared."
assert pass_success.index("await refresh()") < pass_success.index("guard acknowledgedDecisionIsCurrent(") < pass_success.index("decisionNotice = .passed"), \
    "A Pass receipt must wait for the current applicant before showing success."
assert "applyDecision(" not in pass_success
accept_action = block(view, "@MainActor private func sendAccept(")
assert "applicant.campaign_id == campaignID, applicant.campaign_version > 0" in accept_action
assert "original.applicationID == applicant.id" in accept_action
assert accept_action.index("BrandApplicantsService.workspaceID(") < accept_action.index(
    "try BrandApplicantDecisionAttemptStore.save(savedAttempt)"
), "Accept must confirm the campaign still belongs to this workspace before saving or sending a decision."
assert accept_action.index("try BrandApplicantDecisionAttemptStore.save(savedAttempt)") < accept_action.index(
    "BrandApplicantsService.accept(attempt)"
)
assert "matchesDecisionWorkspace(" in accept_action
accept_success = accept_action[accept_action.index("let dealID = try await BrandApplicantsService.accept(attempt)"):]
assert accept_success.index("guard decisionResponseIsCurrent(") < accept_success.index("confirmAcceptance(savedAttempt)"), \
    "A confirmed, current acceptance should retire its exact mutation attempt."
confirm_acceptance = block(view, "@MainActor private func confirmAcceptance(")
assert "clearDecisionAttempt(attempt)" in confirm_acceptance
assert "pendingAccepts[applicationID] = nil" in confirm_acceptance
assert "ProductAnalyticsService.record" not in confirm_acceptance
assert "sheetRoute = .acceptedDeal(dealID: dealID, workspaceID: requestWorkspaceID)" in accept_success
saved_deal_lookup = block(service, "static func savedDealID(")
assert 'applicant.application_state == .accepted' in saved_deal_lookup
assert saved_deal_lookup.index("ownerPinnedClients(") < saved_deal_lookup.index('.from("deals")') < saved_deal_lookup.index("verifyOwner(")
assert '.select("id,application_id,campaign_id,campaign_version,brand_workspace_id")' in saved_deal_lookup
for column in ("application_id", "campaign_id", "campaign_version", "brand_workspace_id"):
    assert f'.eq("{column}",' in saved_deal_lookup
assert ".maybeSingle().execute().value" in saved_deal_lookup
assert "guard deal.matches(" in saved_deal_lookup
saved_deal_action = block(view, "@MainActor private func openSavedDeal(")
assert "decisionResponseIsCurrent(" in saved_deal_action and "isSameDeepLinkQueueRecord(" in saved_deal_action
assert "CosignBackend.client.auth.currentSession?.user.id" in saved_deal_action, \
    "A dismissed or switched Brand account cannot publish a late saved-deal handoff."
assert saved_deal_action.index("BrandApplicantsService.savedDealID(") < saved_deal_action.index("guard lookupIsCurrent()", saved_deal_action.index("BrandApplicantsService.savedDealID(")) < saved_deal_action.index("sheetRoute = .acceptedDeal(")
assert "BrandApplicantDecisionAttemptStore" not in saved_deal_action and ".accept(" not in saved_deal_action
assert "pending.applicationID == applicant.id" in saved_deal_action and "requestID: pending.requestID" in saved_deal_action
assert saved_deal_action.index("BrandApplicantsService.acceptanceReceipt(") < \
       saved_deal_action.index("guard let dealID else {") < \
       saved_deal_action.index("confirmAcceptance(savedAttempt)") < \
       saved_deal_action.index("sheetRoute = .acceptedDeal("), \
    "Only a confirmed receipt clears the saved attempt and opens its exact deal."
missing_receipt = saved_deal_action[
    saved_deal_action.index("guard let dealID else {"):saved_deal_action.index("confirmAcceptance(savedAttempt)")
]
assert "await refresh()" in missing_receipt and "== savedAttempt.requestID" in missing_receipt
assert "clearDecisionAttempt(" not in missing_receipt
receipt_lookup = block(service, "static func acceptanceReceipt(")
assert receipt_lookup.index("ownerPinnedClients(") < \
       receipt_lookup.index('.rpc("get_my_brand_application_acceptance_receipt"') < \
       receipt_lookup.index("verifyOwner(")
for binding in (
    "p_application_id: attempt.applicationID", "p_campaign_id: attempt.campaignID",
    "p_brand_workspace_id: workspaceID", "p_campaign_version: campaignVersion",
    "p_expected_state: attempt.expectedState", "p_request_id: attempt.requestID",
):
    assert binding in receipt_lookup
assert 'error.code == "PGRST202"' in receipt_lookup and "return nil" in receipt_lookup

review_action = block(view, "@MainActor private func sendMarkUnderReview(")
assert "applicant.application_state == .submitted" in review_action
assert "original.expectedState == .submitted" in review_action
assert "original.workspaceID == workspaceID" in review_action
assert "original.campaignVersion == applicant.campaign_version" in review_action
assert "workspaceID: workspaceID" in review_action
assert "campaignVersion: applicant.campaign_version" in review_action
assert "matchesDecisionWorkspace(" in review_action
assert "requestID: UUID()" in review_action
assert "requestID: attempt.requestID" in review_action, "Retries reuse their original idempotency key"
assert review_action.index("try BrandApplicantDecisionAttemptStore.save(savedAttempt)") < review_action.index("BrandApplicantsService.markUnderReview(attempt)")
review_success = review_action[review_action.index("BrandApplicantsService.markUnderReview(attempt)"):review_action.index("} catch let error as PostgrestError", review_action.index("BrandApplicantsService.markUnderReview(attempt)"))]
assert review_success.index("clearDecisionAttempt(savedAttempt)") < review_success.index("await refresh()") < review_success.index("guard acknowledgedDecisionIsCurrent(") < review_success.index("decisionNotice = .underReview(applicationID: applicant.id)"), \
    "A resolved retry should reload the current status without applying or resending the old mutation."
assert "applyDecision(" not in review_success
acknowledgment = block(view, "private func acknowledgedDecisionIsCurrent(")
assert "decisionResponseIsCurrent(" in acknowledgment
assert "matchesDecisionAttemptContext(" in acknowledgment
assert "currentState: applicant.application_state" in acknowledgment
assert "refreshFailed: failed || refreshFailed" in acknowledgment
assert "if case let .underReview(applicationID) = decisionNotice" in refresh
assert "$0.application_id == applicationID && $0.application_state == .underReview" in refresh
assert "if case .underReview = decisionNotice { decisionNotice = nil }" in refresh, \
    "A later failed status read must hide a previously shown under-review acknowledgment."
reload_sheet = block(view, "onReload: {")
assert "await refresh()" in reload_sheet and "sheetRoute = nil" not in reload_sheet, \
    "Retrying a status read must keep the exact applicant context, including outside the current filter."
unavailable_review = review_action[
    review_action.index("isUnderReviewRPCUnavailable("):review_action.index(
        '} else if ["22023", "23505", "P0001"]'
    )
]
assert "let attemptCleared = clearDecisionAttempt(savedAttempt)" in unavailable_review
assert "pendingReviews[applicant.id] = nil" in unavailable_review, \
    "An unavailable RPC definitively did not save; release its stale retry state."
assert '"Review updates aren’t available yet. Reload before choosing another action."' in unavailable_review
assert "decisionRecoveryBlocked.insert(applicant.id)" in unavailable_review, \
    "Keep decisions blocked if the stale retry cannot be cleared safely."
assert '"Review updates aren’t available, and the saved retry couldn’t be cleared. Reload before choosing another action."' in unavailable_review
assert '"The review update may have saved. Retry the same action to confirm it."' in review_action
under_review_service = block(service, "static func markUnderReview(")
assert '"mark_campaign_application_under_review"' in under_review_service
assert "p_application_id: attempt.applicationID" in under_review_service
assert "p_brand_workspace_id: attempt.workspaceID" in under_review_service
assert "p_campaign_version: attempt.campaignVersion" in under_review_service
assert "p_expected_state: attempt.expectedState" in under_review_service
assert "p_request_id: attempt.requestID" in under_review_service
assert "guard state == .underReview" in under_review_service
assert "case markUnderReview = \"mark_under_review\"" in attempt_store
assert "operation == .markUnderReview ? [.submitted] : [.submitted, .underReview]" in attempt_store
assert "attempt.workspaceID != nil" in attempt_store
assert "(attempt.campaignVersion ?? 0) > 0" in attempt_store
assert attempt_store.count("attempt.workspaceID != nil") == 2, \
    "Secure retry records must include a workspace and pinned brief version when read and written."

assert "generation += 1" in refresh
assert "loadingMore = false" in refresh
assert "refreshFailed = !applicants.isEmpty || sheetRoute?.applicant != nil" in refresh, \
    "A failed refresh must block an open deep-link sheet even when the filtered queue is empty."
sheet = block(view, ".sheet(item: $sheetRoute)")
assert "isRefreshing: refreshing" in sheet
assert "refreshFailed: refreshFailed" in sheet
assert "decisionRecoveryLoadingMessage:" in sheet
decision_controls = block(view, "private var decisionControls:")
assert "Text(decisionRecoveryLoadingMessage)" in decision_controls
assert "decisionRecoveryBlocked" in decision_controls, \
    "Stale application state must keep all decision controls hidden until the queue reloads."
assert "clearQueueAfterAccessFailure(failure)" in refresh, "Authorization failures must discard private applicant rows"
assert 'accessibilityIdentifier("brand.applicants.refresh-retry")' in view
assert 'accessibilityIdentifier("brand.applicants.load-more")' in view
assert "BrandApplicantQueueAccessibility.paginationLabel(" in view

card = block(view, "private func applicantCard(")
assert 'Text(needsDecision ? "Review application" : "View application")' in card, "Pending and resolved rows must expose the correct next action"
assert "stateBadge(applicant.application_state)" in card, "The application state stays beside the Creator identity"
assert "applicantMetadata(applicant)" in card, "Date and pinned brief version stay visible in the row"
assert "selectedAccountSummary" not in card, "Account evidence belongs in the applicant detail sheet, not repeated in the queue"
metadata = block(view, "@ViewBuilder private func applicantMetadata(")
assert 'Text("Brief v\\(applicant.campaign_version)")' in metadata
assert 'Text("Applied \\(dateLabel(applicant.submitted_at))")' in metadata
assert "if dynamicTypeSize.isAccessibilitySize" in metadata and "ViewThatFits(in: .horizontal)" in metadata
application_details = block(view, "private var applicationDetails:")
assert "if let pitch = applicationPitch" in application_details
assert "if let missingApplicationMaterialsMessage" in application_details
application_pitch = block(view, "private var applicationPitch:")
assert "trimmingCharacters(in: .whitespacesAndNewlines)" in application_pitch
missing_materials = block(view, "private var missingApplicationMaterialsMessage:")
for message in (
    '"No pitch or work samples were submitted."',
    '"No pitch was submitted."',
    '"No work samples were submitted."',
):
    assert message in missing_materials
profile_sections = block(view, "private var profileSections:")
assert "applicationDetails" in profile_sections
assert "if hasApplicationDetails" not in profile_sections
summary = block(view, "private func accessibilitySummary(")
assert '"brief version \\(applicant.campaign_version)"' in summary
assert '"applied \\(dateLabel(applicant.submitted_at))"' in summary

empty_title = block(view, "private var emptyStateTitle:")
empty_detail = block(view, "private var emptyStateDetail:")
empty_action = block(view, "private var emptyStateActionTitle:")
assert "BrandApplicantDisplayRules.hasAppliedSearch(search)" in empty_title
assert "BrandApplicantDisplayRules.hasAppliedSearch(search)" in empty_detail
assert "if !BrandApplicantDisplayRules.hasAppliedSearch(search) && filter == .all" in view, \
    "A pending, unsubmitted query must not replace the fresh empty-queue state."
assert "hasSearchCriteria" not in empty_title and "hasSearchCriteria" not in empty_detail, \
    "Empty-state copy must reflect the submitted query, not text still being typed."
assert '"No applications to review"' in empty_title
assert '"No accepted applications"' in empty_title
assert '"No passed applications"' in empty_title
assert '"Applications submitted to this campaign will appear here."' in view
assert '"Submitted and under-review applications appear here."' in empty_detail
assert '"Try another name or handle, or show all applications."' in empty_detail
assert '"Show all applications"' in empty_action
assert 'Button(emptyStateActionTitle) { clearFilters() }' in view
assert 'case .toReview: return "No applications to review"' in empty_title
assert 'case .accepted: return "No accepted applications"' in empty_title
assert 'case .passed: return "No passed applications"' in empty_title
assert 'case .toReview: return "Submitted and under-review applications appear here."' in empty_detail
assert 'case .accepted: return "Accepted applications for this campaign appear here."' in empty_detail
assert 'case .passed: return "Passed applications for this campaign appear here."' in empty_detail

profile_sheet = block(view, "private struct BrandApplicantProfileSheet:")
profile_header = block(profile_sheet, "private var profileHeader:")
profile_avatar = block(profile_sheet, "@ViewBuilder private var profileAvatar:")
campaign_context = profile_header[
    profile_header.index("Text(profileCampaignTitle)"):profile_header.index("Text(campaignKindLabel)")
]
assert ".fixedSize(horizontal: false, vertical: true)" in campaign_context and \
       ".lineLimit(" not in campaign_context and \
       '.accessibilityLabel("Close application")' in profile_header and \
       ".frame(width: 44, height: 44)" in profile_header, \
    "Long applicant campaign context must wrap without a line cap while preserving the 44pt close control."
brief_scope = block(profile_sheet, "private var ugcBriefScope:")
assert "scenePhase == .active" in brief_scope and "currentSession?.user.id" in brief_scope
assert "applicationID: applicant.id, version: applicant.campaign_version" in brief_scope
brief_reader = block(profile_sheet, "private func loadPinnedUGCRequirements()")
assert "ugcRequirementsVersion: scope.version" in brief_reader
assert brief_reader.index("ugcBriefScope == scope") < brief_reader.index("ugcBriefRead = (scope, requirements)"), \
    "An applicant or account change must discard a late brief response."
requirements_section = block(profile_sheet, "private var ugcRequirementsSection:")
for label in ("Creator account", "Minimum followers", "Minimum account age", "Required account pairs"):
    assert f'detailLine("{label}"' in requirements_section
assert 'visibleUGCBrief?.title' in block(profile_sheet, "private var profileCampaignTitle:")
scoped_get = block(service, "static func get(")
assert scoped_get.index('.rpc("get_brand_applicant"') < scoped_get.index('.from("campaign_ugc_details")')
assert 'ugcRequirementsVersion == applicant.campaign_version' in scoped_get
assert '.eq("version", value: String(ugcRequirementsVersion))' in scoped_get
assert '.select("campaign_id,version,creator_account_setup,follower_minimum,account_age_minimum")' in scoped_get
assert not any(column in scoped_get for column in ("flat_pay_minor", "currency_code", "commission_terms"))
assert "@State private var showPublicProfile = false" in profile_sheet
assert 'Label("View public profile", systemImage: "arrow.up.right")' in profile_sheet
assert 'accessibilityIdentifier("brand.applicant.public-profile")' in profile_sheet
assert "if let handle = applicant.creator_handle, !handle.isEmpty" in profile_header
assert "if let handle = applicant.creator_handle, !handle.isEmpty" in profile_sheet
assert "PublishedProfileView(handle: handle)" in profile_sheet, \
    "Applicant review should open only the Creator's server-published profile."
assert ".sheet(isPresented: $showPublicProfile)" in profile_sheet
assert "AsyncImage(url: avatarURL) { phase in" in profile_avatar, \
    "A failed avatar request must be distinguishable from an image still loading."
assert "case .empty:" in profile_avatar and "profileAvatarLoading" in profile_avatar
failure_branch = profile_avatar[
    profile_avatar.index("case .failure:"):profile_avatar.index("@unknown default:")
]
assert "profileAvatarFallback" in failure_branch and "profileAvatarLoading" not in failure_branch, \
    "A Creator avatar network failure must settle on initials instead of spinning forever."
assert "private var profileAvatarFallback:" in profile_sheet, \
    "The applicant’s initials fallback must be shared by missing and failed avatar states."
decision_controls = block(profile_sheet, "@ViewBuilder private var decisionControls:")
assert 'if applicant.application_state == .submitted {' in decision_controls
assert 'accessibilityIdentifier("brand.applicant.mark-under-review")' in decision_controls
assert 'applicant.application_state == .accepted' in decision_controls
assert decision_controls.index('"Open saved deal", action: onOpenSavedDeal') < decision_controls.index("} else if acceptPending"), \
    "Any accepted applicant must be able to open an existing deal through a read."
pending_controls = decision_controls.split("} else if acceptPending {", 1)[1].split("} else if passPending", 1)[0]
assert 'Button("Check acceptance", action: onOpenSavedDeal)' in pending_controls
assert 'Button("Retry acceptance", action: onRetryAccept)' in pending_controls
assert pending_controls.count('.frame(maxWidth: .infinity, minHeight: 48)') == 2
decision_choices = decision_controls.split("if dynamicTypeSize.isAccessibilitySize {", 1)[1]
decision_ax, decision_standard = decision_choices.split("} else {", 1)
assert "VStack(spacing: 8)" in decision_ax and \
       'Button("Pass") { confirmPass = true }' in decision_ax and \
       'Button("Accept") { confirmAccept = true }' in decision_ax and \
       decision_ax.count('.frame(maxWidth: .infinity, minHeight: 48)') == 2, \
    "Accessibility-size Pass and Accept controls must stack with full-width 48pt targets."
assert "HStack(spacing: 10)" in decision_standard and \
       'Button("Pass") { confirmPass = true }' in decision_standard and \
       'Button("Accept") { confirmAccept = true }' in decision_standard and \
       decision_standard.count('.frame(maxWidth: .infinity, minHeight: 48)') == 2, \
    "Standard-size Pass and Accept controls must retain their compact horizontal 48pt layout."
confirmation_actions = block(profile_sheet, "@ViewBuilder private func decisionActionRow(")
confirmation_choices = confirmation_actions.split("if dynamicTypeSize.isAccessibilitySize {", 1)[1]
confirmation_ax, confirmation_standard = confirmation_choices.split("} else {", 1)
for branch, layout, label in (
    (confirmation_ax, "VStack(spacing: 8)", "Accessibility-size"),
    (confirmation_standard, "HStack(spacing: 9)", "Standard-size"),
):
    assert layout in branch and \
           "Button(secondaryTitle, action: secondaryAction)" in branch and \
           "Button(primaryTitle, action: primaryAction)" in branch and \
           branch.count('.frame(maxWidth: .infinity, minHeight: 48)') == 2, \
        f"{label} confirmation actions must preserve both callbacks and 48pt targets."
assert ".disabled(primaryDisabled)" in confirmation_actions and \
       ".accessibilityLabel(primaryAccessibilityLabel)" in confirmation_actions and \
       ".accessibilityHint(primaryAccessibilityHint)" in confirmation_actions, \
    "Confirmation action disablement and primary accessibility copy must remain intact."
assert 'Opens the existing agreement for this application.' in decision_controls, \
    "The saved-deal control must describe the existing agreement it opens."

loading_state = block(deep_link, "if visibleResolution == .loading {")
assert "requestReferences" not in loading_state, "Routine loading state should stay focused on progress"
assert 'accessibilityLabel("Loading application details")' in loading_state
deep_link_auth = block(deep_link, "} catch let error as PostgrestError {")
assert "BrandApplicantContextPolicy.isSignInFailure(code: error.code)" in deep_link_auth
assert "resolution = .signInRequired" in deep_link_auth
assert 'case .signInRequired: "Sign in to continue"' in deep_link
assert 'Your session needs attention. Go back, sign in, then reopen this application.' in deep_link
assert '.task(id: "\\(applicationID)-\\(campaignID)-\\(workspaceID)")' in deep_link, \
    "A deep-link resolution must restart if any part of its application scope changes."
detail_service = block(service, "static func get(")
assert "campaign.brand_workspace_id == workspaceID" in detail_service, \
    "The exact deep-link result must still belong to the requested Brand workspace."

assert 'rpc("accept_campaign_application"' in service
assert 'rpc("pass_campaign_application"' in service
assert "p_request_id: attempt.requestID" in service
for attempt_type in ("BrandPassAttempt", "BrandAcceptAttempt", "BrandMarkUnderReviewAttempt"):
    attempt = block(service, f"struct {attempt_type} {{")
    assert "let actorID: UUID" in attempt, \
        f"{attempt_type} must retain the account that started the decision."
for operation in ("accept", "markUnderReview", "pass"):
    operation_service = block(service, f"static func {operation}(")
    assert "ownerPinnedClients(" in operation_service
    assert "expectedActorID: attempt.actorID" in operation_service
    assert "requestClient" in operation_service
    assert "verifyOwner(" in operation_service, \
        f"{operation} must not apply a result after the authenticated owner changes."
owner_pinning = block(service, "private static func ownerPinnedClients(")
assert "authClient.auth.session" in owner_pinning
assert "expectedActorID: expectedActorID" in owner_pinning
assert "CosignBackend.client(accessToken: session.accessToken)" in owner_pinning
assert "activeOwnerID == session.user.id" in owner_pinning
assert "BrandApplicantOwnerPolicy.mayDispatch(" in owner_pinning
for send_method in ("sendPass", "sendMarkUnderReview", "sendAccept"):
    action = block(view, f"@MainActor private func {send_method}(")
    assert "original.actorID == actorID" in action, \
        f"{send_method} must reject a retry created by a different account."
    assert "actorID: actorID" in action
assert "ownerChangeMessage(for: error)" in view
assert "static func matches(" in service
realtime = block(view, "@MainActor private func listenForRealtimeInvalidations()")
assert "guard case .unsubscribed = status, hasSubscribed else { continue }" in realtime
assert "reconnectGraceNanoseconds" in realtime
assert "await client.removeChannel(channel)" in realtime
assert "realtimeConnectionGeneration += 1" in realtime
assert "realtimeOwnerID == ownerID" in realtime and "currentOwnerID == ownerID" in realtime
print("Brand applicant queue, decisions, access, and published-profile handoff checks passed.")
PY

python3 "$repo_root/ios/tests/brand-applicant-assignment-access/prepare-fixture.py" "$test_dir/assignment.swift"
"$swift_compiler" \
  -swift-version 6 \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/assignment.swift" \
  -o "$test_dir/brand-applicant-assignment-tests"
"$test_dir/brand-applicant-assignment-tests"
