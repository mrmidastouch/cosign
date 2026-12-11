#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-ugc-posting-model.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swiftc -frontend -parse "$editor"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum UGCCampaignPostingModelSuggestion:/,/^}/p' "$editor"
} > "$test_dir/UGCCampaignPostingModelSuggestion.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/UGCCampaignPostingModelSuggestion.swift" \
    "$repo_root/ios/Cosign/Tests/UGCCampaignPostingModelSuggestionTests.swift" \
    -o "$test_dir/ugc-posting-model-tests"
"$test_dir/ugc-posting-model-tests"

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

ugc_fields = source[source.index("} else if kind == .ugc {"):source.index("} else {", source.index("} else if kind == .ugc {"))]
suggestions = block("private var ugcPostingModelSuggestions")
assert 'field("Posting model", text: $form.postingModel, required: true)' in ugc_fields
assert "ugcPostingModelSuggestions" in ugc_fields
assert "form.postingModel = suggestion.rawValue" in suggestions
assert "UGCCampaignPostingModelSuggestion.allCases" in suggestions
assert 'accessibilityIdentifier("brand.campaign-editor.ugc-posting-suggestions")' in suggestions
assert "You can edit the wording afterward." in suggestions
assert "Make clear whether the Creator posts on an existing or new account" in ugc_fields
assert 'if trimmed(form.postingModel).isEmpty' in source, \
    "The existing required-posting-model publish validation must remain active."
print("UGC posting model picker and required-field wiring checks passed.")
PY
