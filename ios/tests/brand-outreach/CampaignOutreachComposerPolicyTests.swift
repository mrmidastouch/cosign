import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
private struct CampaignOutreachComposerPolicyTests {
    static func main() {
        let workspaceID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherWorkspaceID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let creatorID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherCreatorID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let actorID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let otherActorID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let operationID = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!

        expect(!CampaignOutreachComposerPolicy.shouldResetForActorChange(
            previousActorID: actorID, nextActorID: actorID
        ), "A token refresh for the same Brand must preserve the current draft")
        expect(CampaignOutreachComposerPolicy.shouldResetForActorChange(
            previousActorID: actorID, nextActorID: otherActorID
        ), "Switching Brand accounts must reset the private composer")
        expect(CampaignOutreachComposerPolicy.shouldResetForActorChange(
            previousActorID: actorID, nextActorID: nil
        ), "Signing out must reset the private composer")
        expect(CampaignOutreachComposerPolicy.shouldResetForActorChange(
            previousActorID: nil, nextActorID: actorID
        ), "A newly signed-in Brand must load its own composer state")

        expect(CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: actorID, activeActorID: actorID
        ), "An invitation may dispatch while its initiating Brand is active")
        expect(!CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: actorID, activeActorID: otherActorID
        ), "An invitation must not dispatch after switching Brand accounts")
        expect(!CampaignOutreachComposerPolicy.mayDispatch(
            expectedActorID: actorID, activeActorID: nil
        ), "An invitation must not dispatch after sign-out")

        expect(CampaignOutreachComposerPolicy.canSubmit(
            isSending: false,
            recoveryIsBlocked: false,
            actorIsCurrent: true,
            hasSavedAttempt: true,
            hasPublishedCampaign: false,
            message: ""
        ), "A saved retry/check remains available if its campaign is no longer listed.")
        expect(!CampaignOutreachComposerPolicy.canSubmit(
            isSending: false,
            recoveryIsBlocked: false,
            actorIsCurrent: false,
            hasSavedAttempt: true,
            hasPublishedCampaign: true,
            message: "Saved draft"
        ), "A saved attempt must not be visible as actionable for a stale actor.")
        expect(!CampaignOutreachComposerPolicy.canSubmit(
            isSending: true,
            recoveryIsBlocked: false,
            actorIsCurrent: true,
            hasSavedAttempt: true,
            hasPublishedCampaign: true,
            message: "Saved draft"
        ), "The check and retry actions must be disabled during an active operation.")
        expect(!CampaignOutreachComposerPolicy.canSubmit(
            isSending: false,
            recoveryIsBlocked: true,
            actorIsCurrent: true,
            hasSavedAttempt: true,
            hasPublishedCampaign: true,
            message: "Saved draft"
        ), "An invalid or unreadable legacy attempt must stay blocked until reload.")

        expect(CampaignOutreachComposerPolicy.messageIssue(" \n ") != nil,
               "Whitespace-only messages must be rejected")
        expect(CampaignOutreachComposerPolicy.messageIssue(String(repeating: "x", count: 4_000)) == nil,
               "A message at the server limit must be accepted")
        expect(CampaignOutreachComposerPolicy.messageIssue(String(repeating: "🙂", count: 4_001)) != nil,
               "Unicode scalar length must enforce the server limit")

        expect(CampaignOutreachComposerPolicy.acceptsLoad(
            requestGeneration: 5, currentGeneration: 5,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCreatorID: creatorID, currentCreatorID: creatorID
        ), "The current workspace and Creator load should apply")
        expect(!CampaignOutreachComposerPolicy.acceptsLoad(
            requestGeneration: 4, currentGeneration: 5,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCreatorID: creatorID, currentCreatorID: creatorID
        ), "An older campaign-load response must be ignored")
        expect(!CampaignOutreachComposerPolicy.acceptsLoad(
            requestGeneration: 5, currentGeneration: 5,
            requestWorkspaceID: workspaceID, currentWorkspaceID: otherWorkspaceID,
            requestCreatorID: creatorID, currentCreatorID: creatorID
        ), "A response for another workspace must be ignored")
        expect(!CampaignOutreachComposerPolicy.acceptsLoad(
            requestGeneration: 5, currentGeneration: 5,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCreatorID: creatorID, currentCreatorID: otherCreatorID
        ), "A response for another Creator must be ignored")

        let cursorID = UUID(uuidString: "10000000-0000-4000-8000-000000000000")!
        let fractionalRowID = UUID(uuidString: "f0000000-0000-4000-8000-000000000000")!
        let fractionalCursor = BrandCampaignCursor(
            updatedAt: "2026-11-27T12:00:00.123456Z", campaignID: cursorID
        )
        let earlierFractionalRow = outreachCampaign(
            id: fractionalRowID, updatedAt: "2026-11-27T12:00:00.123455Z"
        )
        var seenCampaignIDs = Set<UUID>()
        do {
            try CampaignOutreachPageRules.validate(
                [earlierFractionalRow], after: fractionalCursor,
                seenCampaignIDs: &seenCampaignIDs
            )
            expect(seenCampaignIDs == [fractionalRowID],
                   "A valid page should record the exact returned campaign ID.")
        } catch {
            expect(false,
                   "A row earlier by fractional seconds is inside the cursor window even when its UUID is higher.")
        }

        let laterFractionalRow = outreachCampaign(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            updatedAt: "2026-11-27T12:00:00.123457Z"
        )
        var rejectedIDs = Set<UUID>()
        do {
            try CampaignOutreachPageRules.validate(
                [laterFractionalRow], after: fractionalCursor,
                seenCampaignIDs: &rejectedIDs
            )
            expect(false, "A row later by fractional seconds must be rejected after the cursor.")
        } catch {
            expect(true, "A row later by fractional seconds is outside the page window.")
        }

        let equalTimestampHigherID = outreachCampaign(
            id: fractionalRowID, updatedAt: fractionalCursor.updatedAt
        )
        var equalTimestampIDs = Set<UUID>()
        do {
            try CampaignOutreachPageRules.validate(
                [equalTimestampHigherID], after: fractionalCursor,
                seenCampaignIDs: &equalTimestampIDs
            )
            expect(false, "An equal-time row must obey the UUID tie-break order.")
        } catch {
            expect(true, "An equal-time row with a higher UUID is outside the page window.")
        }

        let duplicatePageRows = [
            outreachCampaign(id: fractionalRowID, updatedAt: "2026-11-27T12:00:00.200000Z"),
            outreachCampaign(id: fractionalRowID, updatedAt: "2026-11-27T12:00:00.100000Z"),
        ]
        var duplicatePageIDs = Set<UUID>()
        do {
            try CampaignOutreachPageRules.validate(
                duplicatePageRows, after: nil, seenCampaignIDs: &duplicatePageIDs
            )
            expect(false, "A duplicate campaign ID across a page must be rejected.")
        } catch {
            expect(true, "A duplicate campaign ID is rejected before applying the page.")
        }

        expect(CampaignOutreachComposerPolicy.acceptsSend(
            operationID: operationID, activeOperationID: operationID,
            attemptWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            attemptCreatorID: creatorID, currentCreatorID: creatorID,
            attemptActorID: actorID, currentActorID: actorID
        ), "The current operation for the same actor, workspace, and Creator should apply")
        expect(!CampaignOutreachComposerPolicy.acceptsSend(
            operationID: operationID, activeOperationID: UUID(),
            attemptWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            attemptCreatorID: creatorID, currentCreatorID: creatorID,
            attemptActorID: actorID, currentActorID: actorID
        ), "A replaced send operation must not update the composer")
        expect(!CampaignOutreachComposerPolicy.acceptsSend(
            operationID: operationID, activeOperationID: operationID,
            attemptWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            attemptCreatorID: creatorID, currentCreatorID: otherCreatorID,
            attemptActorID: actorID, currentActorID: actorID
        ), "A send result must not update another Creator's composer")
        expect(!CampaignOutreachComposerPolicy.acceptsSend(
            operationID: operationID, activeOperationID: operationID,
            attemptWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            attemptCreatorID: creatorID, currentCreatorID: creatorID,
            attemptActorID: actorID, currentActorID: UUID()
        ), "A send result must not update another signed-in Brand account")

        print("Campaign outreach composer policy passed")
    }

    private static func outreachCampaign(id: UUID, updatedAt: String) -> CampaignOutreachCampaign {
        CampaignOutreachCampaign(
            campaign_id: id,
            visibility: .public,
            published_version: 1,
            title: "Campaign",
            updated_at: updatedAt
        )
    }
}
