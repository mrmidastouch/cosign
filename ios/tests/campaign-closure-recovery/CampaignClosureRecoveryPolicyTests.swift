import Foundation

@main
enum CampaignClosureRecoveryPolicyTests {
    static func main() throws {
        expect(
            CampaignClosureRecoveryPolicy.isDefinitiveStateConflict(
                code: "P0001", message: "campaign_close_state_conflict"
            ),
            "the exact campaign state conflict is definitive"
        )
        expect(
            !CampaignClosureRecoveryPolicy.isDefinitiveStateConflict(
                code: "P0001", message: "campaign_pending_applications"
            ),
            "pending applications remain retryable"
        )
        expect(
            !CampaignClosureRecoveryPolicy.isDefinitiveStateConflict(
                code: "23505", message: "campaign_close_state_conflict"
            ),
            "a different SQL error code cannot clear a saved attempt"
        )
        expect(
            !CampaignClosureRecoveryPolicy.isDefinitiveStateConflict(
                code: "P0001", message: "campaign_close_state_conflict "
            ),
            "an unknown state error cannot clear a saved attempt"
        )

        let operation = UUID()
        let owner = UUID()
        let workspace = UUID()
        let campaign = UUID()
        expect(
            CampaignClosureRecoveryPolicy.mayApplyCompletion(
                requestOperationID: operation,
                currentOperationID: operation,
                requestActorID: owner,
                currentActorID: owner,
                requestWorkspaceID: workspace,
                currentWorkspaceID: workspace,
                requestCampaignID: campaign,
                currentCampaignID: campaign
            ),
            "the matching close operation may update its route"
        )
        expect(
            !CampaignClosureRecoveryPolicy.mayApplyCompletion(
                requestOperationID: operation,
                currentOperationID: UUID(),
                requestActorID: owner,
                currentActorID: owner,
                requestWorkspaceID: workspace,
                currentWorkspaceID: workspace,
                requestCampaignID: campaign,
                currentCampaignID: campaign
            ),
            "a superseded response cannot update a newer close operation"
        )
        expect(
            !CampaignClosureRecoveryPolicy.mayApplyCompletion(
                requestOperationID: operation,
                currentOperationID: operation,
                requestActorID: owner,
                currentActorID: UUID(),
                requestWorkspaceID: workspace,
                currentWorkspaceID: workspace,
                requestCampaignID: campaign,
                currentCampaignID: campaign
            ),
            "a response cannot update another signed-in owner"
        )
        expect(
            !CampaignClosureRecoveryPolicy.mayApplyCompletion(
                requestOperationID: operation,
                currentOperationID: operation,
                requestActorID: owner,
                currentActorID: owner,
                requestWorkspaceID: workspace,
                currentWorkspaceID: UUID(),
                requestCampaignID: campaign,
                currentCampaignID: campaign
            ),
            "a response cannot update another Brand workspace"
        )
        expect(
            !CampaignClosureRecoveryPolicy.mayApplyCompletion(
                requestOperationID: operation,
                currentOperationID: operation,
                requestActorID: owner,
                currentActorID: owner,
                requestWorkspaceID: workspace,
                currentWorkspaceID: workspace,
                requestCampaignID: campaign,
                currentCampaignID: UUID()
            ),
            "a response cannot update another campaign"
        )

        let attempt = BrandCampaignCloseAttempt(
            id: UUID(),
            workspaceID: workspace,
            actorID: owner,
            campaignID: campaign,
            publishedVersion: 3,
            expectedState: "published"
        )
        try BrandCampaignCloseAttemptStore.save(attempt)
        let roundTrip = try BrandCampaignCloseAttemptStore.load(actorID: owner, campaignID: campaign)
        expect(
            roundTrip == attempt,
            "a saved close attempt round-trips exactly"
        )
        let newerAttempt = BrandCampaignCloseAttempt(
            id: UUID(),
            workspaceID: workspace,
            actorID: owner,
            campaignID: campaign,
            publishedVersion: 4,
            expectedState: "published"
        )
        expect(
            !BrandCampaignCloseAttemptStore.clear(ifMatching: newerAttempt),
            "an older completion cannot remove a newer request"
        )
        let preservedAttempt = try BrandCampaignCloseAttemptStore.load(actorID: owner, campaignID: campaign)
        expect(
            preservedAttempt == attempt,
            "the newer request mismatch preserves the stored request"
        )
        expect(
            BrandCampaignCloseAttemptStore.clear(ifMatching: attempt),
            "a definitive result clears only its matching request"
        )
        let clearedAttempt = try BrandCampaignCloseAttemptStore.load(actorID: owner, campaignID: campaign)
        expect(
            clearedAttempt == nil,
            "a cleared close request is no longer recoverable"
        )

        print("Campaign close recovery policy and attempt store: 14 checks passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
