#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-accounts-step.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/CreatorAccountsStepView.swift"
review_source="$repo_root/ios/Cosign/Sources/CreatorReviewStepView.swift"
service_source="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
onboarding_source="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"
native_tiktok_policy_source="$repo_root/ios/Cosign/Sources/NativeTikTokConnectionPolicy.swift"
model_source="$test_dir/CreatorAccountsStepPresentation.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$review_source" "$service_source" "$native_tiktok_policy_source"

python3 - "$view_source" "$review_source" "$service_source" "$onboarding_source" "$native_tiktok_policy_source" "$model_source" <<'PY'
from pathlib import Path
import sys

view_path, review_path, service_path, onboarding_path, policy_path, output_path = map(Path, sys.argv[1:])
view = view_path.read_text()
review = review_path.read_text()
service = service_path.read_text()
onboarding = onboarding_path.read_text()
policy = policy_path.read_text().removeprefix("import Foundation\n")

def block(source: str, marker: str) -> str:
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

model = "import Foundation\n\n" + policy + "\n\n"
for marker in (
    "enum CosignSocialPlatform:",
    "enum CosignSocialConnectionState:",
    "struct CreatorSocialConnection:",
):
    model += block(service, marker) + "\n\n"
model += block(view, "enum CreatorAccountsStepPresentation {") + "\n"
Path(output_path).write_text(model)

for text in (
    'Text("Connection: \\(CreatorAccountsStepPresentation.connectionStatus(account.state))")',
    'Text("Ownership: \\(CreatorAccountsStepPresentation.ownershipStatus(account))")',
    'accessibilityLabel(CreatorAccountsStepPresentation.accountAccessibilityLabel(',
    'Text("No social accounts connected.")',
    'if let setupGuidance = CreatorAccountsStepPresentation.setupGuidance(displayedConnections)',
    'Button {\n                            Task { await refreshConnections() }',
    '.refreshable { await refreshConnections() }',
    'CampaignApplicationService.listCreatorConnections(\n                creatorUserID: draft.owner_user_id\n            )',
    'guard request == connectionRefreshGeneration,\n                  currentOwnerID == draft.owner_user_id else',
    'CreatorAccountsStepPresentation.isOwnershipVerified(account)',
    'static func eligibleConnectionCount(_ connections: [CreatorSocialConnection]) -> Int',
    'static func connectionsOwnedBy(',
    'ownerID == draft.owner_user_id',
    'currentOwnerID == draft.owner_user_id',
    'static let onboardingAccountLimitPerPlatform = 2',
    'static func onboardingAccountCount(',
    'static func canAddOnboardingAccount(',
    'onboardingAccountLimitMessage("TikTok")',
    'onboardingAccountLimitMessage("Instagram")',
    'onboardingAccountLimitMessage("YouTube")',
    'await refreshConnections(afterSuccessfulConnection: result.confirmedConnectionID != nil)',
    'static func shouldStartConnectionRefresh(',
    'afterSuccessfulConnection || (!isRefreshing && !isBusy)',
    'CreatorAccountsStepPresentation.shouldStartConnectionRefresh(',
    'afterSuccessfulConnection: afterSuccessfulConnection',
    '("TikTok Shop", [.tiktokShop])',
    'autosave.update(currentFields(screen: "CON-ONB-002"), delay: .zero)',
    'guard saved.current_screen == "CON-ONB-002"',
    'onSaved(saved, displayedConnections)',
):
    assert text in view, f"Missing Creator account onboarding behavior: {text}"

assert 'let onSaved: (CreatorOnboardingDraft, [CreatorSocialConnection]) -> Void' in view
assert 'CreatorAccountsStepPresentation.eligibleConnectionCount(connections)' in review, \
    "Profile review must use the same strict verified-and-active connection rule as Creator setup."

# A successful OAuth callback must supersede any earlier in-flight list read.
assert view.count("await refreshConnections(afterSuccessfulConnection: true)") == 2, \
    "TikTok and Instagram OAuth success must force a fresh provider account read."
assert "await refreshConnections(afterSuccessfulConnection: result.confirmedConnectionID != nil)" in view, \
    "YouTube account selection must force a fresh read only when a connection was confirmed."
accounts_refresh = block(view, "@MainActor private func refreshConnections(")
assert accounts_refresh.index("shouldStartConnectionRefresh(") < \
       accounts_refresh.index("connectionRefreshGeneration += 1") < \
       accounts_refresh.index("let request = connectionRefreshGeneration")
assert "afterSuccessfulConnection: afterSuccessfulConnection" in accounts_refresh
assert "try await client.auth.session" in accounts_refresh
assert "ownerID == draft.owner_user_id" in accounts_refresh
assert "CampaignApplicationService.listCreatorConnections(" in accounts_refresh
assert "guard request == connectionRefreshGeneration, !Task.isCancelled else { return }" in accounts_refresh
assert "currentOwnerID == draft.owner_user_id" in accounts_refresh
assert "connectionRefreshGeneration += 1" in view.split(".onDisappear {", 1)[1].split("@ViewBuilder", 1)[0], \
    "Leaving account setup must fence late account-list results."
assert "afterSuccessfulConnection || (!isRefreshing && !isBusy)" in view, \
    "A confirmed provider callback must override stale reads and operation busy state."

# Review must refresh on entry/foreground/manual retry, but keep every read
# scoped to the same saved owner/profile/revision and discard cancellation.
assert ".task(id: connectionRefreshID)" in review and "await refreshConnections()" in review
assert "if phase == .active && !finishing && !savingProgress" in review
review_control = block(review, "private var connectionRefreshControl")
assert "connectionRefreshID += 1" in review_control
assert '.accessibilityIdentifier("creator-review-refresh-accounts")' in review_control
assert ".disabled(checkingConnections || finishing || savingProgress)" in review_control
review_refresh = block(review, "private func refreshConnections() async")
assert "let request = connectionRefreshID" in review_refresh
assert "guard !Task.isCancelled, request == connectionRefreshID else { return }" in review_refresh
assert "connectionRefreshFailed = true" in review_refresh
review_route = onboarding.split("case .creatorReview(let name, let handle, let connections, let draft):", 1)[1].split(
    "case .creatorSetupDesk", 1
)[0]
assert "onRefreshConnections: { try await refreshCreatorReviewConnections(draft) }" in review_route
review_loader = block(onboarding, "private func refreshCreatorReviewConnections(_ draft: CreatorOnboardingDraft)")
assert "let generation = checkGeneration" in review_loader
assert "actions.loadCreatorConnections(draft.owner_user_id)" in review_loader
assert "guard !Task.isCancelled, generation == checkGeneration" in review_loader
assert "activeDraft.profile_id == draft.profile_id" in review_loader
assert "activeDraft.owner_user_id == draft.owner_user_id" in review_loader
assert "activeDraft.revision == draft.revision" in review_loader
assert "stage = .creatorReview(name: name, handle: handle, connections: latest, draft: activeDraft)" in review_loader

finish_dock = block(review, "private func finishDock(contentWidth: CGFloat)")
account_gate = block(finish_dock, "if !hasVerifiedAccount {")
assert 'Text("Use Edit in Profile & accounts to connect and verify a social account.")' in account_gate and \
       '.fixedSize(horizontal: false, vertical: true)' in account_gate and \
       'accessibilityIdentifier("creator-onboarding-review-account-gate")' in account_gate, \
    "The disabled setup gate must tell users where to connect and verify an account, with copy that grows at accessibility sizes."
finish_button = block(finish_dock, "} label: {")
assert '.foregroundStyle(hasVerifiedAccount ? .white : muted)' in finish_button and \
       'hasVerifiedAccount\n                        ? CosignTheme.purple' in finish_button and \
       'if !hasVerifiedAccount {\n                        Capsule().strokeBorder(' in finish_button and \
       '.disabled(!hasVerifiedAccount || finishing || savingProgress)' in finish_dock, \
    "Finish setup must use a neutral outlined disabled state and retain its purple primary style after ownership verification."
creator_accounts_route = onboarding.split('case .creatorAccounts(let name, let handle, let connections, let draft):', 1)[1].split(
    'case .creatorExperience(', 1
)[0]
assert 'onSaved: { saved, refreshedConnections in' in creator_accounts_route and \
       'connections: refreshedConnections, draft: saved' in creator_accounts_route, \
    "A successful account refresh must carry its current provider state into review instead of the stale route snapshot."

for misleading_copy in ('Verified · syncing', 'Verified · limited access', 'Provider verified'):
    assert misleading_copy not in view, f"Provider state must not imply ownership verification: {misleading_copy}"

assert "TextField(\"Social account handle\"" not in view
print("Creator account onboarding presentation contracts passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$model_source" \
    "$repo_root/ios/tests/creator-accounts-step/CreatorAccountsStepPresentationTests.swift" \
    -o "$test_dir/creator-accounts-step-tests"
"$test_dir/creator-accounts-step-tests"
