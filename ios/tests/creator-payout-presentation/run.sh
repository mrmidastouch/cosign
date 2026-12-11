#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_source="$repo_root/ios/Cosign/Sources/CreatorStripePayoutSetupView.swift"
app_source="$repo_root/ios/Cosign/Sources/CosignApp.swift"
host_source="$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
wallet_source="$repo_root/ios/Cosign/Sources/CreatorWalletLedgerService.swift"
tests="$repo_root/ios/tests/creator-payout-presentation/CreatorStripeConnectReturnTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-payout-presentation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -frontend -parse "$view_source" "$app_source"

python3 - "$view_source" "$app_source" "$test_dir" "$host_source" "$wallet_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
app = Path(sys.argv[2]).read_text()
test_dir = Path(sys.argv[3])
host = Path(sys.argv[4]).read_text()
wallet = Path(sys.argv[5]).read_text()

def declaration(marker: str, text: str = source) -> str:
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
    raise AssertionError(f"Unclosed declaration: {marker}")

body = declaration("var body: some View")
header = declaration("private var payoutHeader: some View")
identity = declaration("private func payoutIdentity(compact: Bool)")
badge = declaration("private var statusBadge: some View")
return_policy = declaration("enum CreatorStripeConnectReturn {")
connect_mode = declaration("enum CreatorStripeConnectMode:")
build_gate = declaration("enum CreatorStripeConnectBuildGate {")
policy_file = test_dir / "CreatorStripeConnectReturn.swift"
policy_file.write_text("import Foundation\n\n" + "\n\n".join((
    return_policy, connect_mode, build_gate,
    declaration("enum SupabaseBackendHostPolicy {", host),
    declaration("enum NativeWorkspaceAvailability {", host),
)) + "\n")
assert "payoutHeader" in body, "The payout status should use its adaptive header."
assert "ViewThatFits(in: .horizontal)" in header, \
    "The payout header should stack when the status badge crowds the description."
assert "payoutIdentity(compact: true)" in header and \
       "payoutIdentity(compact: false)" in header, \
    "The payout header should provide compact and wrapping identity layouts."
assert header.count("statusBadge") == 2, \
    "Both payout header layouts should preserve the status badge."
assert 'Text(statusDetail)' in identity and \
       '.fixedSize(horizontal: false, vertical: true)' in identity, \
    "The payout status detail should wrap instead of squeezing the card."
assert '.fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)' in badge and \
       '.frame(' in badge and \
       'maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil' in badge and \
       'alignment: .trailing' in badge, \
    "Long payout status badges should keep the compact standard row and wrap within the card at accessibility sizes."
print("Creator payout header adaptation passed")

assert 'components.scheme == "com.join-cosign.ios"' in return_policy
assert 'components.host == "stripe-payout"' in return_policy
assert 'components.percentEncodedPath == "/setup-return"' in return_policy
assert "components.user == nil, components.password == nil" in return_policy
assert "components.port == nil, components.fragment == nil" in return_policy
assert "query.count == 1" in return_policy and 'query[0].name == "handoff_id"' in return_policy
normalized_policy = " ".join(return_policy.split())
assert "handoffID == activeHandoffID && handoffOwnerID == activeOwnerID" in normalized_policy
assert 'info["COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW"] as? String == "YES"' in build_gate
assert 'info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "staging"' in build_gate
assert 'info["CFBundleIdentifier"] as? String == "com.join-cosign.ios"' in build_gate
assert 'components.scheme == "https"' in build_gate and "SupabaseBackendHostPolicy.isStagingHost(host)" in build_gate
assert "components.user == nil" in build_gate and "components.password == nil" in build_gate
assert "components.port == nil" in build_gate and "components.query == nil" in build_gate
assert "components.fragment == nil" in build_gate
assert 'info["COSIGN_ENABLE_STRIPE_LIVE_CONNECT"] as? String == "YES"' in build_gate
assert "NativeWorkspaceAvailability.productionEnabled" in build_gate
assert "CreatorStripeConnectBuildGate.mode(info: info) == .test" in declaration(
    "enum CreatorWalletWithdrawalBuildGate {", wallet
)

open_url = app.split(".onOpenURL { url in", 1)[1].split(".onChange(of: scenePhase)", 1)[0]
handoff_branch = open_url.split("if let handoffID = CreatorStripeConnectReturn.handoffID(from: url) {", 1)[1].split(
    "} else if let link = NativeWorkspaceLink(url: url)", 1
)[0]
assert "if CreatorStripeConnectBuildGate.isEnabled()" in handoff_branch
assert "name: CreatorStripeConnectReturn.notification, object: handoffID" in handoff_branch
assert "else if let link = NativeWorkspaceLink(url: url)" in open_url, \
    "A non-Stripe URL must continue through existing universal-link routing."

wallet_body = body
hosted_return = declaration("private func handleHostedReturn(_ handoffID: UUID)")
wallet_disappear = source.split(".onDisappear {", 1)[1].split(".onChange(of: scenePhase)", 1)[0]
hosted_dismiss = declaration("private func reloadAfterHostedPage()")
start_flow = declaration("private func startOrRefresh()")
auth_watch = declaration("private func watchAuthChanges() async")
assert '.onReceive(NotificationCenter.default.publisher(for: CreatorStripeConnectReturn.notification))' in wallet_body
assert 'handleHostedReturn(handoffID)' in wallet_body
assert '.sheet(item: $onboardingPage, onDismiss: reloadAfterHostedPage)' in wallet_body
for required in (
    "CreatorStripeConnectBuildGate.isEnabled()",
    "isVisible",
    "let page = onboardingPage",
    "page.ownerID == ownerID",
    "page.link.matchesActiveSession",
    "activeHandoffID: page.link.handoffID",
    "handoffOwnerID: page.ownerID",
    "activeOwnerID: (try? CosignBackend.client.auth.currentSession?.user.id)",
    "onboardingPage = nil",
):
    assert required in hosted_return, f"Hosted return must be exact and current: {required}"
assert "generation += 1" in wallet_disappear and "operationGeneration += 1" in wallet_disappear
assert "onboardingPage = nil" in wallet_disappear
assert "await reload()" in hosted_dismiss and "isVisible" in hosted_dismiss
assert "CreatorStripeConnectService.status(expectedOwnerID: currentOwnerID)" in declaration("private func reload() async")
assert "let request = operationGeneration" in start_flow
assert "operationGeneration == request" in start_flow
assert "self.ownerID == ownerID" in start_flow
assert "scenePhase == .active" in start_flow and "isVisible" in start_flow
assert "currentSession?.user.id) == ownerID" in start_flow
assert "onboardingPage = OnboardingPage(link: link, ownerID: ownerID)" in start_flow, \
    "A valid legacy hosted link without a handoff ID must still present the setup page."
assert "nextOwnerID != ownerID" in auth_watch
assert "operationGeneration += 1" in auth_watch and "onboardingPage = nil" in auth_watch
assert "handoffID: UUID?" in source, "A legacy hosted link without a handoff ID must still be presentable."
assert "return HostedLink(url: url, handoffID: envelope.handoff_id, liveSession: context.liveSession)" in source
assert "mode == .test || envelope.handoff_id != nil" in source
assert "mode.acceptsResponseMode(envelope.mode)" in source
assert "link.matchesActiveSession" in start_flow
assert "EmailAuthService.activeRecoveryIdentity == liveSession" in source
assert "UserDefaults" not in hosted_return and "Keychain" not in hosted_return, \
    "The hosted return should consume only the in-memory page, not persisted handoff state."
assert "CreatorStripeConnectService.start(expectedOwnerID: ownerID)" in start_flow
assert "CreatorStripeConnectService.start" not in hosted_return and "CreatorStripeConnectService.start" not in hosted_dismiss
print("Creator Stripe exact return, owner, visibility, and dismissal checks passed")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CreatorStripeConnectReturn.swift" "$tests" \
    -o "$test_dir/creator-stripe-return-tests"
"$test_dir/creator-stripe-return-tests"
