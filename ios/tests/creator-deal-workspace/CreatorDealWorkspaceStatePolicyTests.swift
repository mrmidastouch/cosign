import Foundation

@main
private struct CreatorDealWorkspaceStatePolicyTests {
    static func main() {
        let firstDeal = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let secondDeal = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let firstUser = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let secondUser = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!

        let transitions: [(CosignDealStage, DealContractLifecycleState?, DealContractLifecycleAction?, Bool,
                           CreatorDealAgreementStep?)] = [
            (.acceptedOrOutreach, .draftGenerated, nil, false, nil),
            (.contractPending, nil, nil, false, .checking),
            (.contractPending, .draftGenerated, nil, false, .preparing),
            (.contractPending, .sent, .review, true, .review),
            (.contractPending, .sent, nil, true, .details),
            (.contractPending, .creatorReview, .sign, true, .sign),
            (.contractPending, .creatorReview, nil, true, .details),
            (.signedPreStart, .signed, .start, true, .start),
            (.signedPreStart, .signed, nil, true, .details),
            (.signedPreStart, .signed, .start, false, .checking),
            (.inProgress, .signed, .start, true, nil),
            (.readOnlyArchive, .withdrawnPreStart, nil, true, nil),
        ]
        for (stage, status, action, hasPanel, expected) in transitions {
            precondition(CreatorDealAgreementStep.resolve(
                stage: stage, verifiedState: status, availableAction: action, hasVisiblePanel: hasPanel
            ) == expected, "Workroom routing must follow the verified, visible agreement action at \(stage).")
        }

        precondition(CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(
            isEnabled: true,
            hasStructuredDeliverables: true
        ), "Configured deliverables should link to their actionable section when enabled.")
        precondition(!CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(
            isEnabled: false,
            hasStructuredDeliverables: true
        ), "A brief checklist must remain the destination while deliverables are gated off.")
        precondition(!CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(
            isEnabled: true,
            hasStructuredDeliverables: false
        ), "A deal without structured deliverables should link to its brief.")

        precondition(CreatorDealWorkspaceStatePolicy.shouldRefreshOnForeground(
            wasActive: false,
            isActive: true
        ), "Returning to the foreground must refresh deal status and terms.")
        precondition(!CreatorDealWorkspaceStatePolicy.shouldRefreshOnForeground(
            wasActive: true,
            isActive: true
        ), "An already-active app must not start a duplicate foreground refresh.")
        precondition(!CreatorDealWorkspaceStatePolicy.shouldRefreshOnForeground(
            wasActive: true,
            isActive: false
        ), "Leaving the foreground must not start a deal refresh.")

        precondition(!CreatorDealWorkspaceStatePolicy.accountChanged(
            loadedUserID: firstUser,
            activeUserID: firstUser
        ), "Refreshing tokens for the same account must not clear the workspace.")
        precondition(CreatorDealWorkspaceStatePolicy.accountChanged(
            loadedUserID: firstUser,
            activeUserID: secondUser
        ), "Switching accounts must clear the previous Creator's deal.")
        precondition(CreatorDealWorkspaceStatePolicy.accountChanged(
            loadedUserID: firstUser,
            activeUserID: nil
        ), "Signing out must clear the loaded deal.")
        precondition(CreatorDealWorkspaceStatePolicy.accountChanged(
            loadedUserID: nil,
            activeUserID: secondUser
        ), "Signing in during a pending load must trigger an account-scoped reload.")

        precondition(CreatorDealWorkspaceStatePolicy.acceptsResponse(
            requestGeneration: 4,
            activeGeneration: 4,
            requestedDealID: firstDeal,
            activeDealID: firstDeal,
            requestedUserID: firstUser,
            activeUserID: firstUser
        ), "A response for the current deal and signed-in user should apply")
        precondition(!CreatorDealWorkspaceStatePolicy.acceptsResponse(
            requestGeneration: 4,
            activeGeneration: 5,
            requestedDealID: firstDeal,
            activeDealID: firstDeal,
            requestedUserID: firstUser,
            activeUserID: firstUser
        ), "An older workspace request must not overwrite a newer refresh")
        precondition(!CreatorDealWorkspaceStatePolicy.acceptsResponse(
            requestGeneration: 4,
            activeGeneration: 4,
            requestedDealID: firstDeal,
            activeDealID: secondDeal,
            requestedUserID: firstUser,
            activeUserID: firstUser
        ), "A response for a previously opened deal must be ignored")
        precondition(!CreatorDealWorkspaceStatePolicy.acceptsResponse(
            requestGeneration: 4,
            activeGeneration: 4,
            requestedDealID: firstDeal,
            activeDealID: firstDeal,
            requestedUserID: firstUser,
            activeUserID: secondUser
        ), "A response for a previous signed-in user must be ignored")
        precondition(CreatorDealWorkspaceStatePolicy.acceptsStageChange(
            requestedDealID: firstDeal,
            currentDealID: firstDeal,
            requestedUserID: firstUser,
            activeUserID: firstUser
        ), "A stage update for the displayed deal should apply")
        precondition(!CreatorDealWorkspaceStatePolicy.acceptsStageChange(
            requestedDealID: firstDeal,
            currentDealID: secondDeal,
            requestedUserID: firstUser,
            activeUserID: firstUser
        ), "A delayed stage update must not mutate the next deal")
        precondition(!CreatorDealWorkspaceStatePolicy.acceptsStageChange(
            requestedDealID: firstDeal,
            currentDealID: firstDeal,
            requestedUserID: firstUser,
            activeUserID: secondUser
        ), "A delayed stage update must not apply after the signed-in user changes")

        print("Creator deal workspace context checks passed.")
    }
}
