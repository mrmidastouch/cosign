import Foundation

@main
struct CampaignEditorDraftRecoveryPolicyTests {
    static func main() {
        let actorID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let otherActorID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let workspaceID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let otherWorkspaceID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        let campaignID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
        let otherCampaignID = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!

        assert(CampaignEditorDraftRecoveryPolicy.acceptsLatestVersion(2, displayed: 1, saved: 2))
        assert(CampaignEditorDraftRecoveryPolicy.acceptsLatestVersion(3, displayed: 3, saved: 2),
               "An older save receipt can be confirmed while the editor keeps the newer version.")
        assert(!CampaignEditorDraftRecoveryPolicy.acceptsLatestVersion(2, displayed: 3, saved: 2),
               "Readback must not roll an open editor back behind its loaded version.")
        assert(!CampaignEditorDraftRecoveryPolicy.acceptsLatestVersion(1, displayed: 1, saved: 2),
               "Keep the exact retry until the saved version is visible in readback.")
        assert(!CampaignEditorDraftRecoveryPolicy.acceptsLatestVersion(0, displayed: 0, saved: nil))
        assert(CampaignEditorDraftRecoveryPolicy.shouldKeepLocalForm(
            differsFromConfirmed: true, matchesSavedAttempt: false
        ), "Later unsaved input must survive confirmation of an earlier attempt.")
        assert(!CampaignEditorDraftRecoveryPolicy.shouldKeepLocalForm(
            differsFromConfirmed: true, matchesSavedAttempt: true
        ), "The confirmed attempt must not turn into new pending edits against a newer draft.")

        assert(CampaignEditorDraftRecoveryPolicy.shouldDeferLocalDraftDuringSaveRetry(
            hasPendingSave: true,
            localFormMatchesPendingSave: false,
            localFormDiffersFromConfirmedForm: true
        ), "Later local edits must not replace the exact form bound to an uncertain save retry.")
        assert(!CampaignEditorDraftRecoveryPolicy.shouldDeferLocalDraftDuringSaveRetry(
            hasPendingSave: true,
            localFormMatchesPendingSave: true,
            localFormDiffersFromConfirmedForm: true
        ), "A local copy matching the exact pending save needs no separate recovery prompt.")
        assert(!CampaignEditorDraftRecoveryPolicy.shouldDeferLocalDraftDuringSaveRetry(
            hasPendingSave: false,
            localFormMatchesPendingSave: false,
            localFormDiffersFromConfirmedForm: true
        ), "Without a pending save, current-version local edits should restore automatically.")
        assert(!CampaignEditorDraftRecoveryPolicy.shouldDeferLocalDraftDuringSaveRetry(
            hasPendingSave: true,
            localFormMatchesPendingSave: false,
            localFormDiffersFromConfirmedForm: false
        ), "A local copy equal to the confirmed form does not contain later edits to recover.")

        assert(CampaignEditorDraftRecoveryPolicy.shouldOfferOlderVersionRecovery(
            localFormMatchesConfirmedForm: false,
            localFormMatchesPendingSave: false
        ), "Older local content that differs from both the confirmed and pending save stays recoverable.")
        assert(!CampaignEditorDraftRecoveryPolicy.shouldOfferOlderVersionRecovery(
            localFormMatchesConfirmedForm: true,
            localFormMatchesPendingSave: false
        ), "A stale local file identical to the current server form is not offered as unsaved work.")
        assert(!CampaignEditorDraftRecoveryPolicy.shouldOfferOlderVersionRecovery(
            localFormMatchesConfirmedForm: false,
            localFormMatchesPendingSave: true
        ), "The exact pending-save form must not appear as a second older-draft recovery choice.")

        assert(CampaignEditorDraftRecoveryPolicy.matchesCurrentVersion(
            savedActorID: actorID, savedWorkspaceID: workspaceID,
            savedCampaignID: campaignID, savedKind: .tiktokShop, savedVersion: 4,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop, currentVersion: 4
        ), "An unsaved form based on the current campaign version should auto-restore.")

        assert(!CampaignEditorDraftRecoveryPolicy.matchesCurrentVersion(
            savedActorID: actorID, savedWorkspaceID: workspaceID,
            savedCampaignID: campaignID, savedKind: .tiktokShop, savedVersion: 3,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop, currentVersion: 4
        ), "A form based on an older version must not auto-restore over newer server edits.")

        assert(CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
            savedActorID: actorID, savedWorkspaceID: workspaceID,
            savedCampaignID: campaignID, savedKind: .tiktokShop, savedVersion: 3,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop
        ), "Older local edits for this exact campaign remain available for explicit recovery.")

        assert(!CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
            savedActorID: otherActorID, savedWorkspaceID: workspaceID,
            savedCampaignID: campaignID, savedKind: .tiktokShop, savedVersion: 4,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop
        ), "Local edits must not cross account boundaries.")
        assert(!CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
            savedActorID: actorID, savedWorkspaceID: otherWorkspaceID,
            savedCampaignID: campaignID, savedKind: .tiktokShop, savedVersion: 4,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop
        ), "Local edits must not cross workspace boundaries.")
        assert(!CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
            savedActorID: actorID, savedWorkspaceID: workspaceID,
            savedCampaignID: otherCampaignID, savedKind: .tiktokShop, savedVersion: 4,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop
        ), "Local edits must not cross campaign boundaries.")
        assert(!CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
            savedActorID: actorID, savedWorkspaceID: workspaceID,
            savedCampaignID: campaignID, savedKind: .ugc, savedVersion: 4,
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            kind: .tiktokShop
        ), "Local edits must not cross campaign format changes.")

        print("Campaign editor draft recovery policy tests passed.")
    }
}
