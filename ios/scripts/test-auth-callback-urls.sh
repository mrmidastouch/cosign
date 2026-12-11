#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-auth-callback-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift" \
  "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
  "$repo_root/ios/Cosign/Sources/NativeTikTokConnectionPolicy.swift" \
  "$repo_root/ios/Cosign/Sources/NativeInstagramConnectionPolicy.swift" \
  "$repo_root/ios/Cosign/Tests/NativeAuthCallbackURLTests.swift" \
  -o "$test_dir/native-auth-callback-tests"
"$test_dir/native-auth-callback-tests"

python3 - "$repo_root/ios/Cosign/Sources/CosignApp.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private func handleEmailAuthURL(_ url: URL) async {")
end = source.index("\n    }\n}", start)
callback = source[start:end]
guard = callback.index("emailCallbackPayloadDisposition(")
exchange = callback.index("CosignBackend.emailCallbackSession(url, kind: callbackKind)")
assert guard < exchange, "Email callback payloads must be validated before exchanging a session."
assert "== .authorizationCode" in callback[guard:exchange]
assert "NativeEmailAuthCallbackError.providerRejected" in callback[guard:exchange]
print("Email callback error handling is checked before session exchange.")
PY

python3 - "$repo_root/ios/Cosign/Sources/CosignApp.swift" "$repo_root/ios/Cosign/Sources/NativeTikTokCallbackForwarder.swift" <<'PY'
from pathlib import Path
import sys

app = Path(sys.argv[1]).read_text()
tiktok = Path(sys.argv[2]).read_text()
assert ".onOpenURL { url in" in app and "handleEmailAuthURL(url)" in app, \
    "The existing email callback route must remain installed."
assert "TikTokURLHandler.handleOpenURL(url)" in tiktok, \
    "TikTok URL callbacks must be forwarded to the official SDK."
assert ".onContinueUserActivity(NSUserActivityTypeBrowsingWeb)" in tiktok, \
    "TikTok Universal Links must be forwarded to the official SDK."
print("Email auth and TikTok URL/Universal Link callbacks are routed independently.")
PY

python3 - "$repo_root/ios/Cosign/Sources/CosignApp.swift" \
  "$repo_root/ios/Cosign/Sources/OnboardingDraftService.swift" \
  "$repo_root/ios/Cosign/Sources/BrandReviewStepView.swift" \
  "$repo_root/supabase/functions/brand-work-email-verification/index.ts" <<'PY'
from pathlib import Path
import sys

app = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
review = Path(sys.argv[3]).read_text()
edge = Path(sys.argv[4]).read_text()
assert "brandWorkEmailVerificationToken(" in app
assert "handleBrandWorkEmailVerification(token: token)" in app
assert "consumeBrandWorkEmailVerification(token: token)" in app
assert "let target = \"ios\"" in service
assert "Open it on this iPhone to verify your work email." in review
assert "CosignBackend.publicClient" in service
assert "BrandWorkEmailVerificationRetryPolicy.verify" in service
assert "nativeCallback: body.target === \"ios\"" in edge
print("Native Brand work-email links route to the gated consumer and its replay path.")
PY

python3 - "$repo_root/ios/Cosign/Sources/NativeSocialAuthService.swift" "$test_dir/apple-presenter.swift" \
  "$repo_root/ios/Cosign/Sources/CosignApp.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
provider_start = source.index("enum NativeSocialAuthProvider")
provider_end = source.index("\nenum NativeSocialAuthConfiguration", provider_start)
provider = source[provider_start:provider_end]
assert "case .google: NativeOAuthIdentityScopes.google" in provider
assert "callbackSchemeIsRegistered" in source
enabled_start = source.index("static func isEnabled(")
enabled_end = source.index("\n    private static func providerIsEnabledForResolvedBackend", enabled_start)
enabled_policy = source[enabled_start:enabled_end]
assert "if provider == .google, !callbackSchemeIsRegistered" in enabled_policy, \
    "Only browser OAuth must depend on the registered custom URL callback scheme."

apple_start = source.index("if provider == .apple {")
apple_end = source.index("\n        guard let redirectTo", apple_start)
apple_flow = source[apple_start:apple_end]
assert "ASAuthorizationAppleIDProvider().createRequest()" in source
assert "request.nonce = Self.sha256(rawNonce)" in source
assert "requestedScopes = [.email, .fullName]" in source
assert "signInWithIdToken(" in apple_flow
assert apple_flow.index("AppleIDAuthorizationPresenter.shared.authorize(") < \
       apple_flow.index("try Task.checkCancellation()") < apple_flow.index("signInWithIdToken("), \
    "A success callback that races task cancellation must never dispatch an Apple token exchange."
assert "idToken: appleIdentity.identityToken" in apple_flow
assert "nonce: appleIdentity.rawNonce" in apple_flow
assert "credential.identityToken" in source
assert "subject: credential.user" in source
assert apple_flow.count("CosignBackend.rememberAppleSession(session, subject: appleIdentity.subject)") == 2
capture_call = "NativeAppleRevocationCapture.schedule(appleIdentity, session: session, authClient: client)"
assert source.count(capture_call) == 2 and apple_flow.count(capture_call) == 2
reauth_branch, sign_in_branch = apple_flow.split("return ownerID", 1)
assert reauth_branch.index("SensitiveReauthenticationSession.install(") < reauth_branch.index(capture_call)
assert sign_in_branch.index("CosignBackend.rememberAppleSession") < sign_in_branch.index(capture_call)
assert sign_in_branch.index(capture_call) < sign_in_branch.index("NativeReferralSignupAttribution.recordIfEligible")
assert "CancellationError()" in source
apple_presenter_start = source.index("private final class AppleIDAuthorizationPresenter")
apple_presenter_end = source.index("\n@MainActor\nprivate final class OAuthSessionPresenter", apple_presenter_start)
apple_presenter = source[apple_presenter_start:apple_presenter_end]
assert "debug(" not in apple_presenter and "print(" not in apple_presenter, \
    "Apple tokens and provider errors must not be written to logs."
success = apple_presenter.split("didCompleteWithAuthorization authorization: ASAuthorization", 1)[1].split(
    "didCompleteWithError error: Error", 1
)[0]
failure = apple_presenter.split("didCompleteWithError error: Error", 1)[1].split("func presentationAnchor", 1)[0]
identity_guard = "guard controller === activeController, let attemptID = activeAttemptID else { return }"
assert success.index(identity_guard) < success.index("let rawNonce = activeRawNonce") < success.index("finish(.success(")
assert failure.index(identity_guard) < failure.index("authorizationError.code == .canceled") < failure.index("finish(.failure(")
assert "self?.cancelPendingAuthorization(attemptID)" in apple_presenter
finish = apple_presenter.split("private func finish(", 1)[1].split("private func cancelPendingAuthorization(", 1)[0]
resume = finish.index("continuation.resume(with: result)")
assert "guard activeAttemptID == attemptID, let continuation = pendingContinuation else { return }" in finish[:resume]
for state in ("pendingContinuation", "activeController", "activeAttemptID", "activeRawNonce", "presentationWindow"):
    assert f"{state} = nil" in finish[:resume]
cancel = apple_presenter.split("private func cancelPendingAuthorization(", 1)[1].split("private func foregroundPresentationWindow(", 1)[0]
assert cancel.index("guard activeAttemptID == attemptID") < cancel.index("let controller = activeController") < \
       cancel.index("finish(.failure(CancellationError()), attemptID: attemptID)") < cancel.index("controller?.cancel()")

# Compile the production lifecycle and nonce code with only the native window
# and framework callback types replaced. The cancellation handler stays real.
window_start = apple_presenter.index("    private func foregroundPresentationWindow()")
window_end = apple_presenter.index("    private static func makeRawNonce()", window_start)
presenter_body = (apple_presenter[apple_presenter.index("{") + 1:window_start]
                  + "    private func foregroundPresentationWindow() -> UIWindow? { UIWindow() }\n\n"
                  + apple_presenter[window_end:])
token_result = source[source.index("private struct AppleIDTokenResult:"):source.index("/// Presents Apple's native")]
Path(sys.argv[2]).write_text("import CryptoKit\nimport Foundation\n\n" + token_result
    + "@MainActor private final class AppleIDAuthorizationPresenter {" + presenter_body)

oauth_start = source.index("getOAuthSignInURL(")
oauth_end = source.index("\n        )", oauth_start)
oauth_call = source[oauth_start:oauth_end]
assert "provider: .google" in oauth_call
assert "scopes: provider.authorizationScopes" in oauth_call, \
    "Google OAuth must pass its explicit identity-only scopes."
assert "gmail" not in oauth_call.lower() and "drive" not in oauth_call.lower()
assert "NativeAuthCallbackURL.matchesAuthorizationCallback(" in source
assert "auth.session(from: callbackURL)" in source
app = Path(sys.argv[3]).read_text()
check = app.split("private func checkAppleCredential() async {", 1)[1].split("private func signOutLocally()", 1)[0]
assert "ASAuthorizationAppleIDProvider.credentialRevokedNotification" in app
assert "!CosignBackend.productionAccountEntryClosed" in check
assert check.index("credentialState(forUserID: check.subject)") < check.index("state == .revoked") < check.index("CosignBackend.invalidateAppleSession(check)")
assert check.index("CosignBackend.invalidateAppleSession(check)") < check.index("CosignBackend.endInvalidatedAppleSession(accessToken: token)")
assert check.index("EmailAuthService.activeRecoveryIdentity == nil") < check.index("authCallbackEpoch.beginCallback()")
print("Native Apple ID token sign-in validates the callback/token and binds the nonce; Google OAuth keeps its scoped callback flow.")
PY

cat >> "$test_dir/apple-presenter.swift" <<'SWIFT'

private enum NativeSocialAuthError: Error { case couldNotStartSession, callbackRejected }
private final class UIWindow {}
private typealias ASPresentationAnchor = UIWindow

private final class ASAuthorizationAppleIDProvider {
    func createRequest() -> AppleRequest { AppleRequest() }
}

private final class AppleRequest {
    enum Scope: Equatable { case email, fullName }
    enum Operation: Equatable { case operationLogin }
    var requestedScopes: [Scope] = []
    var nonce: String?
    var requestedOperation: Operation?
}

private struct ASAuthorizationAppleIDCredential {
    let identityToken: Data?
    let authorizationCode: Data?
    let user = "synthetic-apple-user"
}
private struct ASAuthorization { let credential: Any }
private struct ASAuthorizationError: Error {
    enum Code { case canceled, failed }
    let code: Code
}

@MainActor private final class ASAuthorizationController {
    static var latest: ASAuthorizationController?
    let request: AppleRequest
    weak var delegate: AppleIDAuthorizationPresenter?
    weak var presentationContextProvider: AppleIDAuthorizationPresenter?
    private(set) var cancellations = 0

    init(authorizationRequests: [AppleRequest]) { request = authorizationRequests[0] }
    func performRequests() { Self.latest = self }
    func cancel() {
        cancellations += 1
        fail(.canceled)
    }

    func succeed(_ token: String, authorizationCode: Data? = nil) {
        delegate?.authorizationController(controller: self, didCompleteWithAuthorization: ASAuthorization(
            credential: ASAuthorizationAppleIDCredential(identityToken: Data(token.utf8), authorizationCode: authorizationCode)
        ))
    }

    func fail(_ code: ASAuthorizationError.Code) {
        delegate?.authorizationController(controller: self, didCompleteWithError: ASAuthorizationError(code: code))
    }
}

extension AppleIDAuthorizationPresenter {
    fileprivate var attemptForTest: UUID? { activeAttemptID }
    fileprivate func deliverQueuedCancellationForTest(_ attemptID: UUID) {
        cancelPendingAuthorization(attemptID)
    }
}

@main private enum ApplePresenterChecks {
    @MainActor static func main() async throws {
        let presenter = AppleIDAuthorizationPresenter.shared
        let firstTask = Task { try await presenter.authorize(forceReauthentication: false) }
        let first = await nextController(after: nil)
        let firstAttempt = presenter.attemptForTest!
        first.fail(.canceled)
        await assertCancelled(firstTask)
        precondition(presenter.attemptForTest == nil && first.cancellations == 0)

        let secondTask = Task { try await presenter.authorize(forceReauthentication: true) }
        let second = await nextController(after: first)
        let secondAttempt = presenter.attemptForTest!
        let secondNonceHash = second.request.nonce
        do {
            _ = try await presenter.authorize(forceReauthentication: false)
            preconditionFailure("An overlapping request must not replace the active Apple sheet")
        } catch NativeSocialAuthError.couldNotStartSession { }
        first.succeed("obsolete-synthetic-token")
        first.fail(.failed)
        first.fail(.canceled)
        presenter.deliverQueuedCancellationForTest(firstAttempt)
        precondition(presenter.attemptForTest == secondAttempt && second.cancellations == 0)
        precondition(second.request.requestedScopes == [.email, .fullName])
        precondition(second.request.requestedOperation == .operationLogin)
        let captureCode = Data("synthetic-authorization-code".utf8)
        second.succeed("current-synthetic-token", authorizationCode: captureCode)
        let current = try await secondTask.value
        let currentHash = SHA256.hash(data: Data(current.rawNonce.utf8)).map { String(format: "%02x", $0) }.joined()
        precondition(current.identityToken == "current-synthetic-token" && current.rawNonce.count == 32)
        precondition(current.subject == "synthetic-apple-user")
        precondition(current.authorizationCode == captureCode)
        precondition(currentHash == secondNonceHash && currentHash != first.request.nonce)
        second.succeed("duplicate-synthetic-token")
        precondition(presenter.attemptForTest == nil)

        let noCodeTask = Task { try await presenter.authorize(forceReauthentication: false) }
        let noCode = await nextController(after: second)
        noCode.succeed("successful-token-without-authorization-code")
        let noCodeResult = try await noCodeTask.value
        precondition(noCodeResult.authorizationCode == nil && noCodeResult.identityToken == "successful-token-without-authorization-code")

        let thirdTask = Task { try await presenter.authorize(forceReauthentication: false) }
        let third = await nextController(after: noCode)
        thirdTask.cancel()
        await assertCancelled(thirdTask)
        precondition(third.cancellations == 1 && presenter.attemptForTest == nil)

        var exchanges = 0
        let racingTask = Task {
            _ = try await presenter.authorize(forceReauthentication: false)
            try Task.checkCancellation()
            exchanges += 1
        }
        let racing = await nextController(after: third)
        racingTask.cancel()
        racing.succeed("late-synthetic-token")
        await assertCancelled(racingTask)
        precondition(exchanges == 0 && presenter.attemptForTest == nil)

        let rejectedTask = Task { try await presenter.authorize(forceReauthentication: false) }
        let rejected = await nextController(after: racing)
        rejected.fail(.failed)
        do {
            _ = try await rejectedTask.value
            preconditionFailure("An active Apple error must reject that attempt")
        } catch NativeSocialAuthError.callbackRejected { }
        precondition(presenter.attemptForTest == nil)
        print("Apple presenter lifecycle passed: stale callbacks and cancellation, token/nonce binding, and current cancellation before exchange.")
    }

    @MainActor private static func nextController(after previous: ASAuthorizationController?) async -> ASAuthorizationController {
        for _ in 0..<1000 {
            if let current = ASAuthorizationController.latest, current !== previous { return current }
            await Task.yield()
        }
        preconditionFailure("The Apple attempt did not start")
    }

    @MainActor private static func assertCancelled<Value: Sendable>(_ task: Task<Value, Error>) async {
        do {
            _ = try await task.value
            preconditionFailure("Expected Apple authorization cancellation")
        } catch is CancellationError { }
        catch { preconditionFailure("Unexpected Apple authorization result") }
    }
}
SWIFT

"$swift_compiler" -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/apple-presenter.swift" -o "$test_dir/apple-presenter"
"$test_dir/apple-presenter"
sh "$repo_root/ios/tests/apple-credential-revocation/run.sh"

python3 - "$repo_root/ios/Cosign/Sources/CosignApp.swift" \
  "$repo_root/ios/Cosign/Sources/EmailAuthPreviewView.swift" \
  "$repo_root/ios/Cosign/Sources/CosignBackend.swift" \
  "$repo_root/web/src/app/.well-known/apple-app-site-association/route.ts" <<'PY'
from pathlib import Path
import sys

app, auth, backend, association = (Path(path).read_text() for path in sys.argv[1:])
assert "NativeReferralSignupIntent.code(from: url)" in app
assert "pendingReferralSignupValue = stored" in app
assert "referralCode: NativeReferralSignupIntent.pendingCode(" in app
assert "prunePendingReferralSignup()" in app
account_check_start = app.index("private func checkAccount() async {")
account_check_end = app.index("\n    /// Keeps the account gate aligned", account_check_start)
assert "consumePendingReferralSignup()" in app[account_check_start:account_check_end], \
    "A restored authenticated session must clear signup-only referral context."
assert "referralCode: referralCode" in auth
assert '"cosign_referral_code"' in backend
assert '"?": { mode: "signup", ref: "*" }' in association
print("Referral Universal Links route into signup and preserve attribution through auth metadata.")
PY

python3 - "$repo_root/ios/Cosign/Sources/NativeInstagramConnectionService.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift" <<'PY'
from pathlib import Path
import sys

service, calendar, performance = (Path(path).read_text() for path in sys.argv[1:])

def function_body(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[opening + 1:index]
    raise AssertionError(f"Unclosed function body: {marker}")

connect = function_body(service, "static func connect(")
recovery = function_body(service, "private static func readCompletion(")
calendar_access = function_body(calendar, "@MainActor private func enablePostAccess(connectionID: UUID) async {")

identity_index = connect.index("let identity = EmailAuthService.recoveryIdentity(session)")
start_index = connect.index('requestClient.functions.invoke(\n                "instagram-connection"')
assert identity_index < start_index, "Recovery identity must be captured before provider authorization starts."
assert connect.index("authClient.auth.currentSession?.user.id == expectedOwnerID") < start_index
assert connect.index("resolveSavedSetup(in: store, session: session)") < start_index
assert 'return outcome == .connected ? .recoveredConnection : outcome' in connect
assert connect.index("try keychain.save(authorization)") < connect.index("InstagramOAuthSessionPresenter.shared.authenticate(")
assert "NativeInstagramConnectionService.connect(expectedOwnerID: ownerID)" in calendar_access
assert connect.count("await recoverCompletion(") == 3, \
    "Only failed/invalid callbacks, browser cancellation, and uncertain errors should read the receipt."
assert "case .connected:\n                return .connected" in connect
assert "case .cancelled:\n                return .cancelled" in connect
failed_callback = connect.split("case .failed, .invalid:", 1)[1].split("\n            }", 1)[0]
assert "of: validated, session: session, preservePending: saved != nil" in failed_callback
browser_cancel = connect.split("} catch is CancellationError {", 1)[1].split("\n        } catch let FunctionsError", 1)[0]
assert "recoverCompletion(of: attempt, session: session)" in browser_cancel
assert "await cancel(client: requestClient, state: attempt.state)" in browser_cancel
assert "if Task.isCancelled, saved != nil" in browser_cancel and "keepSavedSetup = true" in browser_cancel

assert "SHA256.hash(data: Data(state.utf8))" in function_body(service, "private static func hashState(")
assert "readCompletion(stateHash: hashState(attempt.state), session: session, preservePending: preservePending)" in function_body(service, "private static func recoverCompletion(")
assert "p_state_hash: stateHash" in recovery
assert "URLSessionConfiguration.ephemeral" in recovery
assert "configuration.timeoutIntervalForRequest = 2.5" in recovery
assert "configuration.timeoutIntervalForResource = 2.5" in recovery
assert "client(accessToken: session.accessToken, session: receiptSession)" in recovery
assert "EmailAuthService.activeRecoveryIdentity == identity" in recovery
assert "for delay in [0, 300, 900]" in recovery
assert '.rpc("get_my_instagram_ios_oauth_completion", params: parameters)' in recovery
assert "case .completed: return .connected" in recovery
assert "case .processing: unresolved = true" in recovery
assert "case .pending: unresolved = preservePending" in recovery
assert "case .unavailable: return nil" in recovery
assert 'error.code == "PGRST202"' in recovery and 'catch {\n                unresolved = true' in recovery
assert 'return preservePending ? .completionUnconfirmed : nil' in recovery
assert "return unresolved ? .completionUnconfirmed : nil" in recovery
assert ".functions.invoke(" not in recovery and "InstagramOAuthSessionPresenter" not in recovery, \
    "Receipt recovery must be read-only and must not re-exchange provider authorization."
saved = function_body(service, "private static func resolveSavedSetup(")
assert saved.index('authorization.canRecover(sessionID: identity.sessionID)') < saved.index('stateHash: authorization.stateHash, session: session, preservePending: true')
assert saved.index('EmailAuthService.activeRecoveryIdentity == identity', saved.index('await readCompletion')) < saved.index('return outcome')
assert all(call not in saved for call in (".functions.invoke(", "InstagramOAuthSessionPresenter", "cancel(client:"))
restore = function_body(service, "private func restoreSetup(")
assert 'resumeSavedSetup(expectedOwnerID: expectedOwnerID)' in restore and 'await onConnected(false)' in restore
performance_panel = performance[performance.index('CreatorInstagramConnectionPanel('):]
assert performance_panel.index('await reload(expectedOwnerID: expectedOwnerID)') < performance_panel.index('guard allowProviderRefresh, connectionStatusOwnerID == expectedOwnerID') < performance_panel.index('await refresh(connectionID:')

instagram_branch = calendar_access.split('if platform == "instagram" {', 1)[1].split('} else if platform == "youtube" {', 1)[0]
unconfirmed = instagram_branch.split("case .completionUnconfirmed:", 1)[1].split("case .cancelled:", 1)[0]
assert "await reload()" in unconfirmed and "return" in unconfirmed
assert "connected = true" not in unconfirmed
assert "Cosign couldn’t confirm Instagram access yet." in unconfirmed
assert "guard operationID == request, self.ownerID == ownerID else { return }" in instagram_branch
assert "case .cancelled:" in instagram_branch and "No account settings were changed." in instagram_branch
assert "connected = true" in instagram_branch.split("case .connected, .recoveredConnection:", 1)[1].split("case .completionUnconfirmed:", 1)[0]
assert "connected = true" not in instagram_branch.split("case .completionUnconfirmed:", 1)[1].split("case .cancelled:", 1)[0]
print("Instagram OAuth recovery source checks passed: hashed-state read, same-session bounds, outcomes, and Calendar state guards.")
PY

cat > "$test_dir/instagram-recovery-harness.swift" <<'SWIFT'
import CryptoKit
import Foundation

enum MockReceipt {
    case completed
    case pending
    case processing
    case unavailable
    case missingRPC
    case rpcError
}

enum MockOutcome: Equatable {
    case connected
    case completionUnconfirmed
    case signInRequired
}

struct MockReceiptReader {
    let replies: [MockReceipt]
    let sameAuthIdentityBeforeAndAfterRead: Bool
    private(set) var readStateHashes: [String] = []
    private(set) var delays: [Int] = []
    private(set) var readCount = 0
    private(set) var providerExchangeCount = 0

    mutating func recover(state: String, preservePending: Bool = false) -> MockOutcome? {
        guard sameAuthIdentityBeforeAndAfterRead else { return .signInRequired }
        let stateHash = SHA256.hash(data: Data(state.utf8))
            .map { String(format: "%02x", $0) }.joined()
        var unresolved = false
        for delay in [0, 300, 900] {
            delays.append(delay)
            let reply = replies[min(readCount, replies.count - 1)]
            readCount += 1
            readStateHashes.append(stateHash)
            switch reply {
            case .completed: return .connected
            case .processing: unresolved = true
            case .pending: unresolved = preservePending
            case .unavailable: return nil
            case .missingRPC: return preservePending ? .completionUnconfirmed : nil
            case .rpcError: unresolved = true
            }
        }
        return unresolved ? .completionUnconfirmed : nil
    }
}

@main
enum InstagramRecoveryHarness {
    static func main() {
        let state = "state-value-that-never-leaves-the-local-mock"
        let expectedHash = SHA256.hash(data: Data(state.utf8))
            .map { String(format: "%02x", $0) }.joined()

        var completed = MockReceiptReader(replies: [.completed], sameAuthIdentityBeforeAndAfterRead: true)
        precondition(completed.recover(state: state) == .connected)
        precondition(completed.readCount == 1 && completed.readStateHashes == [expectedHash])

        var processing = MockReceiptReader(replies: [.processing], sameAuthIdentityBeforeAndAfterRead: true)
        precondition(processing.recover(state: state) == .completionUnconfirmed)
        precondition(processing.delays == [0, 300, 900] && processing.readCount == 3)
        precondition(Set(processing.readStateHashes) == [expectedHash])

        var transientError = MockReceiptReader(replies: [.rpcError], sameAuthIdentityBeforeAndAfterRead: true)
        precondition(transientError.recover(state: state) == .completionUnconfirmed)
        precondition(transientError.delays == [0, 300, 900])

        var pendingAfterProcessing = MockReceiptReader(
            replies: [.processing, .pending], sameAuthIdentityBeforeAndAfterRead: true
        )
        precondition(pendingAfterProcessing.recover(state: state) == nil)

        var savedPending = MockReceiptReader(replies: [.pending], sameAuthIdentityBeforeAndAfterRead: true)
        precondition(savedPending.recover(state: state, preservePending: true) == .completionUnconfirmed)
        precondition(Set(savedPending.readStateHashes) == [expectedHash] && savedPending.providerExchangeCount == 0)

        var missingRPC = MockReceiptReader(replies: [.missingRPC], sameAuthIdentityBeforeAndAfterRead: true)
        precondition(missingRPC.recover(state: state) == nil && missingRPC.readCount == 1)
        var savedMissingRPC = MockReceiptReader(replies: [.missingRPC], sameAuthIdentityBeforeAndAfterRead: true)
        precondition(savedMissingRPC.recover(state: state, preservePending: true) == .completionUnconfirmed)

        var changedSession = MockReceiptReader(replies: [.completed], sameAuthIdentityBeforeAndAfterRead: false)
        precondition(changedSession.recover(state: state) == .signInRequired)
        precondition(changedSession.readCount == 0)

        precondition(completed.providerExchangeCount == 0)
        precondition(processing.providerExchangeCount == 0)
        print("Mocked Instagram recovery receipt matrix passed.")
    }
}
SWIFT

"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/instagram-recovery-harness.swift" \
  -o "$test_dir/instagram-recovery-harness"
"$test_dir/instagram-recovery-harness"
