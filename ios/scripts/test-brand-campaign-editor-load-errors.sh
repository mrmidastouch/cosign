#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
snapshot_service="$repo_root/ios/Cosign/Sources/CampaignSnapshotService.swift"
test_file="$repo_root/ios/Cosign/Tests/CampaignEditorLoadErrorPresentationTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-editor-load-errors.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^private enum CampaignEditorError:/,/^}/p' "$editor"
  sed -n '/^enum CampaignSnapshotServiceError:/,/^}/p' "$snapshot_service"
  sed -n '/^enum CampaignEditorLoadErrorPresentation {/,/^}/p' "$editor"
} > "$test_dir/CampaignEditorLoadErrorPresentation.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$editor"
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignEditorLoadErrorPresentation.swift" \
  "$test_file" \
  -o "$test_dir/campaign-editor-load-error-tests"
"$test_dir/campaign-editor-load-error-tests"

python3 - "$editor" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
load = source[source.index("@MainActor private func load()"):
              source.index("@MainActor private func isCurrentLoad(")]
assert "loadError = CampaignEditorLoadErrorPresentation.message(for: error)" in load, \
    "Campaign loading must use the safe user-facing error mapping."
assert "loadError = error.localizedDescription" not in load, \
    "Raw infrastructure errors must not reach campaign editor copy."
assert "if let campaignError = error as? CampaignEditorError" in source and \
       "return campaignError.localizedDescription" in source, \
    "Known campaign state and access messages should remain actionable."
print("Campaign editor load error wiring checks passed.")
PY
