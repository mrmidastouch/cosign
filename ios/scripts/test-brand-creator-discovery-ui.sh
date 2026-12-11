#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"

xcrun swiftc -frontend -parse "$source"

python3 - "$source" "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
desk = Path(sys.argv[2]).read_text()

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

view = source[source.index("struct BrandCreatorDiscoveryView: View {"):]
entry = block(view, "var body: some View")
assert "CosignBackend.isProduction && !CosignBackend.marketplaceEnabled(.brandCreators)" in entry
assert ".task" not in entry and "discoveryContent" in entry
reads = block(view, "private var discoveryContent: some View")
assert ".task(id: workspaceID)" in reads and "await watchAuthChanges()" in reads
assert '.onChange(of: activeFitRanking) { _, _ in Task { await refresh() } }' in reads
assert "CosignBackend.brandCreatorRankingEnabled" in block(view, "private var fitRankingEnabled")
fit_campaign_gate = block(view, "private var fitCampaignsEnabled")
assert "CosignBackend.marketplaceEnabled(.brandCampaigns)" in fit_campaign_gate
assert "PREVIEW" not in fit_campaign_gate
ranking = block(view, "private var activeFitRanking")
assert "guard fitRankingEnabled" in ranking and "CreatorCampaignFitScore.hasTextCriteria(in: activeFitSnapshot)" in ranking
assert "BrandCreatorDiscoveryFitRanking(campaign: activeFitSnapshot)" in ranking
brand_desk = block(desk, "struct BrandDeskView: View {")
assert "CosignBackend.marketplaceEnabled(.brandCreators)" in block(brand_desk, "private var creatorsReady")
assert "case .creators:\n            BrandCreatorDiscoveryView(\n                workspaceID: workspaceID" in block(
    brand_desk, "private func workspaceTabContent("
)
outreach = block(view, "private var outreachEnabled")
assert "CosignBackend.marketplaceEnabled(.brandCreators)" in outreach
assert "CosignBackend.dealCommunicationEnabled(.brandInbox)" in outreach
assert 'return previewEnabled("COSIGN_ENABLE_BRAND_OUTREACH_PREVIEW")' in outreach
fit_picker = block(view, "@ViewBuilder private var fitCampaignPicker: some View")
assert ".lineLimit(" not in fit_picker and ".fixedSize(horizontal: false, vertical: true)" in fit_picker, \
    "The selected published brief title must wrap at every text size."

search_button_surface = block(source, "@ViewBuilder private var searchButtonSurface: some View")
assert "if dark, #available(iOS 26.0, *)" in search_button_surface, \
    "Light search actions need an authored fill instead of an untinted glass plate."
assert "CosignTheme.selectionSurface(isDark: dark)" in search_button_surface, \
    "The discovery search action should use the shared opaque selection palette."

for identifier in (
    "brand.creator-discovery.search-field",
    "brand.creator-discovery.search",
    "brand.creator-discovery.state",
    "brand.creator-discovery.initial-retry",
    "brand.creator-discovery.refresh-retry",
    "brand.creator-discovery.load-more",
    "brand.creator-discovery.fit-campaigns-retry",
    "brand.creator-discovery.fit-brief-retry",
):
    if identifier.startswith("brand.creator-discovery.fit-"):
        assert f'"{identifier}"' in source, \
            f"Missing creator discovery control/state identifier: {identifier}"
    else:
        assert f'accessibilityIdentifier("{identifier}")' in source, \
            f"Missing creator discovery control/state identifier: {identifier}"

assert 'accessibilityLabel("Campaign type: \\(category.title)")' in source
assert '.accessibilityValue(selected ? "Selected" : "Not selected")' in source
assert 'statePanel("Loading creator profiles…", isLoading: true)' in source
assert 'private func statePanel(_ message: String, isLoading: Bool = false)' in source
assert 'Creator directory access is unavailable. Ask a workspace owner to grant Creator directory access.' in source
assert 'Campaign access changed. Ask the workspace owner to confirm your access.' in source
assert source.count('invalidateFitCampaignSelectionAndReload()') >= 5, \
    'Expired campaign assignments must clear cached briefs and refresh the available campaigns.'
assert 'accessUnavailable = true' in source
fit_campaign_loader = block(source, "@MainActor private func loadFitCampaigns() async")
assert fit_campaign_loader.index('guard fitCampaignsEnabled else { return }') < fit_campaign_loader.index('CampaignOutreachService.publicCampaigns(')
assert 'BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error)' in fit_campaign_loader
assert 'let confirmedOwnerID = await activeOwnerID()' in fit_campaign_loader
assert 'guard confirmedOwnerID == ownerID else' in fit_campaign_loader, \
    'Late campaign summaries must not repopulate the picker after an account switch.'
fit_snapshot_loader = block(source, "@MainActor private func loadFitSnapshot(")
assert 'BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error)' in fit_snapshot_loader
assert 'BrandCreatorDiscoveryService.isCampaignUnavailable(error)' in fit_snapshot_loader
assert fit_snapshot_loader.count('selectedFitCampaignID == campaign.id') == 2
assert fit_snapshot_loader.count('let confirmedOwnerID = await activeOwnerID()') == 2
assert fit_snapshot_loader.count('guard confirmedOwnerID == expectedOwnerID else') == 2, \
    'Campaign briefs must be fenced to the signed-in owner on success and failure.'
assert 'message.localizedCaseInsensitiveContains("loading")' not in source
assert 'activeFitSnapshot.map {' in source
assert 'request == fitGeneration' in source
assert 'fitCampaignsWorkspaceID == requestWorkspaceID' in source
assert 'guard !Task.isCancelled, request == fitGeneration,' in source
assert 'Brief fit compares saved Creator profile details with the published campaign' in source
assert 'Verified performance, follower counts, and paid placement are not included.' in source
assert 'Fit estimate unavailable. Missing ' in source
assert 'These categories remain unavailable and are not scored as zero.' in source
assert 'CreatorDiscoveryCriteria(search: search, campaignType: selectedKind, fitRanking: activeFitRanking)' in block(view, 'private var discoveryCriteria')
refresh = block(view, '@MainActor private func refresh() async')
assert 'let criteria = discoveryCriteria' in refresh and 'displayedCriteria != criteria' in refresh
assert refresh.index('discoveryCriteria == criteria') < refresh.index('creators = page.creators')
more = block(view, '@MainActor private func loadMore() async')
assert more.index('discoveryCriteria == criteria') < more.index('BrandCreatorDiscoveryService.list(')
assert more.index('displayedOwnerID == ownerID, discoveryCriteria == criteria') < more.index('creators.append(')
for request in (refresh, more):
    ranked_recovery = block(request, 'if criteria.fitRanking != nil,')
    assert 'BrandCreatorDiscoveryService.isWorkspaceAccessDenied(error)' in ranked_recovery
    assert 'BrandCreatorDiscoveryService.isCampaignUnavailable(error)' in ranked_recovery
    assert 'invalidateFitCampaignSelectionAndReload()' in ranked_recovery
    assert 'return' in ranked_recovery
visible_results = block(view, '@ViewBuilder private var content: some View')
assert 'displayedCriteria != nil && displayedCriteria != discoveryCriteria' in visible_results
fit_status = block(view, 'private func fitStatusDescription(')
assert 'The estimate compares saved profile details with this published brief. It does not include verified performance.' in fit_status
assert 'loading || displayedCriteria != discoveryCriteria' in fit_status
assert fit_status.index('The ranking for this brief couldn’t load.') < fit_status.index('Profiles are ranked by this brief’s fit estimate.')
assert 'Select a campaign to see fit estimates.' in source
assert 'horizontalSizeClass == .compact' in source
assert 'private func fitDetailsHeader(_ detail: CreatorFitDetails)' in source
assert 'ViewThatFits(in: .horizontal)' in source
assert 'Text("Creator profiles")' in source
fit_indicator = block(view, 'private func fitIndicator(')
server_badge = block(fit_indicator, 'if displayedCriteria?.fitRanking != nil, creator.creator_brief_fit_score != score.total')
assert 'creator.creator_brief_fit_score.map { "Brief fit: \\($0) of 100" } ?? "Brief fit unavailable"' in server_badge
assert 'fitButton(' not in server_badge and 'fitButton(score, for: creator)' in fit_indicator
assert 'score.total == nil ? "Unavailable" : "Brief fit"' in source
assert 'This brief has no text criteria; only campaign type contributes' not in source
fit_calculation = source.split('static func calculate(', 1)[1].split('static func hasTextCriteria', 1)[0]
assert 'campaign.version.title' not in fit_calculation, \
    'Campaign titles alone cannot be used as written fit criteria.'
list_region = source.split('LazyVStack(spacing: 0) {', 1)[1].split('if cursor != nil {', 1)[0]
assert '.background(cardSurface' not in list_region and 'strokeBorder' not in list_region, \
    'Keep the result directory open and divider-based instead of wrapping every result in a card.'
profile_link = source.split('private func creatorProfileLink', 1)[1].split('private func creatorProfileAccessibilityLabel', 1)[0]
assert 'arrow.up.right' not in profile_link and 'chevron.right' in profile_link, \
    'Profile navigation should read as an in-app destination.'
print("Brand creator discovery loading, retry, filtering, and stale-fit checks passed.")
PY
