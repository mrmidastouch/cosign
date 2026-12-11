#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift"
lifecycle="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
calendar="$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift"

test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-calendar-route.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$source" "$lifecycle" "$calendar"

python3 - "$source" "$lifecycle" "$calendar" "$test_dir/main.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
lifecycle = Path(sys.argv[2]).read_text()
calendar = Path(sys.argv[3]).read_text()

def block(marker: str) -> str:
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

body = block("var body: some View")
deal_workflow = block("@ViewBuilder private func dealWorkflow(")
agreement_section = block("private func agreementSection(")
deal_deliverables = block("private func dealDeliverables(")
load = block("@MainActor private func load(for requestedDealID: UUID) async")
auth_listener = block("@MainActor private func watchAuthChanges() async")
stage_change = block("@MainActor private func applyStageChange")
next_step = block("private func nextStep(")
deal_header = block("private func dealHeader(")
brief_section = block("private func briefSection(_ workspace: CreatorDealWorkspace)")
brief_details = block("private func hasBriefDetails(_ workspace: CreatorDealWorkspace)")

def external_block(text: str, marker: str) -> str:
    start = text.index(marker)
    opening = text.index("{", start)
    depth = 0
    for index in range(opening, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

lifecycle_view = external_block(lifecycle, "struct DealContractLifecycleView<Header: View>: View")
lifecycle_body = external_block(lifecycle_view, "var body: some View")

# A loaded workspace and its task are scoped to both the selected deal and user.
assert 'currentActorID?.uuidString ?? "signed-out"' in body
assert "let actorMatchesWorkspace = loadedUserID != nil && loadedUserID == actorID" in body
assert "$0.deal_id == dealID && actorMatchesWorkspace ? $0 : nil" in body
assert 'CreatorDealWorkspaceService.load(' in load
assert 'dealID: requestedDealID' in load
assert 'expectedOwnerID: actorID' in load
assert 'guard result.deal_id == requestedDealID else {' in load
assert '.task { await watchAuthChanges() }' in body
assert 'sessionUnavailable' in body and 'Sign in again to view this deal.' in body

# Agreement notifications must wait for the status request to finish before
# scrolling; a short timer can target the lifecycle view while it is still empty.
assert 'agreementSection(workspace, proxy: proxy, actorID: actorID)' in deal_workflow
assert 'onPanelReady: {' in agreement_section
assert 'scrollToInitialSection(' in agreement_section
assert 'try? await Task.sleep(nanoseconds: 80_000_000)' not in deal_workflow
assert 'guard initialSection != .agreement,' in body
assert '!(initialSection == .deliverables && deliverablesReady) else { return }' in body
assert 'canNavigateToAgreement' in lifecycle_body and 'guard canNavigateToAgreement' in lifecycle_body
assert lifecycle_body.index('.id(CreatorDealWorkspaceInitialSection.agreement.scrollTargetID)') < +       lifecycle_body.index('await onPanelReady?()')
assert 'isVisible && !loading && (displayedStatus != nil || failure != nil)' in lifecycle_view
agreement_scroll = external_block(source, "@MainActor private func scrollToInitialSection(")
assert 'guard let initialSection' in agreement_scroll
assert 'dealID == requestedDealID' in agreement_scroll
assert 'workspace?.deal_id == requestedDealID' in agreement_scroll
assert 'ownerID == loadedUserID' in agreement_scroll and '!Task.isCancelled' in agreement_scroll
assert 'loadedUserID == currentActorID' in agreement_scroll
assert 'let sectionID = initialSection.resolvedScrollTargetID(' in agreement_scroll
assert 'deliverablesEnabled: deliverablesReady' in agreement_scroll
assert 'proxy.scrollTo(sectionID, anchor: .top)' in agreement_scroll
assert 'case .agreement: "deal-agreement"' in source
assert 'for await (event, session) in client.auth.authStateChanges' in auth_listener
assert 'loadedUserID ?? requestedUserID ?? currentActorID' in auth_listener
assert 'sessionUnavailable = activeUserID == nil' in auth_listener
assert 'if activeUserID != nil {\n                await load(for: dealID)' in auth_listener

calendar_section = external_block(calendar, "private func deadlineSection(")
calendar_route = external_block(calendar, "private func deadlineWorkspace(")
calendar_auth_listener = external_block(calendar, "@MainActor private func watchAuthChanges()")
visible_session = external_block(calendar, "private var visibleSession:")
assert "if let session = visibleSession" in calendar_section and "let ownerID = session.ownerID" in calendar_section
assert "EmailAuthService.activeRecoveryIdentity == calendarSession" in visible_session
assert "deadlineWorkspace(item, ownerID: ownerID)" in calendar_section
assert "deadlineWorkspace(item, ownerID: ownerID, initialSection: .deliverables)" in calendar_section
for field in (
    "dealID: item.deal_id", "initialSection: initialSection",
    "expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(",
    "campaignID: item.campaign_id", "campaignVersion: item.campaign_version",
    "title: item.title", "brandProfileID: item.brand_profile_id",
    "brandHandle: item.brand_handle", "brandDisplayName: item.brand_display_name",
    "expectedOwnerID: ownerID",
):
    assert field in calendar_route, f"Calendar handoff omitted {field}"
assert "guard usable != calendarSession else { continue }" in calendar_auth_listener
assert "resetCalendar(for: usable)" in calendar_auth_listener
reset = external_block(calendar, "private func resetCalendar(for session:")
assert "deadlines = []" in reset and "trackingRoute = nil" in reset
assert "EmailAuthService.activeRecoveryIdentity == route.session" in calendar
assert "expectedOwnerID: expectedOwnerID" in deal_deliverables
assert '.id("campaign-brief")' in body
assert '.id("deal-deliverables")' in deal_deliverables

Path(sys.argv[4]).write_text(external_block(source, "enum CreatorDealWorkspaceInitialSection:") + """
for production in [false, true] {
    precondition(CreatorDealWorkspaceInitialSection.deliverables.resolvedScrollTargetID(
        isProduction: production, deliverablesEnabled: true
    ) == "deal-deliverables")
    precondition(CreatorDealWorkspaceInitialSection.deliverables.resolvedScrollTargetID(
        isProduction: production, deliverablesEnabled: false
    ) == "campaign-brief")
    precondition(CreatorDealWorkspaceInitialSection.agreement.resolvedScrollTargetID(
        isProduction: production, deliverablesEnabled: false
    ) == "deal-agreement")
    precondition(CreatorDealWorkspaceInitialSection.completionReview.resolvedScrollTargetID(
        isProduction: production, deliverablesEnabled: false
    ) == (production ? "completion-review" : "payment-status"))
}
print("Creator calendar deliverables scroll target checks passed.")
""")

# Every async boundary rejects an obsolete deal, actor, generation, or task.
assert load.count("CreatorDealWorkspaceStatePolicy.acceptsResponse(") >= 3
assert load.count("requestedDealID: requestedDealID") >= 3
assert load.count("requestedUserID: actorID") >= 3
assert load.count("activeUserID: currentActorID") >= 3
assert load.count("!Task.isCancelled else { return }") >= 3
reset_for_new_context = block("if !isSameDeal")
for reset in (
    "workspace = nil",
    "loadedUserID = nil",
    "media = .empty",
):
    assert reset in reset_for_new_context, f"A new deal or actor must clear scoped state: {reset}"
assert "workspace?.shop_images != result.shop_images" in load
assert "shopPhotoRetries = [:]" in load and "shopPhotoRetries = [:]" in auth_listener
media_read = load[load.index('let loadedMedia = await CreatorDealWorkspaceService.media('):]
assert media_read.index('!Task.isCancelled else { return }') < media_read.index('media = loadedMedia')
photo_retry = block("@MainActor private func retryShopPhoto(position: Int)")
assert "for: [photo]" in photo_retry
assert photo_retry.index("CreatorDealWorkspaceStatePolicy.acceptsResponse(") < photo_retry.index("media.shopImageURLs?[position] =")

# Stage callbacks are accepted only for the currently displayed deal and actor.
assert "CreatorDealWorkspaceStatePolicy.acceptsStageChange(" in stage_change
assert "requestedDealID: requestedDealID" in stage_change
assert "requestedUserID: ownerID" in stage_change and "ownerID == loadedUserID" in stage_change
assert "activeUserID: currentActorID" in stage_change
assert "requestStageRevision != stageRevision" in load and "result.deal_stage = latestStage" in load

# Keep legal and verified payment state ahead of the work controls, with a direct
# payment next step for the stages where it is relevant.
ordered_sections = (
    "agreementSection(workspace, proxy: proxy, actorID: actorID)",
    "DealPaymentStatusView(",
    "dealDeliverables(workspace, proxy: proxy, actorID: actorID)",
)
positions = [deal_workflow.index(section) for section in ordered_sections]
assert positions == sorted(positions), "Deal status panels should precede the deliverables action area"
assert "DealContractLifecycleView(" in agreement_section
assert "dealHeader(workspace, proxy: proxy, agreementStep: agreementStep)" in agreement_section
production_agreement_route = body[
    body.index('if CosignBackend.isProduction {'):
    body.index('briefSection(workspace)')
]
assert 'if CosignBackend.dealAgreementsEnabled {' in production_agreement_route
assert 'agreementSection(workspace, proxy: proxy, actorID: actorID)' in production_agreement_route
assert 'dealWorkflow(workspace, proxy: proxy, actorID: actorID)' in production_agreement_route
assert 'DealPaymentStatusView(' not in production_agreement_route
assert 'DealReviewView(' not in production_agreement_route, \
    "The agreements Release capability must not mount separate payment or review controls."
assert 'if CosignBackend.isProduction && deliverablesReady {' in body
assert body.index('briefSection(workspace)') < body.index('dealDeliverables(workspace, proxy: proxy, actorID: actorID)')
assert 'dealID: workspace.deal_id' in deal_deliverables and 'dealStage: workspace.deal_stage' in deal_deliverables
assert 'applyStageChange(updatedStage, for: workspace.deal_id, ownerID: actorID)' in deal_deliverables
assert lifecycle_body.index('header(creatorAgreementStep)') < lifecycle_body.index('if isVisible')
assert 'verified.flatMap(availableAction)' in lifecycle_view
for action in ('review', 'sign', 'start'):
    assert f'availableAction(status) != .{action}' in lifecycle_view
assert 'agreementStep: agreementStep' in deal_header
for text in (
    'title: "Completion approved"',
    'title: "Payment due"',
    'title: "Payment tracking"',
    'detail: "Only provider records confirm receipt."',
    'actionTitle: "View payment status"',
    'sectionID: "payment-status"',
):
    assert text in next_step, f"Missing direct, provider-aware payment next step: {text}"

# Explain whether this deal came from a Brand invitation or an accepted
# Creator application without relying on the ambiguous “Received” / “Accepted” labels.
assert 'workspace.deal_origin == .brandOutreach ? "Brand invitation" : "Application accepted"' in deal_header
assert '"Received" : "Accepted"' not in deal_header
assert 'detail: "The Brand will send the agreement here when it’s ready."' in next_step
assert 'title: "Submit or update a deliverable"' in next_step
assert 'detail: "Add the next link or respond to the Brand’s requested changes."' in next_step
assert 'CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(' in next_step
assert 'isEnabled: deliverablesReady' in next_step
assert 'hasStructuredDeliverables: hasStructuredDeliverables(workspace)' in next_step
assert 'let workSectionID = hasCurrentStructuredDeliverables ? "deal-deliverables" : "campaign-brief"' in next_step
assert 'title: "Review delivery instructions"' in next_step
assert 'detail: "Check the brief for the agreed way to submit your work."' in next_step
assert 'actionTitle: "View brief"' in next_step
assert 'title: "Waiting for Brand review"' in next_step

# The pinned narrative stays in the brief. Repeat the item checklist there only
# when the separate deliverables panel is unavailable.
structured_deliverables = block("private func hasStructuredDeliverables(_ workspace: CreatorDealWorkspace)")
assert 'labeled("Deliverables overview", value: deliverables)' in brief_section
assert 'nonempty(workspace.deliverables_summary) != nil' in brief_details
assert 'if !deliverablesReady, !workspace.deliverable_items.isEmpty' in brief_section
assert '(!deliverablesReady && !workspace.deliverable_items.isEmpty)' in brief_details
assert 'deliverablesReady && !workspace.deliverable_items.isEmpty' in structured_deliverables

print('Creator Deal workspace route-state regression checks passed.')
PY

xcrun swiftc "$test_dir/main.swift" -o "$test_dir/calendar-route-tests"
"$test_dir/calendar-route-tests"
