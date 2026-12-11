#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-campaign-review-routing.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

service_source="$repo_root/ios/Cosign/Sources/BrandCampaignSummariesService.swift"
view_source="$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift"
applicants_view_source="$repo_root/ios/Cosign/Sources/BrandApplicantsView.swift"
test_source="$repo_root/ios/tests/brand-campaign-review-routing/CampaignReviewRoutingTests.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$service_source" "$applicants_view_source"
"$swift_compiler" -parse "$view_source"

python3 - "$service_source" "$view_source" "$applicants_view_source" "$test_source" "$test_dir/extracted.swift" <<'PY'
from pathlib import Path
import sys

service_path, view_path, applicants_view_path, test_path, output_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()
applicants_view = applicants_view_path.read_text()

marker = "enum BrandCampaignApplicantReviewPolicy {"
start = service.index(marker)
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            policy = service[start:index + 1]
            break
else:
    raise AssertionError("Unclosed applicant review policy")

if "let includeAllBriefVersions = summary.shouldReviewAllApplicantVersions" not in view:
    raise AssertionError("Campaign card review must use the all-version fallback policy")
if "summary.all_pending_review_count == nil" not in view:
    raise AssertionError("Unknown all-version counts must be disclosed in the UI")
if "the server will refuse closure if pending applications remain" not in view:
    raise AssertionError("Unknown counts must not imply that listing closure is safe")
if "BrandCampaignApplicantReviewPolicy.shouldStartInReviewFilter(" not in view:
    raise AssertionError("All-version queue routes must start with pending applications visible")
brand_header_start = view.index("private var header: some View {")
brand_header_end = view.index("private var campaignHero:", brand_header_start)
brand_header = view[brand_header_start:brand_header_end]
brand_name_start = brand_header.index("Text(brandName)")
brand_name_end = brand_header.index(".layoutPriority(1)", brand_name_start)
if ".lineLimit(" in brand_header[brand_name_start:brand_name_end] or \
   ".fixedSize(horizontal: false, vertical: true)" not in brand_header[brand_name_start:brand_name_end]:
    raise AssertionError("Campaign page header must wrap the full Brand name")
manage_title = view.index('Text("Manage campaign")')
manage_end = view.index('.accessibilityIdentifier("brand.campaign.manage.', manage_title)
manage_action = view[manage_title:manage_end]
if '.frame(minHeight: 44, alignment: .leading)' not in manage_action or \
   '.contentShape(Rectangle())' not in manage_action:
    raise AssertionError("Manage campaign must expose a reliable 44pt target")
profile_header_start = applicants_view.index("private var profileHeader:")
profile_header_end = applicants_view.index("@ViewBuilder private var profileAvatar:", profile_header_start)
profile_header = applicants_view[profile_header_start:profile_header_end]
campaign_context = profile_header[
    profile_header.index("Text(profileCampaignTitle)"):profile_header.index("Text(campaignKindLabel)")
]
if ".fixedSize(horizontal: false, vertical: true)" not in campaign_context or \
   ".lineLimit(" in campaign_context:
    raise AssertionError("Applicant campaign context must wrap fully at narrow widths and accessibility sizes")
applicant_card_start = applicants_view.index("private func applicantCard(_ applicant: BrandApplicantRow) -> some View {")
applicant_card_end = applicants_view.index("@ViewBuilder private func applicantMetadata(", applicant_card_start)
applicant_card = applicants_view[applicant_card_start:applicant_card_end]
if 'Text(pitch)' not in applicant_card or \
   '.fixedSize(horizontal: false, vertical: true)' not in applicant_card or \
   '.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)' not in applicant_card:
    raise AssertionError("Application pitch must expand fully at accessibility sizes and stay compact at standard size")
if 'Link(destination: url)' not in applicants_view or \
   '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' not in applicants_view:
    raise AssertionError("Application work-sample links must retain a full-width 44pt target")

output_path.write_text(
    "import Foundation\n\n" + policy + "\n\n" + test_path.read_text()
)
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -parse-as-library \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/extracted.swift" \
    -o "$test_dir/campaign-review-routing-tests"
"$test_dir/campaign-review-routing-tests"
printf '%s\n' 'brand-campaign-review-routing PASS'
