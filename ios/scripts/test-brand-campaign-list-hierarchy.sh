#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-campaign-list-hierarchy.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$view"
sed -n '/^enum BrandCampaignApplicantSummaryAccessibility {/,/^}/p' "$view" \
  > "$test_dir/BrandCampaignApplicantSummaryAccessibility.swift"
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandCampaignApplicantSummaryAccessibility.swift" \
  "$repo_root/ios/Cosign/Tests/BrandCampaignApplicantSummaryAccessibilityTests.swift" \
  -o "$test_dir/applicant-summary-accessibility-tests"
"$test_dir/applicant-summary-accessibility-tests"

python3 - "$view" <<'PY'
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

def nested_block(text: str, marker: str) -> str:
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

create = block("private var createControls")
content = block("@ViewBuilder private var content")
past = block("private var pastCampaignsSection")
card = block("private func campaignCard(")
deliverables = nested_block(card, "if let deliverables = nonempty(summary.deliverables_summary)")
published = block("private var publishedCampaigns")
hero = block("private var campaignHero")
draft_actions = nested_block(card, "if needsEditing")
controls = block("@ViewBuilder private var campaignListControls")
search = block("private var campaignSearchField")
status = block("private func campaignStateBadge(")
saved_draft = block("private func draftNote(")
application_action = block("private func openCampaignButton(")
applicant_summary = block("@ViewBuilder private func applicantSummary(")
contracts_gate = block("private var contractsReady")

assert create.count("Menu {") == 2, \
    "The root menu and invite-only submenu must both be present."
assert 'Menu("Public campaign")' in create
assert 'Label("Invite-only campaign", systemImage: "lock")' in create
for kind in ("TikTok Shop", "UGC", "Meta Ads"):
    assert create.count(f'Button("{kind} draft")') == 2, \
        f"{kind} must be available for both public and invite-only drafts."
assert "beginCreate(.tiktokShop, visibility: .public)" in create
assert "beginCreate(.ugc, visibility: .public)" in create
assert "beginCreate(.metaAds, visibility: .public)" in create
assert create.count("visibility: .public") == 3
assert create.count("visibility: .inviteOnly") == 3
assert 'Image(systemName: "plus")' in create
assert "shadow(color:" not in create
assert "RoundedRectangle(cornerRadius: 16" not in create
assert "CosignTheme.purple).frame(width: 3" not in create
assert '.accessibilityIdentifier("brand.campaigns.create-menu")' in create
assert "if pendingCreate != nil" in create and "await sendCreate()" in create
assert "private var createButtons" not in source
assert "private func createButton(" not in source

assert 'campaignGroup("Published", campaigns: publishedCampaigns)' in content
assert 'campaignGroup("Drafts & checks", campaigns: draftCampaigns)' in content
assert 'COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW' in contracts_gate
assert 'COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW' in contracts_gate
assert 'inboxReady' in contracts_gate
assert 'return contractsEnabled && campaignsEnabled && inboxReady' in contracts_gate, \
    "The Campaigns route must not enable Contracts when any shared route prerequisite is disabled."
assert "pastCampaignsSection" in content
assert "let leftReviewCount = visiblePendingReviewCount(left.element)" in published and \
       "let rightReviewCount = visiblePendingReviewCount(right.element)" in published and \
       "return leftReviewCount > rightReviewCount" in published
assert "return left.offset < right.offset" in published, \
    "Equal review counts should keep the backend's recency order."
assert "Manage listings and review creator applications." not in hero
assert "Load more campaigns" in content and "await loadMore()" in content
assert "portfolioSummary" not in source
assert "private var portfolioMetric" not in source
assert "if pastCampaignsExpanded" in past
assert "ForEach(pastCampaigns)" in past
assert '.accessibilityIdentifier("brand.campaigns.past-toggle")' in past
assert "compensation(summary)" in card
assert "openCampaignButton(summary" in card
assert "editCampaignButton(summary" in card
assert "editCampaignButton(summary, prominent: true)" in draft_actions
assert "openCampaignButton" not in draft_actions, \
    "An unpublished draft should lead with one Continue editing action instead of a duplicate summary action."
assert "BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(" in application_action and \
       "allPendingReviewCount: summary.all_pending_review_count" in application_action and \
       "currentVersionPendingReviewCount: summary.pending_review_count" in application_action, \
    "Campaign actions should open the queue on decisions that need review when any are pending."
assert 'pendingReviewCount > 0' in application_action
assert '? "Review applications"' in application_action
assert ': "View applications"' in application_action
assert '"Review \\(pendingReviewCount)' not in application_action
assert ".overlay(alignment: .topLeading)" not in card
assert "applicantSummary(summary)" in card
assert "BrandCampaignApplicantSummaryAccessibility.label(" in applicant_summary
assert "if mayReviewApplications(summary) &&" in card and \
       "summary.applicant_count > 0 || summary.allPendingReviewCount > 0" in card, \
    "Published campaigns with no applicants should not spend row space on zero-only metrics."
assert "ViewThatFits(in: .horizontal)" in controls
assert ".submitLabel(.search)" in search
assert ".focused($campaignSearchFocused)" in search
assert ".onSubmit { campaignSearchFocused = false }" in search, \
    "Submitting a campaign search should dismiss the keyboard so results stay visible."
assert '.accessibilityIdentifier("brand.campaigns.search")' in search
assert 'case .draft: title = "Unpublished draft"' in status
assert 'case .pendingChecks: title = "Waiting on checks"' in status
assert '"Published version is live. Draft saved: \\(draftTitle)."' in saved_draft
assert '"Draft saved: \\(draftTitle)."' in saved_draft
assert "Drafts stay off Creator Board until published." in source
assert 'Text("Deliverables · ")' in card
assert ".lineLimit(" not in deliverables and ".fixedSize(horizontal: false, vertical: true)" in deliverables, \
    "Campaign deliverables must wrap in full instead of hiding the tail with an ellipsis."
assert '"View check status"' in application_action or '"View check status"' in card

print("Brand campaign hierarchy, create gates, past grouping, and actions passed.")
PY
