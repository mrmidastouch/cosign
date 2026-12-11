#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
router="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
board="$repo_root/ios/Cosign/Sources/CreatorBoardView.swift"
onboarding="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"
review="$repo_root/ios/Cosign/Sources/CreatorReviewStepView.swift"

xcrun swiftc -frontend -parse "$router" "$board" "$onboarding" "$review"

python3 - "$router" "$board" "$onboarding" "$review" <<'PY'
from pathlib import Path
import sys

router, board, onboarding, review = [Path(path).read_text() for path in sys.argv[1:]]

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

authenticated_router = router.split("struct AuthenticatedWorkspaceRouterView", 1)[1].split(
    "private enum SelectedDeskEntryRoute", 1
)[0]
selected_entry = router.split("struct SelectedRoleDeskEntryView", 1)[1].split(
    "private struct DeskProfile", 1
)[0]
limited_desk = router.split("struct CreatorSetupDeskView", 1)[1].split(
    "struct CreatorDeskView", 1
)[0]

assert "case .draft(let ownerUserID, let profileID, let displayName, let handle, _, let savedDraft)" in authenticated_router
assert "route = .creatorSetup(displayName: displayName, handle: handle, draft: draft)" in authenticated_router
assert "case .draft(let ownerUserID, let profileID, let displayName, let handle, _, let savedDraft)" in selected_entry
assert 'onResume: { route = .onboarding }' in authenticated_router
assert 'onResume: { route = .onboarding }' in selected_entry

assert 'case creatorSetupDesk(name: String, handle: String, draft: CreatorOnboardingDraft)' in onboarding
assert 'onSaveProgress: { try await saveCreatorProgressAndOpenDesk(name: name, handle: handle, draft: draft) }' in onboarding
assert 'currentScreen: "CON-ONB-005"' in onboarding
assert 'stage = .creatorSetupDesk(name: name, handle: handle, draft: saved)' in onboarding

assert 'let onSaveProgress: () async throws -> Void' in review
assert 'Text(savingProgress ? "Saving setup…" : "Save and open Creator Desk")' in review
assert '.disabled(!hasVerifiedAccount || finishing || savingProgress)' in review, \
    "Publishing must require a verified social account and wait for any pending save."
assert 'private func saveProgress() async' in review

assert 'Text("Your setup is saved")' in limited_desk
assert 'Text("Resume setup")' in limited_desk
assert 'accessibilityIdentifier("creatorSetupDeskResume")' in limited_desk
resume_dock = limited_desk.split('.safeAreaInset(edge: .bottom, spacing: 0)', 1)[1].split(
    '.preferredColorScheme', 1
)[0]
assert 'Button(action: onResume)' in resume_dock and 'creatorSetupDeskResume' in resume_dock, \
    "Resume setup must be reachable before scrolling the incomplete Desk."
assert 'Text("Step \\(currentStep) of \\(steps.count)")' in limited_desk
assert 'Text("Campaign applications and profile publishing are unavailable until setup is complete and a social account is verified.")' in limited_desk
assert 'Text("Contracts become available after you’re selected for a campaign.")' in limited_desk
assert 'Text("Browse campaigns")' in limited_desk
assert 'CreatorBoardView(\n                    readOnly: true,' in limited_desk
assert 'accessibilityIdentifier("creatorSetupDeskBrowseCampaigns")' in limited_desk
assert 'accessibilityIdentifier("creatorSetupDeskAccountData")' in limited_desk
assert 'AccountLifecycleView(' in limited_desk and 'onSignOutRequested: onSignOutRequested' in limited_desk
assert 'creatorSetupDeskAccountDataDismiss' in limited_desk and 'Button("Done") { showingAccountData = false }' in limited_desk
assert 'onSignOutRequested: onSignOutRequested' in onboarding
assert limited_desk.index("profileCard") < limited_desk.index('Text("Browse campaigns")') < limited_desk.index("setupCard"), \
    "Read-only campaign browsing should be reachable before the long setup checklist."
assert 'CreatorDeskView(' not in limited_desk
assert 'PublishedProfileView(' not in limited_desk

read_only_board = board.split('private struct CreatorReadOnlyCampaignBriefView', 1)[1]
assert 'let readOnly: Bool' in board
assert '.navigationDestination(item: $selectedReadOnlyCampaign)' in board
assert 'if readOnly {\n                selectedReadOnlyCampaign = selection' in board
refresh_board = block(board, "@MainActor private func refresh(")
load_more_board = block(board, "@MainActor private func loadMore()")
refresh_statuses = block(board, "@MainActor private func refreshApplicationStatuses()")
refresh_status_realtime = block(board, "@MainActor private func refreshApplicationStatusesWhileActive()")
status_realtime_policy = block(board, "enum CreatorBoardApplicationStatusRealtimePolicy")
for source in (refresh_board, load_more_board):
    assert "if !readOnly {" in source
    assert "await loadApplicationStatuses(" in source, \
        "Application-state reads must remain gated in read-only campaign browsing."
assert "guard !readOnly, !cards.isEmpty else { return }" in refresh_statuses
assert "isReadOnly: readOnly" in refresh_status_realtime
assert "isSceneActive && !isCancelled && !isReadOnly" in status_realtime_policy
assert 'Campaign details unlock after profile setup and account verification.' not in read_only_board
assert 'Campaign actions unlock after profile setup and account verification.' in read_only_board
assert 'PublicCampaignDetailService.load(' in read_only_board
assert 'CampaignApplicationService' not in read_only_board
assert 'PublicCampaignDetailView(' not in read_only_board
assert 'startsWithApplication' not in read_only_board

print("Creator draft read-only campaign browsing and access-gate checks passed.")
PY
