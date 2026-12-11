import Foundation

@main
enum BrandCampaignSummaryPageRulesTests {
    static func main() {
        let workspace = UUID(uuidString: "00000000-0000-0000-0000-000000000010")!
        let otherWorkspace = UUID(uuidString: "00000000-0000-0000-0000-000000000011")!
        let actor = UUID(uuidString: "00000000-0000-0000-0000-000000000020")!
        let otherActor = UUID(uuidString: "00000000-0000-0000-0000-000000000021")!
        let request = UUID(uuidString: "00000000-0000-0000-0000-000000000030")!
        let otherRequest = UUID(uuidString: "00000000-0000-0000-0000-000000000031")!
        let operation = UUID(uuidString: "00000000-0000-0000-0000-000000000040")!
        let otherOperation = UUID(uuidString: "00000000-0000-0000-0000-000000000041")!

        precondition(!BrandCampaignAuthContextPolicy.shouldReset(
            previousOwnerID: actor, nextOwnerID: actor
        ), "Refreshing the same account must not discard campaign state.")
        precondition(BrandCampaignAuthContextPolicy.shouldReset(
            previousOwnerID: actor, nextOwnerID: otherActor
        ), "Changing accounts must clear the previous Brand's campaign data.")
        precondition(BrandCampaignAuthContextPolicy.shouldReset(
            previousOwnerID: actor, nextOwnerID: nil
        ), "Signing out must clear private campaign data.")
        precondition(BrandCampaignAuthContextPolicy.shouldReset(
            previousOwnerID: nil, nextOwnerID: actor
        ), "A newly authenticated account must be distinguished from signed out.")

        precondition(BrandCampaignMembershipPolicy.mayReadCampaigns(
            membershipExists: true, isRevoked: false
        ), "An active Brand member may read the shared campaign list.")
        precondition(!BrandCampaignMembershipPolicy.mayReadCampaigns(
            membershipExists: false, isRevoked: false
        ), "A missing membership must not retain a cached campaign list.")
        precondition(!BrandCampaignMembershipPolicy.mayReadCampaigns(
            membershipExists: true, isRevoked: true
        ), "A revoked membership must not retain a cached campaign list.")

        precondition(BrandCampaignSummaryOwnerContext.matches(
            expectedOwnerID: actor, activeOwnerID: actor
        ), "Campaign reads may proceed for the initiating Brand.")
        precondition(!BrandCampaignSummaryOwnerContext.matches(
            expectedOwnerID: actor, activeOwnerID: otherActor
        ), "A switched Brand must not receive the initiating Brand's campaign page.")
        precondition(!BrandCampaignSummaryOwnerContext.matches(
            expectedOwnerID: actor, activeOwnerID: nil
        ), "A signed-out session must not receive a private campaign page.")

        precondition(BrandCampaignRouteContextPolicy.acceptsRouteResponse(
            requestGeneration: 4, currentGeneration: 4,
            requestWorkspaceID: workspace, currentWorkspaceID: workspace
        ))
        precondition(!BrandCampaignRouteContextPolicy.acceptsRouteResponse(
            requestGeneration: 4, currentGeneration: 5,
            requestWorkspaceID: workspace, currentWorkspaceID: workspace
        ))
        precondition(!BrandCampaignRouteContextPolicy.acceptsRouteResponse(
            requestGeneration: 4, currentGeneration: 4,
            requestWorkspaceID: workspace, currentWorkspaceID: otherWorkspace
        ))

        precondition(BrandCampaignResumeRefreshPolicy.shouldRefresh(
            sceneIsActive: true,
            loadedWorkspaceMatches: true,
            isLoading: false,
            isCheckingAccess: false,
            isCreating: false,
            isLoadingMore: false
        ))
        precondition(!BrandCampaignResumeRefreshPolicy.shouldRefresh(
            sceneIsActive: false,
            loadedWorkspaceMatches: true,
            isLoading: false,
            isCheckingAccess: false,
            isCreating: false,
            isLoadingMore: false
        ))
        precondition(!BrandCampaignResumeRefreshPolicy.shouldRefresh(
            sceneIsActive: true,
            loadedWorkspaceMatches: false,
            isLoading: false,
            isCheckingAccess: false,
            isCreating: false,
            isLoadingMore: false
        ))
        precondition(!BrandCampaignResumeRefreshPolicy.shouldRefresh(
            sceneIsActive: true,
            loadedWorkspaceMatches: true,
            isLoading: false,
            isCheckingAccess: false,
            isCreating: true,
            isLoadingMore: false
        ))
        precondition(!BrandCampaignResumeRefreshPolicy.shouldRefresh(
            sceneIsActive: true,
            loadedWorkspaceMatches: true,
            isLoading: false,
            isCheckingAccess: false,
            isCreating: false,
            isLoadingMore: true
        ))

        precondition(BrandCampaignRouteContextPolicy.acceptsCreateResponse(
            requestWorkspaceID: workspace, currentWorkspaceID: workspace,
            requestActorID: actor, currentActorID: actor,
            requestID: request, pendingRequestID: request,
            operationID: operation, activeOperationID: operation
        ))
        precondition(!BrandCampaignRouteContextPolicy.acceptsCreateResponse(
            requestWorkspaceID: workspace, currentWorkspaceID: otherWorkspace,
            requestActorID: actor, currentActorID: actor,
            requestID: request, pendingRequestID: request,
            operationID: operation, activeOperationID: operation
        ))
        precondition(!BrandCampaignRouteContextPolicy.acceptsCreateResponse(
            requestWorkspaceID: workspace, currentWorkspaceID: workspace,
            requestActorID: actor, currentActorID: otherActor,
            requestID: request, pendingRequestID: request,
            operationID: operation, activeOperationID: operation
        ))
        precondition(!BrandCampaignRouteContextPolicy.acceptsCreateResponse(
            requestWorkspaceID: workspace, currentWorkspaceID: workspace,
            requestActorID: actor, currentActorID: actor,
            requestID: request, pendingRequestID: otherRequest,
            operationID: operation, activeOperationID: operation
        ))
        precondition(!BrandCampaignRouteContextPolicy.acceptsCreateResponse(
            requestWorkspaceID: workspace, currentWorkspaceID: workspace,
            requestActorID: actor, currentActorID: actor,
            requestID: request, pendingRequestID: request,
            operationID: operation, activeOperationID: otherOperation
        ))

        precondition(!BrandCampaignSummaryPageRules.hasMore(returnedCount: 19, pageSize: 20))
        precondition(!BrandCampaignSummaryPageRules.hasMore(returnedCount: 20, pageSize: 20))
        precondition(BrandCampaignSummaryPageRules.hasMore(returnedCount: 21, pageSize: 20))

        precondition(!BrandCampaignSummaryPageRules.hasMore(returnedCount: 49, pageSize: 50))
        precondition(BrandCampaignSummaryPageRules.hasMore(returnedCount: 50, pageSize: 50))

        let formatter = ISO8601DateFormatter()
        let newest = formatter.date(from: "2026-10-17T10:00:00Z")!
        let older = formatter.date(from: "2026-10-17T09:00:00Z")!
        let id1 = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let id2 = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(BrandCampaignSummaryPageRules.timestamp("2026-10-17T10:00:00.123Z") != nil)
        precondition(BrandCampaignSummaryPageRules.timestamp("not-a-date") == nil)
        precondition(BrandCampaignSummaryPageRules.isStrictlyDescending(
            previousUpdatedAt: newest,
            previousCampaignID: id2,
            nextUpdatedAt: older,
            nextCampaignID: id1
        ))
        precondition(BrandCampaignSummaryPageRules.isStrictlyDescending(
            previousUpdatedAt: newest,
            previousCampaignID: id2,
            nextUpdatedAt: newest,
            nextCampaignID: id1
        ))
        precondition(!BrandCampaignSummaryPageRules.isStrictlyDescending(
            previousUpdatedAt: newest,
            previousCampaignID: id1,
            nextUpdatedAt: newest,
            nextCampaignID: id2
        ))
        precondition(BrandCampaignSummaryPageRules.precedesCursor(
            updatedAt: older,
            campaignID: id2,
            cursorUpdatedAt: newest,
            cursorCampaignID: id1
        ))
        precondition(BrandCampaignSummaryPageRules.precedesCursor(
            updatedAt: newest,
            campaignID: id1,
            cursorUpdatedAt: newest,
            cursorCampaignID: id2
        ))
        precondition(!BrandCampaignSummaryPageRules.precedesCursor(
            updatedAt: newest,
            campaignID: id2,
            cursorUpdatedAt: newest,
            cursorCampaignID: id2
        ))

        print("Brand campaign page and cursor rules tests passed.")
    }
}
