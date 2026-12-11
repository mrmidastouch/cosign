#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-email-recovery-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
callback="$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift"
{
    printf '%s\n' 'import CryptoKit' 'import Foundation'
    sed -n '/^enum EmailRecoverySessionPolicy {/,/^}/p; /^enum NativeEmailPKCEContext {/,/^}/p; /^actor NativeEmailPKCEOperations {/,/^}/p' "$backend"
    sed -n '/^enum NativeAppleSessionRevocationPolicy {/,/^}/p' "$backend"
    sed -n '/^private final class EphemeralAuthStorage:/,/^}/p; /^private final class AppAuthStorage:/,/^}/p' \
        "$backend" | sed 's/^private //'
    sed -n '/^enum NativeEmailAuthCallbackKind:/,/^}/p; /^enum NativeEmailAuthCallbackError:/,/^}/p' "$callback"
    printf '%s\n' 'enum EmailAuthService {'
    sed -n '/^    static func recoveryIdentity(_ session: Session)/,/^    }/p' "$backend"
    printf '%s\n' '}'
    printf '%s\n' 'extension PKCEBackendHarness {'
    sed -n '/^    static func emailCallbackSession(/,/^    }/p; /^    static func requestEmailAuth<T:/,/^    }/p' "$backend"
    printf '%s\n' '}'
} > "$test_dir/EmailRecoverySessionPolicy.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -swift-version 6 \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/EmailRecoverySessionPolicy.swift" \
  "$repo_root/ios/tests/email-recovery-session/EmailRecoverySessionPolicyTests.swift" \
  -o "$test_dir/email-recovery-policy-tests"
"$test_dir/email-recovery-policy-tests"

python3 - "$backend" "$repo_root/ios/Cosign/Sources/CosignApp.swift" \
    "$repo_root/ios/Cosign/Sources/EmailPasswordRecoveryView.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
app = Path(sys.argv[2]).read_text()
form = Path(sys.argv[3]).read_text()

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
    raise AssertionError(f"Unclosed block: {marker}")

update = block("static func updateRecoveredPassword(")
client = block("static func ephemeralAuthClient(")
assert "let capturedSession = try await activeClient.auth.session" in update
assert "let recoveryClient = try CosignBackend.ephemeralAuthClient()" in update
assert "accessToken: capturedSession.accessToken" in update
assert "refreshToken: capturedSession.refreshToken" in update
assert "recoveryClient.auth.setSession(" in update
assert "recoveryClient.auth.update(" in update
assert "activeClient.auth.update(" not in update
assert "storage: EphemeralAuthStorage()" in client
assert "expectedRecovery.sessionID != nil" in update
assert update.count("activeRecoveryIdentity == expectedRecovery") == 3
link = app[app.index("private func handleEmailAuthURL("):app.index("private func handleBrandWorkEmailVerification(")]
assert link.index("storeRecoveryMarker(.exchanging(") < link.index("CosignBackend.emailCallbackSession(url, kind: callbackKind)") \
    < link.index("storeRecoveryMarker(.recovering(identity))")
assert "auth.session(from: url)" not in link
assert "case .verifierMissing:" in link and "request a new link here" in link
assert "case .requestInProgress:" in link
callback = block("static func emailCallbackSession(")
scope = callback.index("NativeEmailPKCEOperations.shared.perform(kind: kind)")
key = callback.index("sdkVerifierKey(for: config.authStorageKey)")
ready = callback.index("appAuthStorage.retrieve(key: sdkVerifierKey)?.isEmpty == false")
denied = callback.index("throw NativeEmailAuthCallbackError.verifierMissing")
exchange = callback.index("client.auth.session(from: url)")
assert scope < key < ready < denied < exchange
assert callback.count("session(from: url)") == 1 and ".withValue(nil)" not in callback
assert "ephemeralAuthClient()" not in callback
configured = block("private static let configuredClient:")
assert "storage: appAuthStorage" in configured and "storageKey: $0.authStorageKey" in configured
assert "emitLocalSessionAsInitialSession: true" in configured
assert "storage: AuthClient.Configuration.defaultLocalStorage" in source
assert "emailVerifierStorage: NativeEmailVerifierKeychainStorage()" in source
keychain = block("private struct NativeEmailVerifierKeychainStorage:")
read = keychain[keychain.index("func retrieve("):keychain.index("func remove(")]
assert read.index("SecItemCopyMatching(") < read.index("guard status != errSecItemNotFound else { return nil }") < read.index("try check(status)")
assert read.count("return nil") == 1 and "errSecDecode" in read
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in keychain
assert "guard status == errSecSuccess else" in keychain and "NSOSStatusErrorDomain" in keychain
storage = block("private final class AppAuthStorage:")
assert "NativeEmailPKCEContext.storageKey(key)" in storage
assert "mapped == key ? storage : emailVerifierStorage" in storage
assert storage.count("let destination = destination(for: key)") == 3
serialized = block("actor NativeEmailPKCEOperations {")
assert serialized.index("guard !inProgress") < serialized.index("inProgress = true") < serialized.index("NativeEmailPKCEContext.$flow.withValue(kind")
assert "operation: operation" in serialized or "try await operation()" in serialized
assert "defer { inProgress = false }" in serialized
request = block("static func requestEmailAuth<T:")
assert request.index("NativeEmailPKCEOperations.shared.perform(kind: kind)") < request.index("let previous = try appAuthStorage.retrieve(key: sdkVerifierKey)") < request.index("try await request(client)")
assert "case .overRequestRateLimit, .overEmailSendRateLimit:" in request
assert "appAuthStorage.store(key: sdkVerifierKey, value: previous)" in request
assert "appAuthStorage.remove(key: sdkVerifierKey)" in request
for declaration, scope, sdk_call in (
    ("static func signUp(", ".signupConfirmation", "auth.signUp("),
    ("static func resendSignupConfirmation(", ".signupConfirmation", "auth.resend("),
    ("static func requestPasswordRecovery(", ".recovery", "auth.resetPasswordForEmail("),
):
    operation = block(declaration)
    assert operation.index(f"CosignBackend.requestEmailAuth(kind: {scope})") < operation.index(sdk_call)
assert "requestEmailAuth(" not in block("static func signIn(")
assert "!recoveryActionInProgress" in link
launch = app[app.index("private func checkAccount()"):app.index("private func watchAuthChanges()")]
assert launch.index("restoreEmailRecovery(for:") < launch.index("client.auth.user()")
assert ".interrupted(let expected)?" in app and "if !isInterrupted {" in form
assert "updateRecoveredPassword(password, expectedRecovery: expectedRecovery)" in form
assert "signOutRecoverySession(expectedRecovery: expectedRecovery)" in form
print("Email recovery uses an isolated in-memory Auth session for password updates.")
PY

"$swift_compiler" -parse "$backend"
