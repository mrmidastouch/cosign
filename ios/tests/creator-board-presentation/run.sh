#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_source="$repo_root/ios/Cosign/Sources/CreatorBoardView.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source"

python3 - "$view_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

def declaration(marker: str) -> str:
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
    raise AssertionError(f"Unclosed declaration: {marker}")

card = declaration("private func campaignCard(_ item: CardItem, now: Date)")
card_content = card[card.index("return VStack(alignment: .leading, spacing: 0)"):]
brand_link = declaration("private func campaignBrandLink(_ item: CardItem) -> some View")
header = declaration("private var header: some View")
campaign_specific_details = declaration("@ViewBuilder private func campaignSpecificDetails(_ detail: PublicCampaignDetail)")
results = declaration("@ViewBuilder private var results")
results_list = declaration("private var campaignResultsList")
results_content = declaration("private func campaignResultsContent(now: Date)")
empty_results = declaration("} else if cards.isEmpty {")
board_surface = declaration("private func boardSurface")
filter = declaration("private func filter(_ title: String")
filter_surface = declaration("private func filterSurface(isSelected: Bool)")
media_loading = declaration("@MainActor private func loadMedia(")
status_refresh = declaration("@MainActor private func refreshApplicationStatuses()")
refresh = declaration("@MainActor private func refresh(retainExistingResults: Bool = false)")
load_more = declaration("@MainActor private func loadMore()")
read_only_brief = declaration("private struct CreatorReadOnlyCampaignBriefView")
ordered_content = (
    "campaignBrandLink(item)",
    "titleAndMetadata",
    'Text("Compensation")',
    "card.deliverables_summary",
    "briefButton(for: item, now: now)",
)
positions = [card_content.index(part) for part in ordered_content]
assert positions == sorted(positions), "Campaign card hierarchy should lead with brand/title, then terms and action"
assert "if dynamicTypeSize.isAccessibilitySize {\n                        VStack(alignment: .leading, spacing: 2)" in card and \
       'Text("flat fee")' in card and \
       "HStack(alignment: .firstTextBaseline, spacing: 7)" in card, \
    "The flat-fee amount and label should stack only at accessibility sizes while keeping the compact row."
assert "let titleAndMetadata = VStack(alignment: .leading, spacing: 10)" in card and \
       "if dynamicTypeSize.isAccessibilitySize {\n                VStack(alignment: .leading, spacing: 12) {\n                    titleAndMetadata" in card and \
       "HStack(alignment: .top, spacing: 14) {\n                    titleAndMetadata" in card, \
    "Accessibility-size campaign titles and metadata should get the full card width, while standard sizes retain the thumbnail row."
assert '.frame(minHeight: 44, alignment: .leading)' in brand_link and \
       '.contentShape(Rectangle())' in brand_link, \
    "Campaign Brand profile links must keep a reliable 44pt hit target."
assert '.lineLimit(' not in brand_link and \
       '.fixedSize(horizontal: false, vertical: true)' in brand_link, \
    "Long Brand names in campaign cards must wrap without truncation."
assert '.frame(minWidth: 44, minHeight: 44)' in header and \
       '.contentShape(Rectangle())' in header, \
    "The read-only Done action must retain a 44x44 hit target."
assert campaign_specific_details.count('.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)') == 2 and \
       campaign_specific_details.count('.contentShape(Rectangle())') >= 2, \
    "TikTok Shop product links must retain 44pt row targets."
assert "boardSurface" not in card, "Each campaign row should not create a separate nested card"
assert "campaignResultsList" in results
assert 'if hasActiveSearchOrFilter {' in empty_results, \
    "Filtered empty states should keep the direct reset action."
assert 'Button(action: onOpenDesk)' in empty_results, \
    "An empty live Board should provide a route to the Creator Desk when available."
assert 'Text("Open your Desk")' in empty_results
assert 'Label("Refresh campaigns", systemImage: "arrow.clockwise")' in empty_results, \
    "The no-campaign state should expose a clear manual refresh action."
assert "ForEach(Array(cards.enumerated()), id: \\.element.id)" in results_content
assert "campaignCard(item, now: now)" in results_content and "if index < cards.count - 1" in results_content
assert "boardContentSurface(cornerRadius: CosignTheme.featuredRadius)" in results_content, \
    "The campaign list should keep one shared clean surface"
assert "TimelineView(.periodic(from: .now, by: 30))" in results_list
assert "campaignResultsContent(now: timeline.date)" in results_list
assert "shape.fill(surface)" in board_surface and ".glassEffect(" not in board_surface, \
    "Board surfaces should stay predictable and avoid the flat gray glass rendering."
assert ".frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)" in read_only_brief
assert ".padding(.horizontal, CosignTheme.mobileContentInset)" in read_only_brief
assert ".frame(maxWidth: 620" not in read_only_brief and ".padding(.horizontal, 18)" not in read_only_brief, \
    "The read-only brief should share the app's top-level width and inset tokens."
assert ".shadow(" not in card, "Campaign rows should not add decorative drop shadows"
assert "LinearGradient(" not in card, "Campaign rows should not add a decorative gradient"
assert ".background(filterSurface(isSelected: selected))" in filter
assert "LinearGradient(" not in filter and ".shadow(" not in filter, \
    "Campaign type filters should use the same restrained material treatment as the workspace"
assert "let fill = isSelected" in filter_surface and "CosignTheme.selectionSurface(isDark: dark)" in filter_surface
assert "CosignTheme.softSurface" in filter_surface and ".glassEffect(" not in filter_surface, \
    "Selected filters need strong contrast; unselected filters should remain quiet."
assert "private static let mediaRequestConcurrencyLimit = 4" in source
assert "withTaskGroup(of: (UUID, PublicCampaignCardMedia).self)" in media_loading, \
    "Campaign card media should resolve concurrently instead of serially blocking each page"
assert "min(Self.mediaRequestConcurrencyLimit, newCards.count)" in media_loading, \
    "Campaign media concurrency should stay bounded"
assert "group.cancelAll()" in media_loading and "guard request == generation" in media_loading, \
    "Obsolete media requests should stop after the Board query changes"
assert "cards[index].brandAvatarURL = media.brandAvatarURL" in media_loading
assert "cards[index].shopImageURL = media.shopImageURL" in media_loading
assert '.sheet(item: $selectedCampaign, onDismiss: {\n            Task { await refreshApplicationStatuses() }\n        })' in source, \
    "Returning from a campaign detail should refresh the Creator's application states."
assert "guard !readOnly, !cards.isEmpty else { return }" in status_refresh
assert "let visibleCards = cards.map(\\.card)" in status_refresh
assert "by: 50" in status_refresh and "generation: request" in status_refresh, \
    "The status refresh should respect the endpoint's 50-campaign batch limit and reject stale results."

for text in (
    "kind: selectedKind, search: submittedSearch",
    "before: cursor",
    "CampaignIntakePresentation.isOpen(",
    "CampaignSelection(\n                id: card.campaign_id,\n                publishedVersion: card.published_version,",
    "selectedCampaign = selection",
):
    assert text in source, f"Search, paging, or published-campaign behavior changed: {text}"

assert "cards = page.cards.map { CardItem(card: $0) }" in refresh, \
    "A fresh Board refresh should replace results for the current query."
assert "let newPageCards = page.cards.filter { !existingCampaignIDs.contains($0.campaign_id) }" in load_more
assert "CreatorBoardPaginationPolicy.appendingUnique(" in load_more, \
    "Loading another page should append only campaigns not already shown."

print("Creator Board presentation and live-result checks passed.")
PY
