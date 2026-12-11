import Foundation

@main
enum CampaignApplicationWithdrawalPolicyTests {
    static func main() {
        let campaignID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let applicationID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let creatorID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherCreatorID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let requestID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let attempt = CampaignApplicationWithdrawalAttempt(
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 4,
            creatorID: creatorID,
            expectedState: .submitted,
            requestID: requestID
        )

        precondition(CampaignApplicationMutationOwnerPolicy.mayDispatch(
            expectedCreatorID: creatorID, activeOwnerID: creatorID
        ), "An application mutation may run for its initiating Creator.")
        precondition(!CampaignApplicationMutationOwnerPolicy.mayDispatch(
            expectedCreatorID: creatorID, activeOwnerID: otherCreatorID
        ), "An application mutation must stop after switching Creator accounts.")
        precondition(!CampaignApplicationMutationOwnerPolicy.mayDispatch(
            expectedCreatorID: creatorID, activeOwnerID: nil
        ), "An application mutation must stop after sign-out.")

        precondition(attempt.isValid, "A pending Creator application can be withdrawn.")
        precondition(CampaignApplicationWithdrawalPolicy.canWithdraw(.submitted))
        precondition(CampaignApplicationWithdrawalPolicy.canWithdraw(.underReview))
        precondition(!CampaignApplicationWithdrawalPolicy.canWithdraw(.accepted))
        precondition(!CampaignApplicationWithdrawalPolicy.canWithdraw(.passed))
        precondition(!CampaignApplicationWithdrawalPolicy.canWithdraw(.withdrawnByCreator))
        precondition(!CampaignApplicationWithdrawalPolicy.canWithdraw(.campaignClosed))
        precondition(CampaignApplicationWithdrawalPolicy.matches(
            attempt,
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 4,
            creatorID: creatorID
        ), "A retry belongs to the exact Creator, application, campaign, and version.")
        precondition(!CampaignApplicationWithdrawalPolicy.matches(
            attempt,
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 5,
            creatorID: creatorID
        ), "A saved withdrawal cannot be replayed against a newer campaign version.")
        precondition(!CampaignApplicationWithdrawalPolicy.matches(
            attempt,
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 4,
            creatorID: UUID()
        ), "A saved withdrawal cannot cross Creator accounts.")
        precondition(CampaignApplicationWithdrawalPolicy.shouldKeepPendingAttempt(
            attempt,
            status: CreatorApplicationStatus(
                application_id: applicationID,
                application_state: .submitted
            ),
            campaignID: campaignID,
            campaignVersion: 4,
            creatorID: creatorID
        ), "An uncertain withdrawal stays retryable while the server still reports its expected state.")
        precondition(!CampaignApplicationWithdrawalPolicy.shouldKeepPendingAttempt(
            attempt,
            status: CreatorApplicationStatus(
                application_id: applicationID,
                application_state: .withdrawnByCreator
            ),
            campaignID: campaignID,
            campaignVersion: 4,
            creatorID: creatorID
        ), "A server-confirmed withdrawal clears the pending retry record.")
        precondition(!CampaignApplicationWithdrawalPolicy.shouldKeepPendingAttempt(
            attempt,
            status: CreatorApplicationStatus(
                application_id: applicationID,
                application_state: .accepted
            ),
            campaignID: campaignID,
            campaignVersion: 4,
            creatorID: creatorID
        ), "A changed terminal decision clears the stale retry record.")
        precondition(!CampaignApplicationWithdrawalPolicy.shouldKeepPendingAttempt(
            attempt,
            status: nil,
            campaignID: campaignID,
            campaignVersion: 4,
            creatorID: creatorID
        ), "A successful owner-scoped status lookup with no receipt clears the stale record.")

        let sameRetry = CampaignApplicationWithdrawalAttempt(
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 4,
            creatorID: creatorID,
            expectedState: .submitted,
            requestID: requestID
        )
        precondition(attempt == sameRetry, "An unknown-result retry preserves the same request key.")
        precondition(!CampaignApplicationWithdrawalAttempt(
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 0,
            creatorID: creatorID,
            expectedState: .submitted,
            requestID: requestID
        ).isValid, "A withdrawal must name a positive published version.")
        precondition(!CampaignApplicationWithdrawalAttempt(
            campaignID: campaignID,
            applicationID: applicationID,
            campaignVersion: 4,
            creatorID: creatorID,
            expectedState: .accepted,
            requestID: requestID
        ).isValid, "A terminal decision cannot be submitted as a withdrawal precondition.")

        print("Campaign application withdrawal policy checks passed.")
    }
}
