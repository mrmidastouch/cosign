#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
contracts="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-meta-ads-budget.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swiftc -frontend -parse "$editor"
{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CosignCurrencyRules {/,/^}/p' "$contracts"
  sed -n '/^private enum CampaignEditorError:/,/^}/p' "$editor"
  sed -n '/^enum CampaignEditorAmountRules {/,/^}/p' "$editor"
  sed -n '/^enum CampaignMetaAdsBudgetRules {/,/^}/p' "$editor"
  sed -n '/^enum CampaignMetaAdsGoalRules {/,/^}/p' "$editor"
} > "$test_dir/CampaignMetaAdsBudgetRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignMetaAdsBudgetRules.swift" \
  "$repo_root/ios/Cosign/Tests/CampaignMetaAdsBudgetRulesTests.swift" \
  -o "$test_dir/meta-ads-budget-tests"
"$test_dir/meta-ads-budget-tests"

python3 - "$editor" <<'PY'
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

readiness = block("private var publishReadinessIssues")
assert "CampaignMetaAdsBudgetRules.readinessIssue(" in readiness, \
    "The Meta Ads publication readiness gate must validate a saved budget/currency pair."
assert "CampaignMetaAdsGoalRules.readinessIssue(goal: form.requirements)" in readiness, \
    "Meta Ads publication must require the persisted campaign goal."
assert "section: .campaign" in readiness, \
    "A missing Meta Ads goal should send the Brand to the campaign overview field."
assert "section: .format" in readiness, \
    "Budget problems should link back to the Meta Ads format fields."
assert "form == confirmedForm && version > 1 && publishReadinessIssues.isEmpty" in source, \
    "The publication action must remain gated by validated, server-confirmed form state."

meta_fields = source[source.index('editorSectionHeading("Meta Ads scope")'):source.index('private var ugcPostingModelSuggestions')]
assert 'accessibilityIdentifier("brand.campaign-editor.meta-budget-error")' in meta_fields, \
    "An invalid saved Meta Ads budget must expose an accessible inline error at its fields."
assert "Planned budget is optional." in meta_fields, \
    "The form should clarify that Brands may omit a planned ad budget."
requirements_label = block("private var requirementsFieldLabel")
overview = block("private var campaignOverview")
assert 'kind == .metaAds ? "Campaign goal" : "Other requirements"' in requirements_label, \
    "The shared requirements value should be labeled as the Meta Ads goal for that campaign type."
assert "area(requirementsFieldLabel, text: $form.requirements, required: kind == .metaAds)" in overview, \
    "Meta Ads should expose the goal as a required input while retaining other campaign types' existing requirements field."
review = block("private var publicationReviewSummary")
assert "reviewItem(requirementsFieldLabel, saved.requirements)" in review, \
    "The saved Meta Ads goal must appear in the pre-publication review."
payload = block("private func makePayload(")
assert "content.requirements = value.requirements" in payload, \
    "The Meta Ads goal must round-trip through the existing persisted requirements field."
assert 'guard CosignCurrencyRules.fractionDigits(for: adCurrency) != nil else' in payload, \
    "Saving must preserve the existing supported-currency gate."
assert "CampaignEditorAmountRules.minorAmount(value.plannedAdBudget" in payload, \
    "The shared amount converter must stay authoritative for save and publish readiness."
assert "CampaignMetaAdsGoalRules" not in payload, \
    "A draft save should remain available before the Brand completes its publish-only goal checklist."
print("Meta Ads goal and budget readiness wiring checks passed.")
PY
