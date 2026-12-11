import Foundation

@main
enum BrandApplicantDeepLinkAuthPolicyTests {
    static func main() {
        let ownerA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let ownerB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let applicationID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let otherApplicationID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let campaignID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        let otherCampaignID = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        let workspaceID = UUID(uuidString: "30000000-0000-0000-0000-000000000001")!
        let otherWorkspaceID = UUID(uuidString: "30000000-0000-0000-0000-000000000002")!

        precondition(!BrandApplicantDeepLinkAuthPolicy.shouldReset(
            previousOwnerID: ownerA, nextOwnerID: ownerA
        ), "A same-owner token refresh should preserve the active detail.")
        precondition(BrandApplicantDeepLinkAuthPolicy.shouldReset(
            previousOwnerID: ownerA, nextOwnerID: nil
        ), "Sign-out must invalidate a private applicant detail.")
        precondition(BrandApplicantDeepLinkAuthPolicy.shouldReset(
            previousOwnerID: ownerA, nextOwnerID: ownerB
        ), "Switching accounts must invalidate the previous owner's detail.")

        func canPresent(
            detailOwnerID: UUID?, stateOwnerID: UUID?, activeOwnerID: UUID?,
            detailApplication: UUID? = applicationID,
            application: UUID = applicationID,
            detailCampaign: UUID? = campaignID,
            campaign: UUID = campaignID,
            detailWorkspace: UUID? = workspaceID,
            workspace: UUID = workspaceID
        ) -> Bool {
            BrandApplicantDeepLinkAuthPolicy.canPresent(
                detailOwnerID: detailOwnerID,
                stateOwnerID: stateOwnerID,
                activeOwnerID: activeOwnerID,
                detailApplicationID: detailApplication,
                applicationID: application,
                detailCampaignID: detailCampaign,
                campaignID: campaign,
                detailWorkspaceID: detailWorkspace,
                workspaceID: workspace
            )
        }

        precondition(canPresent(
            detailOwnerID: ownerA, stateOwnerID: ownerA, activeOwnerID: ownerA
        ), "Only a detail belonging to the active owner and route is presented.")
        precondition(!canPresent(
            detailOwnerID: ownerA, stateOwnerID: ownerA, activeOwnerID: nil
        ), "A cached detail is hidden immediately after sign-out.")
        precondition(!canPresent(
            detailOwnerID: ownerA, stateOwnerID: ownerB, activeOwnerID: ownerB
        ), "A previous owner's detail is never presented to a new account.")
        precondition(!canPresent(
            detailOwnerID: nil, stateOwnerID: ownerA, activeOwnerID: ownerA
        ), "An unowned detail is never presented.")
        precondition(!canPresent(
            detailOwnerID: ownerA, stateOwnerID: ownerA, activeOwnerID: ownerA,
            detailApplication: applicationID, application: otherApplicationID
        ), "A previous application's detail is hidden during route replacement.")
        precondition(!canPresent(
            detailOwnerID: ownerA, stateOwnerID: ownerA, activeOwnerID: ownerA,
            detailCampaign: campaignID, campaign: otherCampaignID
        ), "A previous campaign's detail is hidden during route replacement.")
        precondition(!canPresent(
            detailOwnerID: ownerA, stateOwnerID: ownerA, activeOwnerID: ownerA,
            detailWorkspace: workspaceID, workspace: otherWorkspaceID
        ), "A previous workspace's detail is hidden during route replacement.")

        func accepts(
            currentOwnerID: UUID? = ownerA,
            stateOwnerID: UUID? = ownerA,
            currentGeneration: Int = 8,
            currentApplication: UUID = applicationID,
            currentCampaign: UUID = campaignID,
            currentWorkspace: UUID = workspaceID,
            isCancelled: Bool = false
        ) -> Bool {
            BrandApplicantDeepLinkAuthPolicy.acceptsResponse(
                requestGeneration: 8,
                currentGeneration: currentGeneration,
                requestOwnerID: ownerA,
                stateOwnerID: stateOwnerID,
                activeOwnerID: currentOwnerID,
                requestApplicationID: applicationID,
                currentApplicationID: currentApplication,
                requestCampaignID: campaignID,
                currentCampaignID: currentCampaign,
                requestWorkspaceID: workspaceID,
                currentWorkspaceID: currentWorkspace,
                isCancelled: isCancelled
            )
        }

        precondition(accepts(), "The active owner's current request may be applied.")
        precondition(!accepts(currentOwnerID: nil), "Discard a response racing with sign-out.")
        precondition(!accepts(currentOwnerID: ownerB, stateOwnerID: ownerB),
                     "Discard a response racing with an account switch.")
        precondition(!accepts(stateOwnerID: nil), "Discard a response after the auth listener reset.")
        precondition(!accepts(currentGeneration: 9), "Discard a superseded response.")
        precondition(!accepts(currentApplication: otherApplicationID),
                     "Discard a response after the application route changes.")
        precondition(!accepts(currentCampaign: otherCampaignID),
                     "Discard a response after the campaign route changes.")
        precondition(!accepts(currentWorkspace: otherWorkspaceID),
                     "Discard a response after the workspace route changes.")
        precondition(!accepts(isCancelled: true), "Discard a cancelled request.")

        print("Brand applicant deep-link identity and stale-response checks passed.")
    }
}
