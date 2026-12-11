import Foundation

@main
enum BrandApplicantQueueAccessibilityTests {
    static func main() {
        precondition(BrandApplicantsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Replace a stale applicant queue channel after it connected once.")
        precondition(!BrandApplicantsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Do not loop on an initial applicant queue subscription failure.")
        precondition(!BrandApplicantsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false
        ), "Do not reconnect the applicant queue while backgrounded.")
        precondition(!BrandApplicantsRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: true
        ), "Do not restart a cancelled applicant queue listener.")

        precondition(BrandApplicantDecisionFreshnessPolicy.isLoading(
            isRefreshing: true, hasActor: true, recoveryIsReady: true
        ), "An open application must not expose decisions while its current status is refreshing.")
        precondition(BrandApplicantDecisionFreshnessPolicy.isLoading(
            isRefreshing: false, hasActor: false, recoveryIsReady: false
        ))
        precondition(!BrandApplicantDecisionFreshnessPolicy.isLoading(
            isRefreshing: false, hasActor: true, recoveryIsReady: true
        ))
        precondition(BrandApplicantDecisionFreshnessPolicy.blocksDecision(
            refreshFailed: true, hasActor: true, recoveryIsBlocked: false
        ), "A failed status refresh must block stale decisions even with an empty filtered queue.")
        precondition(BrandApplicantDecisionFreshnessPolicy.blocksDecision(
            refreshFailed: false, hasActor: false, recoveryIsBlocked: false
        ))
        precondition(!BrandApplicantDecisionFreshnessPolicy.blocksDecision(
            refreshFailed: false, hasActor: true, recoveryIsBlocked: false
        ))
        precondition(BrandApplicantDecisionFreshnessPolicy.showsAcknowledgment(
            acknowledgedState: .underReview, currentState: .underReview,
            isRefreshing: false, refreshFailed: false
        ))
        for subsequentStatus: CosignApplicationState in [.accepted, .passed, .withdrawnByCreator, .campaignClosed] {
            precondition(!BrandApplicantDecisionFreshnessPolicy.showsAcknowledgment(
                acknowledgedState: .underReview, currentState: subsequentStatus,
                isRefreshing: false, refreshFailed: false
            ), "A later decision must replace an earlier review acknowledgment.")
        }
        precondition(!BrandApplicantDecisionFreshnessPolicy.showsAcknowledgment(
            acknowledgedState: .passed, currentState: .passed,
            isRefreshing: false, refreshFailed: true
        ), "A failed current-status read cannot confirm a displayed receipt.")
        precondition(!BrandApplicantDecisionFreshnessPolicy.showsAcknowledgment(
            acknowledgedState: .underReview, currentState: .underReview,
            isRefreshing: true, refreshFailed: false
        ), "A newer in-flight refresh must finish before showing an acknowledgment.")
        precondition(
            BrandApplicantDecisionFreshnessPolicy.loadingMessage(isRefreshing: true) ==
                "Refreshing application status…"
        )
        precondition(
            BrandApplicantDecisionFreshnessPolicy.blockedMessage(
                refreshFailed: true, recoveryMessage: "stale retry"
            ) == "Couldn’t confirm this application’s current status. Reload applicants before deciding."
        )
        precondition(
            BrandApplicantDecisionFreshnessPolicy.blockedMessage(
                refreshFailed: false, recoveryMessage: "stale retry"
            ) == "stale retry"
        )

        for code in ["28000", "PGRST301", "PGRST302", "PGRST303"] {
            precondition(BrandApplicantContextPolicy.isSignInFailure(code: code))
            precondition(BrandApplicantContextPolicy.isAuthorizationFailure(code: code))
        }
        precondition(BrandApplicantContextPolicy.isAuthorizationFailure(code: "42501"))
        precondition(!BrandApplicantContextPolicy.isSignInFailure(code: "42501"))
        precondition(!BrandApplicantContextPolicy.isAuthorizationFailure(code: "55000"))
        precondition(!BrandApplicantContextPolicy.isSignInFailure(code: "PGRST202"))

        precondition(
            BrandApplicantQueueAccessibility.paginationLabel(isLoading: false, failed: false) ==
                "Load more applicants"
        )
        precondition(
            BrandApplicantQueueAccessibility.paginationHint(isLoading: false, failed: false) ==
                "Loads the next applicant page."
        )
        precondition(
            BrandApplicantQueueAccessibility.paginationLabel(isLoading: true, failed: false) ==
                "Loading more applicants"
        )
        precondition(
            BrandApplicantQueueAccessibility.paginationHint(isLoading: true, failed: false) ==
                "The next applicant page is loading."
        )
        precondition(
            BrandApplicantQueueAccessibility.paginationLabel(isLoading: false, failed: true) ==
                "Retry loading more applicants"
        )
        precondition(
            BrandApplicantQueueAccessibility.paginationHint(isLoading: false, failed: true) ==
                "Retries the next applicant page."
        )

        let campaignID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherCampaignID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let applicationID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let actorID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherActorID = UUID(uuidString: "99999999-9999-4999-8999-999999999999")!
        let operationID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let workspaceID = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!
        let savedDeal = BrandApplicantSavedDeal(
            id: UUID(), application_id: applicationID,
            campaign_id: campaignID, campaign_version: 2, brand_workspace_id: workspaceID
        )
        precondition(savedDeal.matches(
            applicationID: applicationID, campaignID: campaignID, version: 2, workspaceID: workspaceID
        ))
        for (application, campaign, version, workspace) in [
            (UUID(), campaignID, 2, workspaceID),
            (applicationID, otherCampaignID, 2, workspaceID),
            (applicationID, campaignID, 3, workspaceID),
            (applicationID, campaignID, 2, UUID())
        ] {
            precondition(!savedDeal.matches(
                applicationID: application, campaignID: campaign, version: version, workspaceID: workspace
            ), "The saved deal must match the exact application, campaign, pinned version, and workspace.")
        }
        precondition(BrandApplicantOwnerPolicy.mayDispatch(
            expectedActorID: actorID, activeActorID: actorID
        ), "A decision dispatch is allowed for the account that created its retry record.")
        precondition(!BrandApplicantOwnerPolicy.mayDispatch(
            expectedActorID: actorID, activeActorID: nil
        ), "A decision dispatch must stop after sign-out.")
        precondition(!BrandApplicantOwnerPolicy.mayDispatch(
            expectedActorID: actorID, activeActorID: otherActorID
        ), "A decision retry must never run as a different Brand account.")
        precondition(BrandApplicantContextPolicy.matchesQueueOwner(
            expectedOwnerID: actorID, currentOwnerID: actorID
        ), "A queue response can be applied while the same Brand owner is active.")
        precondition(!BrandApplicantContextPolicy.matchesQueueOwner(
            expectedOwnerID: actorID, currentOwnerID: nil
        ), "A response received after sign-out must be discarded.")
        precondition(!BrandApplicantContextPolicy.matchesQueueOwner(
            expectedOwnerID: actorID, currentOwnerID: UUID()
        ), "A response received after an account switch must be discarded.")
        precondition(BrandApplicantContextPolicy.matchesDecisionAttemptContext(
            expectedCampaignID: campaignID,
            expectedWorkspaceID: workspaceID,
            expectedApplicationID: applicationID,
            expectedCampaignVersion: 4,
            attemptCampaignID: campaignID,
            attemptWorkspaceID: workspaceID,
            attemptApplicationID: applicationID,
            attemptCampaignVersion: 4
        ), "A decision retry is usable only in its original workspace and brief version.")
        precondition(!BrandApplicantContextPolicy.matchesDecisionAttemptContext(
            expectedCampaignID: campaignID,
            expectedWorkspaceID: workspaceID,
            expectedApplicationID: applicationID,
            expectedCampaignVersion: 4,
            attemptCampaignID: otherCampaignID,
            attemptWorkspaceID: workspaceID,
            attemptApplicationID: applicationID,
            attemptCampaignVersion: 4
        ))
        precondition(!BrandApplicantContextPolicy.matchesDecisionAttemptContext(
            expectedCampaignID: campaignID,
            expectedWorkspaceID: workspaceID,
            expectedApplicationID: applicationID,
            expectedCampaignVersion: 4,
            attemptCampaignID: campaignID,
            attemptWorkspaceID: nil,
            attemptApplicationID: applicationID,
            attemptCampaignVersion: 4
        ))
        precondition(!BrandApplicantContextPolicy.matchesDecisionAttemptContext(
            expectedCampaignID: campaignID,
            expectedWorkspaceID: workspaceID,
            expectedApplicationID: applicationID,
            expectedCampaignVersion: 4,
            attemptCampaignID: campaignID,
            attemptWorkspaceID: workspaceID,
            attemptApplicationID: applicationID,
            attemptCampaignVersion: 3
        ))
        precondition(BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
            expectedCampaignID: campaignID,
            initialApplicationID: applicationID,
            initialCampaignID: campaignID,
            initialCampaignVersion: 4,
            queueApplicationID: applicationID,
            queueCampaignID: campaignID,
            queueCampaignVersion: 4
        ), "A matching queue row should replace a stale deep-link snapshot.")
        precondition(!BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
            expectedCampaignID: campaignID,
            initialApplicationID: applicationID,
            initialCampaignID: campaignID,
            initialCampaignVersion: 4,
            queueApplicationID: applicationID,
            queueCampaignID: otherCampaignID,
            queueCampaignVersion: 4
        ), "Rows from another campaign must never replace a deep link.")
        precondition(!BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
            expectedCampaignID: campaignID,
            initialApplicationID: applicationID,
            initialCampaignID: campaignID,
            initialCampaignVersion: 4,
            queueApplicationID: applicationID,
            queueCampaignID: campaignID,
            queueCampaignVersion: 5
        ), "A different pinned brief version must not replace the deep link.")
        precondition(!BrandApplicantContextPolicy.isSameDeepLinkQueueRecord(
            expectedCampaignID: campaignID,
            initialApplicationID: applicationID,
            initialCampaignID: otherCampaignID,
            initialCampaignVersion: 4,
            queueApplicationID: applicationID,
            queueCampaignID: campaignID,
            queueCampaignVersion: 4
        ), "An initial application outside the expected campaign must be rejected.")
        precondition(BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: 4, currentGeneration: 4,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: 4, currentCampaignVersion: 4
        ))
        precondition(!BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: 3, currentGeneration: 4,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: 4, currentCampaignVersion: 4
        ))
        precondition(!BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: 4, currentGeneration: 4,
            requestCampaignID: campaignID, currentCampaignID: otherCampaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: 4, currentCampaignVersion: 4
        ))
        precondition(!BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: 4, currentGeneration: 4,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: UUID(),
            requestCampaignVersion: 4, currentCampaignVersion: 4
        ), "Queue responses must be discarded after the Brand workspace changes.")
        precondition(!BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: 4, currentGeneration: 4,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: 4, currentCampaignVersion: 5
        ), "Queue responses must be discarded after the pinned brief version changes.")
        precondition(BrandApplicantContextPolicy.matchesDecisionWorkspace(
            expectedWorkspaceID: workspaceID, currentWorkspaceID: workspaceID
        ))
        precondition(!BrandApplicantContextPolicy.matchesDecisionWorkspace(
            expectedWorkspaceID: workspaceID, currentWorkspaceID: UUID()
        ), "A decision must stop when the campaign moved to another Brand workspace.")
        precondition(BrandApplicantContextPolicy.acceptsQueueRequest(
            requestGeneration: 4, currentGeneration: 4,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestCampaignVersion: 4, currentCampaignVersion: 4
        ))
        precondition(BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: 7, currentGeneration: 7,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestActorID: actorID, currentActorID: actorID,
            operationID: operationID, activeOperationID: operationID
        ))
        precondition(!BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: 6, currentGeneration: 7,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestActorID: actorID, currentActorID: actorID,
            operationID: operationID, activeOperationID: operationID
        ))
        precondition(!BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: 7, currentGeneration: 7,
            requestCampaignID: campaignID, currentCampaignID: otherCampaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestActorID: actorID, currentActorID: actorID,
            operationID: operationID, activeOperationID: operationID
        ))
        precondition(!BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: 7, currentGeneration: 7,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: UUID(),
            requestActorID: actorID, currentActorID: actorID,
            operationID: operationID, activeOperationID: operationID
        ), "A decision completion cannot update a different workspace's route.")
        precondition(!BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: 7, currentGeneration: 7,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestActorID: actorID, currentActorID: UUID(),
            operationID: operationID, activeOperationID: operationID
        ))
        precondition(!BrandApplicantContextPolicy.acceptsDecisionResponse(
            requestGeneration: 7, currentGeneration: 7,
            requestCampaignID: campaignID, currentCampaignID: campaignID,
            requestWorkspaceID: workspaceID, currentWorkspaceID: workspaceID,
            requestActorID: actorID, currentActorID: actorID,
            operationID: operationID, activeOperationID: UUID()
        ))

        print("Brand applicant pagination and stale-context tests passed.")
    }
}
