#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
tests="$repo_root/ios/tests/apple-credential-revocation/AppleCredentialRevocationTests.swift"
preparation_tests="$repo_root/ios/tests/apple-credential-revocation/AppleAuthorizationPreparationTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-apple-credential-revocation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$backend" "$tests" "$test_dir/main.swift" "$preparation_tests" "$test_dir/Preparation.swift" <<'PYTHON'
from pathlib import Path
import sys

backend, tests, output, preparation_tests, preparation_output = map(Path, sys.argv[1:])
source = backend.read_text()

def declaration(marker, text=source):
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
    raise AssertionError(marker)

# Auth model and storage protocol stand-ins for the SDK. The marker, token
# identity parsing, storage synchronization, and invalidation are production code.
header = """
import CryptoKit
import Foundation

protocol AuthLocalStorage: Sendable {
    func store(key: String, value: Data) throws
    func retrieve(key: String) throws -> Data?
    func remove(key: String) throws
}

struct UserIdentity: Codable, Equatable, Sendable {
    let id: String
    let userId: UUID
    let provider: String
}

struct User: Codable, Equatable, Sendable {
    let id: UUID
    let identities: [UserIdentity]?
}

struct Session: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: TimeInterval
    let user: User
}

enum NativeEmailAuthCallbackKind: Sendable {
    case signupConfirmation, recovery
}

enum StaffSupportVerificationPolicy {
    static func acceptsSession(
        expected: EmailRecoverySessionPolicy.Identity, current: Session, verified: Session
    ) -> Bool { false }

    static func isElevated(_ session: Session) -> Bool { false }
}
"""

production = "\n\n".join(declaration(marker) for marker in [
    "enum NativeEmailPKCEContext",
    "enum EmailRecoverySessionPolicy",
    "enum NativeAppleSessionRevocationPolicy",
    "private final class AppAuthStorage",
]).replace(
    "private final class AppAuthStorage", "final class AppAuthStorage", 1
)
identity = declaration("static func recoveryIdentity(_ session: Session)")
output.write_text("\n".join([header, production, f"enum EmailAuthService {{\n{identity}\n}}", tests.read_text()]))

native = backend.with_name("NativeSocialAuthService.swift").read_text()
lifecycle = backend.with_name("AccountLifecycleView.swift").read_text()
view = declaration("private struct AccountLifecycleApplePreparationView:", lifecycle)
commands = [
    ("private enum Readiness {", "enum Readiness {"),
    ("private var isCurrent:", "private var isCurrent:"),
    ("private func loadReadiness()", "private func loadReadiness()"),
    ("private func prepare(_ operation:", "private func prepare(_ operation:"),
]
view_methods = [
    declaration(marker, view).replace(marker, public_marker, 1)
    for marker, public_marker in commands
]
available = lifecycle[lifecycle.index("if NativeAppleRevocationCapture.settingsReady,"):]
available = available[:available.index('Text("After Cosign deletes')]
assert "identity.ownerID == currentAccountUserID, identity.sessionID != nil" in available
assert "request.status == .requested || request.status == .confirmedPendingReview" in available
assert ".id(identity)" in available and ".id(request.id)" in available
assert 'settings-deletion-apple-authorization-status' in view
assert 'settings-deletion-prepare-apple-access' in view
assert '.task(id: preparationID)' in view and 'preparationID = nil' in view
assert "AccountLifecycleService" not in view and "request_account_deletion" not in view

capture = declaration("enum NativeAppleRevocationCapture {", native)
assert "signInWithIdToken" not in capture and "setSession(" not in capture
assert "URLSessionConfiguration.ephemeral" in capture and "AppleRevocationNoRedirects()" in capture
presenter = declaration("func authorize(forceReauthentication:", native)
assert "if requestIdentityDetails { request.requestedScopes = [.email, .fullName] }" in presenter
redirect_policy = declaration("private final class AppleRevocationNoRedirects:", native)
assert "completionHandler(nil)" in redirect_policy
fixture = preparation_tests.read_text().replace(
    "// Insert preparation view methods.", "\n\n    ".join(view_methods)
)
auth = "\n".join([identity, "@MainActor " + declaration("static var activeRecoveryIdentity:")])
preparation_output.write_text("\n\n".join([
    header,
    declaration("enum EmailRecoverySessionPolicy"),
    declaration("enum NativeAppleSessionRevocationPolicy"),
    f"enum EmailAuthService {{\n{auth}\n}}",
    declaration("enum NativeSocialAuthError:", native),
    declaration("enum NativeReauthenticationError:", native),
    "@MainActor " + capture,
    redirect_policy,
    declaration("private struct AppleIDTokenResult:", native),
    fixture,
]))
PYTHON

xcrun swiftc -swift-version 6 -module-cache-path "$test_dir/module-cache" \
    "$test_dir/main.swift" -o "$test_dir/apple-credential-revocation"
"$test_dir/apple-credential-revocation"

xcrun swiftc -swift-version 6 -module-cache-path "$test_dir/module-cache" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$test_dir/Preparation.swift" -o "$test_dir/apple-authorization-preparation"
"$test_dir/apple-authorization-preparation"
