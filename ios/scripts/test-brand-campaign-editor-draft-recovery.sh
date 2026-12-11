#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-editor-recovery.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
    printf '%s\n' 'import Foundation' 'enum CosignCampaignType { case tiktokShop, ugc, metaAds }'
    sed -n '/^enum CampaignEditorDraftRecoveryPolicy {/,/^}/p' "$editor"
} > "$test_dir/CampaignEditorDraftRecoveryPolicy.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$editor"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CampaignEditorDraftRecoveryPolicy.swift" \
    "$repo_root/ios/Cosign/Tests/CampaignEditorDraftRecoveryPolicyTests.swift" \
    -o "$test_dir/campaign-editor-recovery-tests"
"$test_dir/campaign-editor-recovery-tests"

python3 - "$editor" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert '"CampaignEditorLocalDrafts"' in source and '"draft.json"' in source, \
    "The editor must persist a campaign-scoped local recovery copy."
assert "write(to: url, options: .atomic)" in source, \
    "Local recovery writes must be atomic."
assert "FileProtectionType.completeUntilFirstUserAuthentication" in source and \
       "values.isExcludedFromBackup = true" in source, \
    "Local campaign drafts must remain device-protected and excluded from backups."
assert ".onChange(of: form)" in source and "persistLocalDraftRecovery()" in source, \
    "Unsaved form edits must refresh their local recovery copy."
assert "matchesCurrentVersion(" in source and "localDraftRecoveryPanel" in source and \
       'Button("Restore local edits")' in source and 'Button("Discard")' in source, \
    "Exact-version edits must auto-restore; older copies must have explicit recovery controls."
assert "if form == confirmedForm" in source and "CampaignEditorLocalDraftStore.clear(" in source, \
    "A confirmed server save must remove the redundant local recovery copy."
load_start = source.index("@MainActor private func load()")
recovery_start = source.index("if let localDraft {", load_start)
recovery_end = source.index("            loading = false", recovery_start)
recovery = source[recovery_start:recovery_end]
assert "shouldDeferLocalDraftDuringSaveRetry(" in recovery and \
       "localFormMatchesPendingSave: pending?.form == localDraft.form" in recovery and \
       "pendingLocalDraftRecovery = localDraft" in recovery, \
    "Later local edits must remain recoverable while an exact save retry is pending."
assert "shouldOfferOlderVersionRecovery(" in recovery and \
       "localFormMatchesConfirmedForm: localDraft.form == confirmedForm" in recovery and \
       "localFormMatchesPendingSave: pending?.form == localDraft.form" in recovery, \
    "Older local recovery should only be offered when the saved form differs from both confirmed and pending data."
panel_start = source.index("@ViewBuilder private var localDraftRecoveryPanel")
panel_end = source.index("@MainActor private func persistLocalDraftRecovery", panel_start)
deferred_panel = source[panel_start:panel_end]
assert "Retry the original save before restoring these edits." in deferred_panel and \
       ".disabled(pending != nil)" in deferred_panel, \
    "The UI must explain and enforce that later local edits wait until the original save is confirmed."
print("Campaign editor local recovery wiring checks passed.")
PY
