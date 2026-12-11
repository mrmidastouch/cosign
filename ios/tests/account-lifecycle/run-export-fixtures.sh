#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-account-export-fixtures.XXXXXX")
trap 'find "$test_dir" -depth -delete' EXIT HUP INT TERM
view="$repo_root/ios/Cosign/Sources/AccountLifecycleView.swift"
resolution="$repo_root/ios/Cosign.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
revision=$(python3 - "$resolution" <<'PY'
import json
import sys

with open(sys.argv[1]) as resolution:
    package = next(pin for pin in json.load(resolution)["pins"] if pin["identity"] == "supabase-swift")
print(package["state"]["revision"])
PY
)

checkout=${COSIGN_SUPABASE_SWIFT_CHECKOUT:-}
if [ -z "$checkout" ]; then
    for candidate in "$HOME/Library/Developer/Xcode/DerivedData"/Cosign-*/SourcePackages/checkouts/supabase-swift; do
        if git -C "$candidate" cat-file -e "$revision^{commit}" 2>/dev/null; then
            checkout=$candidate
            break
        fi
    done
fi
if [ -z "$checkout" ]; then
    printf '%s\n' 'Set COSIGN_SUPABASE_SWIFT_CHECKOUT to a local Supabase Swift checkout containing the pinned revision.' >&2
    exit 1
fi
git -C "$checkout" show "$revision:Sources/Helpers/AnyJSON/AnyJSON.swift" > "$test_dir/AnyJSON.swift"

python3 - "$view" "$test_dir/NativeExportPaths.swift" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()

def block(marker):
    begin = view.index(marker)
    opens = view.index("{", begin)
    level = 0
    for offset in range(opens, len(view)):
        if view[offset] == "{":
            level += 1
        elif view[offset] == "}":
            level -= 1
            if not level:
                return view[begin:offset + 1]
    raise AssertionError(f"Unclosed native export declaration: {marker}")

open_sheet = view[view.index(".sheet(item: $exportShare)"):].split(".onDisappear", 1)[0]
assert "loadData: { try await loadExportShareData(share) }" in open_sheet
activity_sheet = block("private struct AccountDataExportActivitySheet:")
assert "DeferredShareItemProvider.make(filename: filename, contentType: .json, loadData: loadData)" in activity_sheet
assert "UIActivityItemsConfiguration(itemProviders: [provider])" in activity_sheet
assert "fileURL" not in activity_sheet

pure = [
    "private enum AccountLifecycleActionError:",
    "private enum AccountLifecycleIdentityPolicy",
    "struct AccountDataPreparedExport:",
    "struct AccountDataExportShare:",
    "enum AccountDataExportFileStore",
    "private struct AccountLifecycleRequestParameters:",
    "private struct AccountLifecycleConfirmationParameters:",
    "private struct AccountLifecyclePolicyConfirmationParameters:",
]
service = [
    "static func exportAccountData(requestID: UUID, accessToken: String)",
    "private enum Action {",
    "private static func call<Response: Decodable>(",
]
share = [
    "private func exportCredential(",
    "private func mayProvideExport(",
    "private func loadExportShareData(",
]
Path(sys.argv[2]).write_text(
    "import Foundation\nimport CryptoKit\n\n"
    + "\n\n".join(block(marker) for marker in pure)
    + "\n\n@MainActor\nenum AccountLifecycleService {\n"
    + 'static let confirmationPhrase = "DELETE MY COSIGN ACCOUNT"\n'
    + "private static func map(_ error: Error, for action: Action) -> Error { error }\n"
    + "\n\n".join(block(marker) for marker in service)
    + "\n}\n\n@MainActor\nextension ExportShareHarness {\n"
    + "\n\n".join(block(marker).replace("private func", "func", 1) for marker in share)
    + "\n}\n"
)
PY

xcrun swiftc -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$test_dir/module-cache" \
    "$test_dir/AnyJSON.swift" "$test_dir/NativeExportPaths.swift" \
    "$repo_root/ios/tests/account-lifecycle/ProductionVerificationExportTests.swift" \
    -o "$test_dir/native-account-export-fixtures"
"$test_dir/native-account-export-fixtures"
