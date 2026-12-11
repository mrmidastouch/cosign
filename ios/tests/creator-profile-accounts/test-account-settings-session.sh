#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
fixture="$repo_root/ios/tests/creator-profile-accounts/CreatorAccountSettingsSessionTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-account-settings-session.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$sources" "$fixture" "$test_dir/CompiledTests.swift" <<'PY'
from pathlib import Path
import sys

sources, fixture, output = map(Path, sys.argv[1:])
accounts = (sources / "CreatorProfileAccountsView.swift").read_text()
backend = (sources / "CosignBackend.swift").read_text()
applications = (sources / "CampaignApplicationService.swift").read_text()


def declaration(text, marker):
    start = text.index(marker)
    depth = 0
    for end in range(text.index("{", start), len(text)):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start:end + 1]
    raise AssertionError(f"Unclosed Swift declaration: {marker}")


# Compile the real settings service methods against the mock Supabase transport.
service = declaration(accounts, "enum CreatorAccountSettingsService {")
for unrelated in ("static func loadDeletionConnections(", "static func listPublic("):
    service = service.replace(declaration(service, unrelated), "")

types = [
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
    declaration(applications, "enum CosignSocialPlatform:"),
    declaration(applications, "enum CosignSocialConnectionState:"),
    *(declaration(accounts, marker) for marker in (
        "private struct CreatorAccountSettingsReadParameters:",
        "private struct SetFeaturedCreatorAccountsParameters:",
        "struct CreatorAccountSettingsSnapshot:",
        "struct CreatorAccountSettingsConnection:",
        "struct PendingFeaturedAccountsSave:",
        "enum CreatorAccountSettingsSessionPolicy {",
        "private enum CreatorAccountSettingsServiceError:",
    )),
    service,
]
compiled = fixture.read_text().replace("// Insert production declarations.", "\n\n".join(types))
compiled = compiled.replace("// Insert production recoveryIdentity.", declaration(backend, "static func recoveryIdentity("))
output.write_text(compiled)
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$sources/NativeTikTokConnectionPolicy.swift" "$test_dir/CompiledTests.swift" \
    -o "$test_dir/creator-account-settings-session-tests"
"$test_dir/creator-account-settings-session-tests"
