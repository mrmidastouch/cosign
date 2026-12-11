#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-editor-url-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CampaignEditorURLRules {/,/^}/p' "$editor"
} > "$test_dir/CampaignEditorURLRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$editor"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CampaignEditorURLRules.swift" \
    "$repo_root/ios/Cosign/Tests/CampaignEditorHTTPURLRulesTests.swift" \
    -o "$test_dir/campaign-editor-url-rules-tests"
"$test_dir/campaign-editor-url-rules-tests"

python3 - "$editor" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert "guard isValidHTTPURL(value) else" in source and \
       "CampaignEditorURLRules.isValidHTTPURL(raw)" in source, \
    "Optional URL readiness and the required Shop URL must use the shared HTTP rule."
assert "CampaignEditorURLRules.optionalHTTPURLIssue(raw, label: label)" in source, \
    "Draft saving must use the same optional-link rule as live field feedback."
readiness_start = source.index("private var publishReadinessIssues")
readiness_end = source.index("private var canPublish", readiness_start)
readiness = source[readiness_start:readiness_end]
assert "example.url, label: \"Video example \\(index + 1)\"" in readiness and \
       "form.productVideoURL, label: \"Product video URL\"" in readiness, \
    "Publish readiness must reject malformed optional reference and product video URLs."
assert "section: .examples" in readiness and "section: .format" in readiness, \
    "URL readiness issues must route the user to the section containing the field."
assert 'fieldError(message, identifier: "brand.campaign-editor.product-video-url-error")' in source and \
       'brand.campaign-editor.example-\\(index + 1)-url-error' in source, \
    "Invalid optional links must appear beside their fields with stable accessibility identifiers."
assert "^https?://[^[:space:]/]+(/[^[:space:]]*)?$" not in source, \
    "Do not reject valid query-only or fragment-only product links with a narrow regex."
print("Campaign editor URL validation wiring checks passed.")
PY
