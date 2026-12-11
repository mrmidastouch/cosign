import Foundation

@main
enum BrandContractAuthContextPolicyTests {
    static func main() {
        for code in ["42501", "28000", "PGRST301", "PGRST302", "PGRST303"] {
            precondition(BrandContractAccessLoss.fromReadDenial(code: code) == .workspace)
        }
        for code in [nil, "PGRST202", "PGRST000", "57014", "503"] {
            precondition(BrandContractAccessLoss.fromReadDenial(code: code) == nil,
                         "A transport failure, timeout, or missing reader must not discard an open draft.")
        }

        let firstOwner = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondOwner = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(!BrandContractAuthContextPolicy.shouldReset(
            previousOwnerID: nil, nextOwnerID: nil
        ), "An unchanged signed-out state should not invalidate the route.")
        precondition(BrandContractAuthContextPolicy.shouldReset(
            previousOwnerID: nil, nextOwnerID: firstOwner
        ), "A newly signed-in owner must replace the signed-out context.")
        precondition(BrandContractAuthContextPolicy.shouldReset(
            previousOwnerID: firstOwner, nextOwnerID: nil
        ), "Signing out must clear the previous Brand's private contract state.")
        precondition(BrandContractAuthContextPolicy.shouldReset(
            previousOwnerID: firstOwner, nextOwnerID: secondOwner
        ), "Switching owners must clear and reload private contract state.")
        precondition(!BrandContractAuthContextPolicy.shouldReset(
            previousOwnerID: firstOwner, nextOwnerID: firstOwner
        ), "Same-owner token refresh must preserve a safe in-progress draft.")

        precondition(BrandContractRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ), "The private contracts invalidation channel listens only while its scene is active.")
        precondition(!BrandContractRealtimeRefreshPolicy.shouldListen(
            isSceneActive: false, isCancelled: false
        ), "Backgrounding the app must stop its contracts listener.")
        precondition(!BrandContractRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: true
        ), "A replaced contracts task must stop its listener.")
        precondition(BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            isLoading: false,
            isLoadingMore: false,
            hasOpenDraftEditor: false
        ), "A visible idle contracts list can apply an invalidation refresh.")
        precondition(!BrandContractRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            isLoading: false,
            isLoadingMore: false,
            hasOpenDraftEditor: true
        ), "A realtime refresh must not replace the card being edited.")

        let workspace = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let otherWorkspace = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let deal = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        let otherDeal = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        precondition(BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            expectedDealID: deal,
            currentDealID: deal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ), "The exact-deal handoff accepts a response only for its current owner and route.")
        precondition(!BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: secondOwner,
            expectedDealID: deal,
            currentDealID: deal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ), "A private draft response from the previous account must be discarded.")
        precondition(!BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            expectedDealID: deal,
            currentDealID: otherDeal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ), "A response for another deal must not hydrate the handoff editor.")
        precondition(!BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            expectedDealID: deal,
            currentDealID: deal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: otherWorkspace,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ), "A response from a previous Brand workspace must be discarded.")
        precondition(!BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            expectedDealID: deal,
            currentDealID: deal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 4,
            currentGeneration: 5,
            isCancelled: false
        ), "A superseded exact-deal request must not replace current state.")
        precondition(!BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: nil,
            expectedDealID: deal,
            currentDealID: deal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: false
        ), "Signing out while a private draft read is in flight rejects the old response.")
        precondition(!BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            expectedDealID: deal,
            currentDealID: deal,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 4,
            currentGeneration: 4,
            isCancelled: true
        ), "Cancelled exact-deal reads cannot hydrate private state.")

        let acceptsCurrentResponse = BrandContractRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 7,
            currentGeneration: 7,
            isCancelled: false
        )
        precondition(acceptsCurrentResponse, "A response for the active owner/workspace/request is accepted.")
        precondition(!BrandContractRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: secondOwner,
            listOwnerID: firstOwner,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 7,
            currentGeneration: 7,
            isCancelled: false
        ), "A response from a previous account must be discarded.")
        precondition(!BrandContractRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: otherWorkspace,
            requestGeneration: 7,
            currentGeneration: 7,
            isCancelled: false
        ), "A response from the previously selected workspace must be discarded.")
        precondition(!BrandContractRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 7,
            currentGeneration: 8,
            isCancelled: false
        ), "A superseded read must not overwrite newer contract state.")
        precondition(!BrandContractRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: firstOwner,
            currentOwnerID: firstOwner,
            listOwnerID: firstOwner,
            expectedWorkspaceID: workspace,
            currentWorkspaceID: workspace,
            requestGeneration: 7,
            currentGeneration: 7,
            isCancelled: true
        ), "A cancelled response must be discarded.")

        print("Brand contract auth-context and realtime refresh policy tests passed.")
    }
}
