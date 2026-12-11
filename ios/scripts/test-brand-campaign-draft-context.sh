#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-editor-context.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swiftc -frontend -parse "$editor"
{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CampaignEditorAuthContextPolicy {/,/^}/p' "$editor"
} > "$test_dir/CampaignEditorAuthContextPolicy.swift"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignEditorAuthContextPolicy.swift" \
  "$repo_root/ios/Cosign/Tests/BrandCampaignEditorAuthContextTests.swift" \
  -o "$test_dir/brand-editor-auth-context-tests"
"$test_dir/brand-editor-auth-context-tests"
python3 - "$editor" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

def between(start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]

assert ".task(id: CampaignEditorLoadIdentity(campaignID: campaignID, workspaceID: workspaceID))" in source, \
    "Changing campaigns or workspaces must restart the editor load."
assert ".task { await watchAuthChanges() }" in source, \
    "Changing authentication identity must invalidate the open campaign editor."
auth_watcher = between("@MainActor private func watchAuthChanges()", "@MainActor private func resetForAuthChange(")
assert "client.auth.authStateChanges" in auth_watcher and \
       "resetForAuthChange(nextOwnerID: nextOwnerID)" in auth_watcher and \
       "await load()" in auth_watcher, \
    "Account switches must clear private editor state and resolve access for the new owner."
auth_reset = between("@MainActor private func resetForAuthChange(", "@MainActor private func requireCurrentActor(")
assert "activeLoadRequestID = UUID()" in auth_reset and "actorID = nil" in auth_reset and \
       "form = CampaignEditorForm()" in auth_reset and "pending = nil" in auth_reset, \
    "The old owner's private form and late load responses must be invalidated immediately."
assert "Retry records" in auth_reset and "Keychain" in auth_reset, \
    "Clearing in-memory state must preserve owner-scoped retries for later recovery."
assert "activeLoadRequestID = requestID" in source, \
    "Each load must identify itself before awaiting server state."
assert source.count("isCurrentLoad(requestID, campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID)") >= 3, \
    "A stale or cancelled load must not commit snapshot, membership, or error state."
assert "CampaignSnapshotService.loadLatest(\n                campaignID: requestedCampaignID,\n                workspaceID: requestedWorkspaceID,\n                expectedActorID: expectedActorID" in source, \
    "The snapshot request must use the identity captured when the load began."
assert ".task(id: CampaignEditorPhotoPreviewIdentity(" in source and \
       "campaignID: campaignID, paths: form.productImagePaths" in source, \
    "Photo preview refreshes must track both the campaign and the selected paths."
assert "campaignID: requestedCampaignID, storagePath: path" in source, \
    "Photo URLs must be requested for the captured campaign."
assert "campaignID == requestedCampaignID" in source and \
       "actorID == expectedActorID" in source and \
       "form.productImagePaths == paths" in source, \
    "A late preview response must not populate a different campaign or photo set."
photo_selection = between("@MainActor private func selectPhoto(", "@MainActor private func isCurrentPhotoSelection(")
assert "photoPreparationRequestID = selectionID" in photo_selection and \
       "photoPreparationRequestID == selectionID" in photo_selection and \
       photo_selection.count("isCurrentPhotoSelection(") >= 3, \
       "Photo preparation must lock the form and discard stale picker results."
assert "campaignID: requestedCampaignID, contentType: \"image/jpeg\"" in photo_selection and \
       "actorID: expectedActorID" in photo_selection and \
       "workspaceID: requestedWorkspaceID" in photo_selection, \
       "Photo uploads must stay bound to the captured campaign, workspace, and account."
photo_upload = between("@MainActor private func sendPhoto()", "@MainActor private func beginSave()")
assert "activePhotoUploadRequestID = attempt.plan.requestID" in photo_upload and \
       "isCurrentPhotoUpload(attempt)" in photo_upload and \
       "activePhotoUploadRequestID == attempt.plan.requestID" in photo_upload, \
       "A late upload response must not alter another photo selection or editor context."
photo_controls = between("private var shopPhotos: some View", "private var photoSectionTitle")
assert "photoPreparationRequestID != nil" in photo_controls and \
       "activePhotoUploadRequestID != nil" in photo_controls and \
       "Preparing photo…" in photo_controls and \
       "Wait for the selected photo to finish preparing." in source, \
       "Photo preparation must disable editing actions and give the user progress feedback."
assert "AsyncImage(url: url) { phase in" in photo_controls and \
       "phase.error != nil" in photo_controls and \
       "unavailableShopPhotoPreview" in photo_controls, \
       "A failed stored-photo download must leave loading state and show the same unavailable preview used in Review."
pending_photo_recovery = between(
    "if pendingPhoto != nil, !uploadingPhoto, activePhotoUploadRequestID == nil {",
    "if photoRecoveryNeedsDiscard {"
)
assert "if dynamicTypeSize.isAccessibilitySize" in pending_photo_recovery and \
       "VStack(alignment: .leading, spacing: 2)" in pending_photo_recovery and \
       "HStack(spacing: 8)" in pending_photo_recovery, \
       "Interrupted-photo recovery actions must stack only at accessibility sizes."
assert 'Button("Retry same photo") { Task { await sendPhoto() } }' in pending_photo_recovery and \
       'Button("Discard local retry") { discardPendingPhoto() }' in pending_photo_recovery and \
       pending_photo_recovery.count(".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)") == 2 and \
       pending_photo_recovery.count(".frame(minHeight: 44)") == 2, \
       "Both recovery actions must preserve their callbacks and 44pt targets in both layouts."
assert "campaignID: requestedCampaignID,\n                expectedActorID: expectedActorID" in source and \
       "workspaceID == requestedWorkspaceID" in source, \
    "Late intake responses must be discarded when the editor context changes."
assert "activeSectionDescription" not in source, \
    "The section title and visible fields should carry the editor guidance without repeating it."
campaign_overview = between("private var campaignOverview: some View", "private var requirementsFieldLabel")
assert 'field("Campaign name", text: $form.title, required: true,' in campaign_overview and \
       "wrapsAtAccessibilitySize: true" in campaign_overview, \
       "The long campaign name field must opt into accessibility-size wrapping."
campaign_field = between("private func field(\n        _ label: String,", "private func area(")
assert "wrapsAtAccessibilitySize && dynamicTypeSize.isAccessibilitySize" in campaign_field and \
       "TextField(label, text: text, axis: .vertical)" in campaign_field and \
       ".lineLimit(1...4)" in campaign_field and \
       ".fixedSize(horizontal: false, vertical: true)" in campaign_field, \
       "At accessibility sizes, opted-in text fields must reveal long values across up to four lines."
assert "TextField(label, text: text)" in campaign_field and \
       ".frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 58 : 48)" in campaign_field, \
       "The regular single-line field and existing accessible minimum height must remain."
field_label = between("private func fieldLabel(", "private func fieldError(")
assert "if dynamicTypeSize.isAccessibilitySize" in field_label and \
       "VStack(alignment: .leading, spacing: 2)" in field_label and \
       "HStack(spacing: 6)" in field_label and \
       'Text("Required")' in field_label and \
       ".accessibilityElement(children: .combine)" in field_label, \
       "Required-field labels must stack at accessibility sizes and retain the compact combined standard-size label."
assert "private var sectionPicker: some View" in source and \
       'accessibilityIdentifier("brand.campaign-editor.section-picker")' in source, \
       "The section progress header must let the Brand jump directly to any editor section."
assert "Choose any section. Unsaved edits remain in this editor until saved." in source, \
       "Section navigation must explain that unsaved edits remain available while moving around."
assert "private var activeSectionGuidance: String" in source and \
       "Text(activeSectionGuidance)" in source, \
       "Each section must explain its purpose in one concise line."
deliverable_actions = between(
    "@ViewBuilder\n    private func deliverableItemActions(for index: Int)",
    "private func moveDeliverable(_ index: Int, by offset: Int)"
)
assert "if dynamicTypeSize.isAccessibilitySize" in deliverable_actions and \
       "VStack(alignment: .leading, spacing: 2)" in deliverable_actions and \
       "HStack {" in deliverable_actions and \
       'moveDeliverableButton("Move up"' in deliverable_actions and \
       'moveDeliverableButton("Move down"' in deliverable_actions and \
       "removeDeliverableButton(at: index)" in deliverable_actions, \
       "Deliverable actions must stack at accessibility sizes and preserve the compact standard row."
assert ".frame(minHeight: 44)" in deliverable_actions, \
       "Each deliverable action must retain a comfortable tap target."

recovery_panel = between(
    "@ViewBuilder private var localDraftRecoveryPanel",
    "@MainActor private func persistLocalDraftRecovery()"
)
assert "if dynamicTypeSize.isAccessibilitySize" in recovery_panel and \
       "VStack(alignment: .leading, spacing: 8)" in recovery_panel and \
       "HStack(spacing: 10)" in recovery_panel, \
       "Local recovery actions must stack at accessibility text sizes and stay compact otherwise."
restore_button = between(
    "private var restoreLocalDraftRecoveryButton",
    "private var discardLocalDraftRecoveryButton"
)
discard_button = between(
    "private var discardLocalDraftRecoveryButton",
    "@MainActor private func persistLocalDraftRecovery()"
)
for action_name, action in (("Restore local edits", restore_button), ("Discard", discard_button)):
    assert "minHeight: 44" in action and \
           "dynamicTypeSize.isAccessibilitySize ? .infinity : nil" in action, \
           f"{action_name} must expose a 44pt target and fill the stacked accessibility row."

resume_retry_start = source.index('Button("Retry status check")')
resume_retry_end = source.index("} else if needsResumeValidation", resume_retry_start)
resume_retry = source[resume_retry_start:resume_retry_end]
assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in resume_retry and \
       ".contentShape(Rectangle())" in resume_retry, \
       "Resume validation retry must expose a full-width tappable 44pt target."

readiness_start = source.index('if !publishReadinessIssues.isEmpty')
readiness_end = source.index('.frame(maxWidth: .infinity, alignment: .leading)', readiness_start)
readiness = source[readiness_start:readiness_end]
assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in readiness and \
       ".contentShape(Rectangle())" in readiness, \
       "Publish-readiness navigation rows must retain full-width 44pt targets."

assert 'case .review: "Review"' in source, \
       "The final editor section should be a review step before the explicit publish action."
assert "private var reviewBackOnly" in source and \
       "activeSection == .review && form == confirmedForm" in source, \
    "A clean Review step must retain an explicit path back to the campaign sections."
assert "activeSection == .review || nextEditorSection != nil" in source and \
       "if reviewBackOnly {" in source and \
       "editorBackButton\n                            .frame(maxWidth: .infinity, alignment: .leading)" in source, \
    "Every editor section should have navigation; the saved Review step should show Back without a dead Saved action."
assert 'editorSectionHeading("Campaign details")' not in source, \
    "The Details step already labels the campaign name and brief fields."
assert 'editorSectionHeading("Video examples")' not in source, \
    "The References step should not repeat its section title."
assert 'Text("\\(title) campaign")' in source, \
    "Campaign type should read as restrained metadata instead of another capsule badge."
assert "await beginSave()\n                    advanceAfterConfirmedSave()" in source, \
    "Saving edits from a wizard step should continue after the server confirms the save."
assert "await sendPending()\n                    advanceAfterConfirmedSave()" in source, \
    "Retrying an uncertain save should continue only after the original save is confirmed."
assert "guard form == confirmedForm, pending == nil" in source and \
       "activeSection = nextEditorSection" in source, \
    "The editor must stay on the current step when save confirmation is incomplete."

review_start = source.index("private var publicationReviewSummary")
review_end = source.index("private var savedVersionLabel", review_start)
review = source[review_start:review_end]
assert "shopPhotoReview(paths: saved.productImagePaths)" in review, \
    "The publish review must show the exact saved product photo order."
photo_review_start = source.index("@ViewBuilder private func shopPhotoReview")
photo_review = source[photo_review_start:review_end]
assert "ForEach(Array(paths.enumerated()), id: \\.element)" in photo_review, \
    "Review thumbnails must preserve campaign photo order."
assert "if let url = photoPreviews[path]" in photo_review and \
       "unavailableShopPhotoPreview" in photo_review, \
    "Review must use stored photo previews and handle missing preview URLs."
assert 'accessibilityLabel("Product photo \\(index + 1) of \\(count)")' in photo_review, \
    "Each ordered photo needs a VoiceOver label."

for marker in (
    "private struct CampaignEditorSaveAttempt {",
    "private struct CampaignPublicationAttempt {",
    "private struct CampaignIntakeAttempt {",
):
    record = between(marker, "\n}")
    assert "let actorID: UUID" in record and "let campaignID: UUID" in record and \
           "let workspaceID: UUID" in record, \
        "Every save, publish, and intake request must carry its originating owner and route identity."

save_flow = between("@MainActor private func sendPending()", "private func makePayload(")
save_dispatch = between("let returned: Int", "guard returned == attempt.expectedVersion + 1")
assert save_dispatch.count("campaignID: attempt.campaignID") == 3, \
    "Draft retries must always target the campaign captured when the attempt was created."
assert "workspaceID: attempt.workspaceID" in save_flow and \
       "campaignID: attempt.campaignID, operation: .save" in save_flow, \
    "Draft retries must clear only their own saved recovery record."
assert "isCurrentEditorContext(" in save_flow, \
    "Late save responses must not update a different campaign editor."
assert "try await requireCurrentActor(attempt.actorID)" in save_flow and \
       "expectedActorID: attempt.actorID" in source, \
    "A save must verify its original account before sending and after returning."
assert 'let rpcUnavailable = ["PGRST202", "42883"].contains(error.code)' in save_flow
assert 'rpcUnavailable || ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]' in save_flow
assert '"Draft saving isn’t available yet. Your edits remain open here; try again after the server update."' in save_flow, \
    "A missing draft-save RPC did not save the attempt; retain the user's edits and explain the server blocker."
assert save_flow.index('confirmedSave: (returned, attempt.form)') < save_flow.index('CampaignEditorAttemptStore.clear(')
assert save_flow.index('guard refreshed else') < save_flow.index('CampaignEditorAttemptStore.clear('), \
    "Keep the original request on device until the readback confirms a current saved draft."
assert 'version = returned' not in save_flow and 'confirmedForm = attempt.form' not in save_flow
assert 'loadID == activeLoadRequestID' in save_flow
assert 'Showing the latest draft, version' in save_flow
conflict_readback = save_flow[save_flow.index('if error.code == "P0001"'):]
assert 'needsResumeValidation = true' in conflict_readback and 'resumeValidationError = saveError ??' in conflict_readback, \
    "A failed readback after a rejected save must offer a status retry and prevent a stale resubmission."

publication_flow = between("@MainActor private func sendPublication(", "@MainActor private func refreshIntake(")
assert "expectedActorID: attempt.actorID, confirmedListing: .publication(result)" in publication_flow
assert "campaignID: attempt.campaignID, expectedActorID: attempt.actorID" in publication_flow and \
       "expectedVersion: attempt.expectedVersion" in publication_flow
assert "workspaceID: attempt.workspaceID" in publication_flow and \
       "campaignID: attempt.campaignID, operation: .publication" in publication_flow
assert publication_flow.count("isCurrentEditorContext(") >= 5, \
    "Late publication responses and errors must stay within the originating editor."
assert "try await requireCurrentActor(attempt.actorID)" in publication_flow, \
    "A publication retry must verify its original account before mutating server state."
assert 'let rpcUnavailable = ["PGRST202", "42883"].contains(error.code)' in publication_flow
assert 'rpcUnavailable || ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]' in publication_flow
assert '"Publishing isn’t available yet. This saved draft remains unpublished."' in publication_flow, \
    "A missing publication RPC did not publish the campaign; clear that exact attempt and report the true state."

intake_flow = between("@MainActor private func changeIntake(", "@MainActor private func sendPending()")
assert "expectedActorID: attempt.actorID, confirmedListing: receipt" in intake_flow
assert "CampaignIntakeService.pause(\n                    campaignID: attempt.campaignID" in intake_flow
assert "CampaignIntakeService.resume(\n                    campaignID: attempt.campaignID" in intake_flow
assert "workspaceID: attempt.workspaceID" in intake_flow and \
       "campaignID: attempt.campaignID, operation: .intake" in intake_flow
assert intake_flow.count("isCurrentEditorContext(") >= 6, \
    "Late pause/resume responses and status reads must stay within the originating editor."
assert "try await requireCurrentActor(attempt.actorID)" in intake_flow, \
    "An intake retry must verify its original account before mutating server state."

assert "reconcileDraftConflict(\n        campaignID requestedCampaignID: UUID,\n        workspaceID requestedWorkspaceID: UUID" in source
assert "CampaignSnapshotService.loadLatest(\n                campaignID: requestedCampaignID" in source, \
    "A conflict reload must read the campaign captured by the save attempt."
assert "@Environment(\\.scenePhase) private var scenePhase" in source and \
       ".onChange(of: scenePhase) { _, phase in" in source and \
       "needsResumeValidation = true" in source and \
       "requestResumeValidationIfNeeded()" in source, \
       "Returning from the background must mark the editor stale and schedule a server check."
resume_check = between("@MainActor private func validateAfterResume()", "@MainActor private func reconcileDraftConflict(")
assert "reconcileDraftConflict(" in resume_check and \
       "if published {" in resume_check and "await refreshIntake()" in resume_check and \
       "needsResumeValidation = false" in resume_check, \
       "Resume must refresh the exact campaign and published intake before unblocking actions."
publish_start = source.index("private var canPublish")
publish_end = source.index("var body: some View", publish_start)
assert "!needsResumeValidation && !validatingResume" in source[publish_start:publish_end], \
       "Publishing must remain disabled until the current campaign snapshot is confirmed."
assert "!needsResumeValidation, !validatingResume," in source[source.index("@MainActor private func beginSave()"):], \
       "Draft saves and original-request retries must stay blocked while campaign state is stale."
assert "!needsResumeValidation, !validatingResume else { return }" in source[source.index("@MainActor private func sendPublication("):], \
       "Publication retries must stay blocked while campaign state is stale."
assert "!needsResumeValidation, !validatingResume else { return }" in source[source.index("@MainActor private func changeIntake("):], \
       "Intake transitions must stay blocked while campaign state is stale."
reconcile = between("@MainActor private func reconcileDraftConflict(", "@MainActor private func loadPhotoPreviews()")
assert "let latestLocalForm = form" in reconcile and \
       "differsFromConfirmed: latestLocalForm != confirmedForm" in reconcile and \
       "matchesSavedAttempt: confirmedSave?.form == latestLocalForm" in reconcile and \
       "form = preserveLocalEdits ? latestLocalForm : confirmedForm" in reconcile, \
       "A foreground refresh must retain dirty edits but adopt a newer server form when local fields were clean."
assert 'snapshot.version.version, displayed: version, saved: confirmedSave?.version' in reconcile
assert reconcile.index('authClient.auth.currentSession?.user.id == expectedActorID else') < reconcile.index('version = snapshot.version.version')

print("Brand campaign draft stale-context and saved-photo review checks passed.")
PY
