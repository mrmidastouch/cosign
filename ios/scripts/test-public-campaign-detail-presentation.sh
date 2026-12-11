#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$source"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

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

content = block("private func detailContent(_ detail: PublicCampaignDetail)")
header = block("private func header(_ detail: PublicCampaignDetail)")
native_header = header.split("} else {", 1)[0]
refresh = block("@MainActor private func refresh() async")
receipt_status = block("private func applyFooter(now: Date)")
status_retry = block("private func checkApplicationStatus() async")
check_status_button = source.split('Button("Check application status")', 1)[1].split(
    'accessibilityIdentifier("campaign.detail.check-status")', 1
)[0]

section_order = [
    content.index("briefSection(detail)"),
    content.index("campaignGoalSection(detail)"),
    content.index("eligibilitySection(detail)"),
    content.index("compensationSection(detail)"),
    content.index("deliverablesSection(detail)"),
    content.index("shopSection(detail)"),
    content.index("usageRightsSection(detail)"),
]
assert section_order == sorted(section_order), "Brief and eligibility should precede compensation, product media, and secondary terms"
brief = block("private func briefSection(_ detail: PublicCampaignDetail)")
campaign_goal = block("private func campaignGoalSection(_ detail: PublicCampaignDetail)")
eligibility = block("private func eligibilitySection(_ detail: PublicCampaignDetail)")
compensation = block("private func compensationSection(_ detail: PublicCampaignDetail)")
deliverables = block("private func deliverablesSection(_ detail: PublicCampaignDetail)")
assert 'panel("Campaign brief")' in brief and 'Text(brief)' in brief
assert '.background(' not in brief, "The published brief should not be nested in a decorative card"
assert 'detail.campaign_type == .metaAds' in campaign_goal
assert 'let goal = nonempty(detail.requirements)' in campaign_goal
assert 'panel("Campaign goal")' in campaign_goal and 'Text(goal)' in campaign_goal
assert 'detail.campaign_type == .metaAds ? nil : detail.requirements' in eligibility
assert 'fact("Requirements", campaignRequirements)' in eligibility
assert '"Account requirements" : "Accounts"' in eligibility
assert 'panel("Eligibility")' in eligibility
assert 'fact("Verified accounts"' in eligibility
assert 'two verified \\(socialPlatformLabel($0)) accounts' in eligibility
assert 'ViewThatFits(in: .horizontal)' in compensation
assert 'accessibilityLabel("Flat fee: \\(flat)")' in compensation
assert '.background(' not in deliverables, "Deliverables should not add a card inside the section"
assert '.padding(.horizontal, 2)' in native_header and '.padding(.vertical, 14)' in native_header, \
    "Keep the campaign identity aligned in the page flow without a nested hero plate."
assert '.background(' not in native_header and '.overlay(' not in native_header, \
    "The campaign header should not introduce a gray card inside the brief page."
assert '.glassEffect(' not in native_header, \
    "Keep the campaign header open over the shared workspace canvas."
assert 'if name != nil || !media.shopImageURLs.isEmpty || productURL != nil || videoURL != nil' in source
assert 'panel("Product")' in source

assert 'statePanel("Loading brief…", symbol: "sparkles")' in source
assert '"Campaign details couldn’t load."' in source and 'symbol: "wifi.slash"' in source
assert 'accessibilityIdentifier("campaign.detail.retry")' in source
assert 'accessibilityIdentifier("campaign.detail.state")' in source
assert '.accessibilityAddTraits(.updatesFrequently)' in block('private func statePanel(')

assert 'expectedPublishedVersion: expectedPublishedVersion' in refresh
detail_service = Path(sys.argv[1]).with_name("PublicCampaignDetailService.swift").read_text()
assert 'hasCompleteCategoryDetails(detail)' in detail_service, \
    "Do not expose an Apply action when the server returns incomplete category terms."
assert 'if loaded == nil, expectedPublishedVersion != nil' in refresh
assert 'loaded = try await PublicCampaignDetailService.load(campaignID: campaignID)' in refresh
assert 'didLoadUpdatedVersion = loaded != nil' in refresh
assert 'CampaignApplicationEntryPolicy.shouldOpenAutomatically(' in refresh
assert 'loadedCurrentVersionAfterMismatch: didLoadUpdatedVersion' in refresh
assert refresh.index('guard !Task.isCancelled, request == requestGeneration else { return }') < refresh.index('hasUpdatedSinceOpen = didLoadUpdatedVersion')
assert 'accessibilityIdentifier("campaign.detail.updated")' in source
assert 'Load the latest published brief before applying.' in source
assert 'accessibilityIdentifier("campaign.detail.load-current")' in source

assert 'detail.required_two_account_platforms ?? []' in eligibility
assert 'detail != nil && !loading && !failed' in source
assert 'accessibilityIdentifier("campaign.detail.apply")' in source
assert 'accessibilityIdentifier("campaign.detail.title")' in source
assert 'accessibilityIdentifier("campaign.detail.receipt")' in source
assert 'accessibilityIdentifier("campaign.detail.open-deals")' in source
accepted_deals = block("if applicationState == .accepted {")
assert 'CreatorDealsView()' in accepted_deals
assert 'Text("View your deals")' in accepted_deals
assert '.accessibilityLabel("View your deals")' in accepted_deals
assert 'Text("Open Deals")' not in accepted_deals, \
    "The accepted state should describe the deals-list destination consistently with web."
assert 'CampaignApplicationReceiptContext.matches(' in source
assert 'let shouldCheckStatus = creatorID != nil' in refresh
assert 'CampaignApplicationService.applicationStatus(' in refresh
assert 'applicationStatusFailed = true' in refresh
assert 'applicationReceiptVersion = detail.published_version' in source
assert 'applicationReceiptCreatorID = creatorID' in source
assert 'applicationState = status?.application_state' in source
assert 'applicationState = .submitted' not in source, \
    "Public campaign detail must preserve the server's actual decision or unknown state."
application_callback = source.split('CampaignApplicationView(detail: detail) {', 1)[1].split(
    '.presentationDetents([.large])', 1
)[0]
assert 'confirmed, status, creatorID' in application_callback
assert 'creatorID == currentCreatorID' in application_callback
assert '(try? CosignBackend.client.auth.currentSession?.user.id) == creatorID' in application_callback
assert 'self.detail?.campaign_id == detail.campaign_id' in application_callback
assert 'self.detail?.published_version == detail.published_version' in application_callback
assert 'applicationReceipt = confirmed' in application_callback
assert 'applicationReceiptVersion = detail.published_version' in application_callback
assert 'applicationReceiptCreatorID = creatorID' in application_callback
assert 'applicationState = status' in application_callback
assert 'campaignID: loaded.campaign_id' in refresh
assert 'campaignVersion: loaded.published_version' in refresh
assert 'expectedCreatorID: creatorID' in refresh
assert 'applicationReceiptCreatorID = status == nil ? nil : creatorID' in refresh
assert 'requestedPublishedVersion: requestedDetail.published_version' in status_retry
assert 'status?.application_state' in status_retry
assert 'accessibilityIdentifier("campaign.detail.checking-status")' in receipt_status
assert 'accessibilityIdentifier("campaign.detail.check-status")' in receipt_status
assert 'Task { await checkApplicationStatus() }' in check_status_button
assert 'showingApplication = true' not in check_status_button
assert 'Checks for an existing application without opening the application form.' in check_status_button
assert 'CampaignApplicationService.applicationStatus(' in status_retry
assert status_retry.index('CampaignApplicationStatusRetryPolicy.canBegin(') < status_retry.index('checkingApplicationStatus = true'), \
    "A rapid repeat status-check tap must not start a second RPC before loading feedback renders."
assert 'CampaignApplicationStatusRetryPolicy.matches(' in status_retry
assert 'let status = try await CampaignApplicationService.applicationStatus(' in refresh
assert 'applicationState = status?.application_state' in refresh
assert 'CreatorApplicationStatusPresentation.title(for: applicationState)' in receipt_status
assert 'CreatorApplicationStatusPresentation.detail(for: applicationState)' in receipt_status
assert 'Application received' not in source
assert 'The Brand will review your application.' not in source
assert 'No compensation terms are listed in this brief.' in source
assert 'TimelineView(.periodic(from: .now, by: 30))' in source, \
    "Open campaign details must re-evaluate the deadline while they remain visible."
assert 'detailContent(detail)' in source and 'applyFooter(now: timeline.date)' in source, \
    "The campaign detail and time-sensitive Apply action should remain in the same refreshed page."
assert 'CampaignIntakePresentation.futureDeadline(' in header and \
       'detail.applications_close_at' in header
assert 'CampaignIntakePresentation.isOpen(' in receipt_status and 'now: now' in receipt_status
print("Campaign brief hierarchy, published-version, and state presentation checks passed.")
PY
