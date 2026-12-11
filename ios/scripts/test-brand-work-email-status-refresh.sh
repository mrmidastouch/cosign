#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
review="$repo_root/ios/Cosign/Sources/BrandReviewStepView.swift"
service="$repo_root/ios/Cosign/Sources/OnboardingDraftService.swift"
onboarding="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"
app="$repo_root/ios/Cosign/Sources/CosignApp.swift"

python3 - "$review" "$service" "$onboarding" "$app" <<'PY'
from pathlib import Path
import sys

review = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
onboarding = Path(sys.argv[3]).read_text()
app = Path(sys.argv[4]).read_text()

dock_start = review.index("private var actionDock: some View {")
dock_end = review.index("private var verificationLinkButton: some View {", dock_start)
dock = review[dock_start:dock_end]
unavailable_copy = 'Text("Sending verification links isn’t available in this build.")'
copy_start = dock.index(unavailable_copy)
finish_action = dock.index('Task { await finishSetup() }', copy_start)
assert "if verificationActionsEnabled" in dock
assert "verificationLinkButton" in dock
assert "refreshVerificationButton" in dock[copy_start:finish_action], (
    "When sending is disabled, the review screen must still let the owner refresh "
    "the read-only verification status."
)

send_start = review.index("private func requestVerificationLink() async {")
send_end = review.index("private func refreshVerificationStatus() async {", send_start)
assert "guard verificationActionsEnabled" in review[send_start:send_end], (
    "Status refresh must not enable a gated verification email send."
)
refresh_end = review.index("private func reviewRow(", send_end)
assert "onRefreshWorkEmailVerification()" in review[send_end:refresh_end]

read_start = service.index("static func isBrandWorkEmailVerified(")
read_end = service.index("static func requestBrandWorkEmailVerification(", read_start)
status_read = service[read_start:read_end]
assert '.rpc("brand_work_email_is_verified"' in status_read
assert "brandWorkEmailVerificationEnabled" not in status_read, (
    "The owner-authorized status read is independent from the send/consume feature gate."
)
assert "requestContext(expectedOwnerID: expectedOwnerID)" in status_read
assert status_read.index('.rpc("brand_work_email_is_verified"') < status_read.index("verifyActiveOwner(context)"), (
    "The read-only status request must revalidate the same signed-in owner after the RPC."
)

send_start = service.index("static func requestBrandWorkEmailVerification(")
send_end = service.index("static func consumeBrandWorkEmailVerification(", send_start)
send = service[send_start:send_end]
assert send.index("guard brandWorkEmailVerificationEnabled") < send.index("functions.invoke(")

refresh = onboarding[onboarding.index("private func refreshWorkEmailVerification("):]
refresh_end = refresh.index("private func refreshBrandReview(")
refresh = refresh[:refresh_end]
assert "let generation = checkGeneration" in refresh
assert "generation == checkGeneration" in refresh
assert "activeWorkspaceID == workspaceID" in refresh
assert "activeDraft.profile_id == draft.profile_id" in refresh
assert "activeDraft.owner_user_id == draft.owner_user_id" in refresh
assert "activeDraft.revision == draft.revision" in refresh
assert 'actions.isBrandWorkEmailVerified(draft.profile_id, draft.owner_user_id)' in refresh
assert "guard !Task.isCancelled" in refresh
assert "return verified || alreadyVerified" in refresh

assert "onRefreshWorkEmailVerification: {\n                        try await refreshWorkEmailVerification" in onboarding
assert ".task(id: brandWorkEmailStatusRefresh)" in onboarding
assert "brandWorkEmailStatusRefresh?.ownerID == draft.owner_user_id" in onboarding
assert ".environment(\\.brandWorkEmailStatusRefresh, brandWorkEmailStatusRefresh)" in app
handler = app[app.index("private func handleBrandWorkEmailVerification(token:"):]
handler = handler[:handler.index("\n    }\n}")]
assert handler.index("guard OnboardingDraftService.brandWorkEmailVerificationEnabled") < handler.index(
    "consumeBrandWorkEmailVerification(token: token)"
)
assert "let callbackEpoch = authCallbackEpoch.value" in handler
assert "let ownerAtOpen = try? CosignBackend.client.auth.currentSession?.user.id" in handler
assert "authCallbackEpoch.isCurrent(callbackEpoch)" in handler
assert "currentSession?.user.id) == ownerAtOpen" in handler
assert "feedback.refreshStatus, let ownerAtOpen" in handler
assert "BrandWorkEmailStatusRefresh(ownerID: ownerAtOpen)" in handler
assert "if verified && ownerAtOpen == nil { introCompleted = true }" in handler
assert "Tap Refresh status if needed." in handler
assert "requestBrandWorkEmailVerification" not in handler

edit_handlers = onboarding[onboarding.index("onEditBusiness:"):onboarding.index("onComplete: { try await finishBrandSetup")]
assert edit_handlers.count("checkGeneration += 1") == 3, (
    "Leaving Brand review for editing or saving progress must invalidate an in-flight status read."
)

print("Brand work-email status refresh stays gated, read-only, and bound to the active review route.")
PY
