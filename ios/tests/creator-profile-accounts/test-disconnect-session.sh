#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
test_source="$repo_root/ios/tests/creator-profile-accounts/DisconnectSessionTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-disconnect-session.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$sources" "$test_source" "$test_dir/DisconnectSessionTests.swift" <<'PY'
from pathlib import Path
import sys

source_dir, fixture, output = map(Path, sys.argv[1:])


def declaration(text, marker):
    start = text.index(marker)
    opening = text.index("{", start)
    depth = 0
    for end in range(opening, len(text)):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start:end + 1]
    raise AssertionError(f"Unclosed Swift declaration: {marker}")


backend = (source_dir / "CosignBackend.swift").read_text()
account = (source_dir / "CreatorProfileAccountsView.swift").read_text()
applications = (source_dir / "CampaignApplicationService.swift").read_text()
types = [
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
    declaration(account, "struct CreatorAccountSettingsConnection:"),
    declaration(applications, "enum CosignSocialPlatform:"),
    declaration(applications, "enum CosignSocialConnectionState:"),
]
types += [
    "@MainActor private enum EmailAuthService {\n"
    + "\n".join(declaration(backend, marker) for marker in (
        "static var activeRecoveryIdentity:",
        "static func recoveryIdentity(",
    ))
    + "\n}"
]
for provider in ("Instagram", "TikTok", "YouTube"):
    source = (source_dir / f"Native{provider}ConnectionService.swift").read_text()
    for kind in ("DisconnectRequest", "DisconnectResponse", "FunctionError"):
        types.append(declaration(source, f"private struct Native{provider}{kind}:"))
    if provider != "Instagram":
        types.append(declaration(source, f"enum Native{provider}DisconnectionOutcome:"))
    method = declaration(source, "static func disconnect(")
    assert "expectedSession: EmailRecoverySessionPolicy.Identity" in method, provider
    types.append("@MainActor enum Native" + provider + "ConnectionService {\n" + method + "\n}")

output.write_text(fixture.read_text().replace("// Insert production types and methods.", "\n\n".join(types)))
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$sources/NativeInstagramConnectionPolicy.swift" \
    "$sources/NativeTikTokConnectionPolicy.swift" \
    "$test_dir/DisconnectSessionTests.swift" -o "$test_dir/disconnect-session-tests"
"$test_dir/disconnect-session-tests"
