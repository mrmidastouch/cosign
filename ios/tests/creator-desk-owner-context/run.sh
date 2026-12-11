#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-desk-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source_file="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
deals_file="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
applications_file="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
python3 - "$source_file" "$deals_file" "$applications_file" "$test_dir" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
deals_source = Path(sys.argv[2]).read_text()
applications_source = Path(sys.argv[3]).read_text()
test_dir = Path(sys.argv[4])
marker = "enum CreatorDeskDashboardPolicy {"
start = source.index(marker)
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            policy = source[start:index + 1]
            break
else:
    raise AssertionError("Creator Desk policy block is unclosed")

(test_dir / "CreatorDeskDashboardPolicy.swift").write_text(
    "import Foundation\n\n" + policy + "\n"
)

desk = source[source.index("struct CreatorDeskView: View"):]
assert ".task { await watchAuthChanges() }" in desk, \
    "Creator Desk must observe sign-out and account changes while mounted."
assert "for await (event, session) in client.auth.authStateChanges" in desk
assert "clearAccountScopedState(ownerID: activeOwnerID)" in desk
assert "CreatorDeskDashboardPolicy.acceptsRefresh(" in desk
assert "currentOwnerID = client.auth.currentSession?.user.id" in desk
assert "loadCreatorDeskProfile(id:profileID,accessToken:session.accessToken)" in source.replace("\n", "").replace(" ", "")
assert "CreatorDealsService.list(limit:20,expectedOwnerID:ownerID)" in desk.replace("\n", "").replace(" ", "")
assert "deals = result" in desk, "Deal rows should apply only after the owner/generation check."
assert "let result = try await PublicCampaignCardsService.list(limit: 20).cards" in desk
assert "campaigns = result" in desk, "Campaign summaries should apply only after the owner/generation check."
campaign_card_start = source.index("private func campaignCard(_ campaign: PublicCampaignCard)")
campaign_card_end = source.index("private var navigationBar:", campaign_card_start)
campaign_card = source[campaign_card_start:campaign_card_end]
assert "ViewThatFits(in: .horizontal)" in campaign_card and \
       "Text(campaign.brand_display_name)" in campaign_card and \
       ".fixedSize(horizontal: true, vertical: false)" in campaign_card and \
       ".fixedSize(horizontal: false, vertical: true)" in campaign_card, \
    "A long Brand name in the Creator Desk campaign card must switch to a fully wrapping two-line identity row."
normalized_desk = desk.replace("\n", "").replace(" ", "")
assert "CampaignApplicationService.applicationStatuses(for:result,expectedOwnerID:ownerID)" in normalized_desk
assert "campaignApplicationStatuses=statuses" in normalized_desk
assert "publishedVersion:$0.published_version" in normalized_desk
masthead = desk[
    desk.index("private var dashboardMasthead: some View {"):
    desk.index("private var activeDealCount:")
]
creator_name = masthead[masthead.index("private var creatorNameHeading:"):]
assert "ViewThatFits(in: .horizontal)" in masthead and \
       ".lineLimit(" not in creator_name and \
       ".fixedSize(horizontal: false, vertical: true)" in creator_name, \
    "The Creator Desk must wrap long profile names and stack the deal count when needed."
assert "expectedOwnerID: UUID? = nil" in deals_source
assert "CosignBackend.client(accessToken: session.accessToken)" in deals_source
assert "session.user.id == expectedOwnerID" in deals_source
assert "try await authClient.auth.session.user.id != expectedOwnerID" in deals_source
assert "expectedOwnerID: UUID" in applications_source
assert "let requestClient = try CosignBackend.client(accessToken: session.accessToken)" in applications_source
assert "guard activeOwnerID == expectedOwnerID" in applications_source
PY

cat > "$test_dir/CreatorDeskDashboardPolicyTests.swift" <<'SWIFT'
import Foundation

@main
enum CreatorDeskDashboardPolicyTests {
    static func main() {
        let creatorA = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let creatorB = UUID(uuidString: "00000000-0000-0000-0000-000000000202")!
        let campaignA = UUID(uuidString: "00000000-0000-0000-0000-000000000303")!
        let campaignB = UUID(uuidString: "00000000-0000-0000-0000-000000000404")!

        precondition(!CreatorDeskDashboardPolicy.requiresOwnerReset(
            activeOwnerID: creatorA, displayedOwnerID: creatorA
        ))
        precondition(CreatorDeskDashboardPolicy.requiresOwnerReset(
            activeOwnerID: creatorB, displayedOwnerID: creatorA
        ), "A switched Creator must clear the previous Desk immediately.")
        precondition(CreatorDeskDashboardPolicy.requiresOwnerReset(
            activeOwnerID: nil, displayedOwnerID: creatorA
        ), "Sign-out must clear the previous Creator Desk.")
        precondition(CreatorDeskDashboardPolicy.acceptsRefresh(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: creatorA,
            currentOwnerID: creatorA,
            displayedOwnerID: creatorA
        ))
        precondition(!CreatorDeskDashboardPolicy.acceptsRefresh(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: creatorA,
            currentOwnerID: creatorB,
            displayedOwnerID: creatorB
        ), "A response begun under the old Creator must be rejected after a switch.")
        precondition(!CreatorDeskDashboardPolicy.acceptsRefresh(
            requestGeneration: 3,
            currentGeneration: 4,
            requestOwnerID: creatorA,
            currentOwnerID: creatorA,
            displayedOwnerID: creatorA
        ), "An older overlapping refresh must not replace newer Desk data.")

        let versionOne = CreatorDeskDashboardPolicy.CampaignVersion(campaignID: campaignA, version: 1)
        let versionTwo = CreatorDeskDashboardPolicy.CampaignVersion(campaignID: campaignA, version: 2)
        precondition(!CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: campaignA,
            publishedVersion: 1,
            appliedVersions: [],
            activeDealVersions: [versionOne]
        ), "A campaign version with active work should not appear in browse.")
        precondition(!CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: campaignA,
            publishedVersion: 2,
            appliedVersions: [versionTwo],
            activeDealVersions: []
        ), "An already-applied campaign version should not appear in browse.")
        precondition(CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: campaignA,
            publishedVersion: 2,
            appliedVersions: [versionOne],
            activeDealVersions: []
        ), "A new publication should remain available after an older version was applied to.")
        precondition(CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: campaignB,
            publishedVersion: 1,
            appliedVersions: [versionOne],
            activeDealVersions: []
        ), "Another campaign should remain available.")
        print("Creator Desk owner and refresh policy passed.")
    }
}
SWIFT

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorDeskDashboardPolicy.swift" \
  "$test_dir/CreatorDeskDashboardPolicyTests.swift" \
  -o "$test_dir/creator-desk-policy-tests"
"$test_dir/creator-desk-policy-tests"
"$swift_compiler" -parse "$source_file" "$deals_file" "$applications_file"
printf '%s\n' 'Creator Desk auth-change and response-fence source checks passed.'
