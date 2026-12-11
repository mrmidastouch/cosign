#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorBoardView.swift"
service="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
deals_source="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"
desk_source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
community_source="$repo_root/ios/Cosign/Sources/CreatorCommunityView.swift"
training_source="$repo_root/ios/Cosign/Sources/CreatorTrainingView.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$source" "$service" "$deals_source" "$desk_source" "$community_source" "$training_source"

python3 - "$source" "$service" "$deals_source" "$desk_source" "$community_source" "$training_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
deals_source = Path(sys.argv[3]).read_text()
desk_source = Path(sys.argv[4]).read_text()
community_source = Path(sys.argv[5]).read_text()
training_source = Path(sys.argv[6]).read_text()

def extract(text: str, marker: str) -> str:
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

def block(marker: str) -> str:
    return extract(source, marker)

reset_button = block("Button(\"Reset filters\")")
empty_state = block('Button {\n                        clearSearchAndFilters()')
reset_action = block("@MainActor private func clearSearchAndFilters()")
empty_message = block("private var emptyStateMessage: String")
brief_action = block("private func briefButton(for item: CardItem, now: Date)")
results = block("@ViewBuilder private var results")
results_list = block("private var campaignResultsList")
results_content = block("private func campaignResultsContent(now: Date)")
campaign_card = block("private func campaignCard(_ item: CardItem, now: Date)")
board_surface = block("private func boardSurface")
filter_surface = block("private func filterSurface(isSelected: Bool)")
brief_content = block("private func briefContent(_ detail: PublicCampaignDetail)")
board_view = block("struct CreatorBoardView")
deals_view = extract(deals_source, "struct CreatorDealsView")
desk_view = extract(desk_source, "struct CreatorDeskView")
community_view = extract(community_source, "struct CreatorCommunityView")
training_view = extract(training_source, "struct CreatorTrainingView")
desk_refresh = extract(desk_view, "private func refresh() async")
desk_deals_refresh = desk_refresh.split(
    "do {\n            let result = try await CreatorDealsService.list(", 1
)[1].split(
    "\n        do {\n            let result = try await PublicCampaignCardsService.list", 1
)[0]
desk_campaigns_refresh = desk_refresh.split(
    "do {\n            let result = try await PublicCampaignCardsService.list", 1
)[1].split("\n        guard let currentOwnerID", 1)[0]
board_title = extract(board_view, "private var resultsTitle")
deals_title = extract(deals_view, "private var dealsIntro")
desk_title = extract(desk_view, "private var creatorNameHeading")
training_title = extract(training_view, "private var pageTitle")

assert "clearSearchAndFilters()" in reset_button
assert "searchDraft = \"\"" not in reset_button, "Reset must use the shared recovery action"
assert "clearSearchAndFilters()" in empty_state
for reset in (
    'searchDraft = ""',
    'submittedSearch = ""',
    "selectedKind = nil",
    "searchError = nil",
    "searchFocused = false",
):
    assert reset in reset_action, f"Search/filter recovery is missing: {reset}"
assert "Task { await refresh() }" in reset_action
assert 'emptyStateTitle' in source and 'detail: emptyStateMessage' in source
assert 'return "Try a different search or clear the filters."' in empty_message
assert 'return "No matching campaigns"' in source
assert 'return "Try another campaign type or view all campaigns."' in source
assert 'return "Published briefs will appear here."' in source
for route_name, route in (("Desk", desk_view), ("Board", board_view), ("Deals", deals_view), ("Community", community_view), ("Training", training_view)):
    assert (
        ".frame(maxWidth: 620, alignment: .leading)" in route
        or ".frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)" in route
    ), f"{route_name} width should match Creator mobile content."
    assert ".padding(.horizontal, CosignTheme.mobileContentInset)" in route, f"{route_name} side inset should match Creator mobile content."
    assert ".padding(.top, 20)" in route, f"{route_name} top inset should match adjacent Creator pages."
for title_name, title in (("Desk", desk_title), ("Board", board_title), ("Deals", deals_title), ("Community", community_view), ("Training", training_title)):
    if title_name in ("Board", "Deals", "Community", "Training"):
        assert "CosignWorkspacePageHeading(" in title, f"{title_name} should use the shared workspace heading."
    else:
        assert ".font(.system(.largeTitle, design: .rounded, weight: .bold))" in title, f"{title_name} should use the shared page-title scale."
        assert ".tracking(-1.15)" in title or ".tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -1.15)" in title, f"{title_name} should use consistent title spacing."
assert "No briefs match these filters." not in source, "Search-only empty states must not blame filters"
assert 'Text(buttonTitle)' in brief_action
assert 'let hasApplication = !readOnly && item.applicationStatusChecked && item.applicationStatus != nil' in brief_action
assert 'let startsApplication = !readOnly && item.applicationStatusChecked && item.applicationStatus == nil && open' in brief_action
assert 'Text(open ? "Apply" : "View brief")' not in brief_action, \
    "Do not advertise Apply until the Creator's own application state is known."
assert 'Text("View application")' not in brief_action, \
    "Use the state-derived label for existing applications."
assert '.accessibilityLabel(readOnly ? "View details for \\(title)" : hasApplication ? "View application for \\(title)"' in brief_action
assert 'publishedVersion: card.published_version' in brief_action
assert 'startsApplication: startsApplication' in brief_action
assert 'CampaignApplicationService.applicationStatuses(' in source and \
    'expectedOwnerID: ownerID' in source, \
    "Pin private application-status reads to the Creator who loaded the Board."
assert 'cards[index].applicationStatusChecked = true' in source
assert 'get_creator_application_statuses' in service
assert 'requested[$0.campaign_id] == $0.campaign_version' in service, \
    "Reject a status row for a different brief version."
assert '.accessibilityLabel(kind == nil ? "All campaign types" : "\\(title) campaigns")' in source, \
    "Campaign filters should have clear VoiceOver labels."
assert 'expectedPublishedVersion: selection.publishedVersion' in source
assert 'if loading {\n            campaignLoadingList' in results
assert 'Button("Try again") { Task { await refresh() } }' in source
assert "dealsFailed = true" in desk_deals_refresh, \
    "A failed deal refresh should preserve the last confirmed deal rows."
assert "campaignsFailed = true" in desk_campaigns_refresh, \
    "A failed campaign refresh should preserve the last confirmed campaign rows."
assert "deals = []" not in desk_deals_refresh and "campaigns = []" not in desk_campaigns_refresh, \
    "A refresh failure must not erase content already shown to the Creator."
assert "CreatorDeskDashboardPolicy.shouldShowRefreshWarning(" in desk_view, \
    "Retained Desk content should explain that it may be stale and offer retry."
assert "loadedProfileID != profileID" in desk_refresh and "loadedProfileID = profileID" in desk_refresh, \
    "Retained results must be cleared when the signed-in Creator changes."
assert 'ForEach(Array(cards.enumerated()), id: \\.element.id)' in results_content
assert 'if index < cards.count - 1' in results_content and 'campaignCard(item, now: now)' in results_content, \
    "Campaign results should read as one list with separators."
assert 'TimelineView(.periodic(from: .now, by: 30))' in results_list, \
    "Campaign intake labels and actions must update when a deadline passes while the Board stays open."
assert 'campaignResultsContent(now: timeline.date)' in results_list
assert 'CampaignIntakePresentation.isOpen(' in campaign_card and 'now: now' in campaign_card, \
    "Board campaign state should use the shared timeline date instead of a cached render-time date."
assert 'campaignResultsList' in results
assert 'boardContentSurface(cornerRadius: CosignTheme.featuredRadius)' in results_content, \
    "Keep the results in one shared clean surface."
assert 'boardSurface' not in campaign_card, \
    "Avoid a separate glass card nested around every campaign row."
assert "shape.fill(surface)" in board_surface and ".glassEffect(" not in board_surface, \
    "Use a predictable white/lavender surface on the Board instead of gray glass blocks."
assert "let fill = isSelected" in filter_surface \
    and "CosignTheme.selectionSurface(isDark: dark)" in filter_surface \
    and "dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface" in filter_surface, \
    "Selected and unselected filters need distinct appearance-aware surfaces."
assert ".glassEffect(" not in filter_surface, \
    "Campaign type filters should keep clear text contrast instead of gray glass."
assert 'detail.campaign_type == .metaAds, let goal = nonempty(detail.requirements)' in brief_content
assert 'section("Campaign goal")' in brief_content and 'Text(goal)' in brief_content
assert 'detail.campaign_type == .metaAds ? nil : detail.requirements' in brief_content
assert 'section(detail.campaign_type == .metaAds ? "Creator requirements" : "Requirements")' in brief_content
assert '"Account requirements" : "Accounts"' in brief_content
print("Creator Board layout and search/filter checks passed.")
PY
