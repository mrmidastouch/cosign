import Foundation

@main
enum CampaignApplicationResumePolicyTests {
    static func main() {
        let attempt = CampaignApplicationAttempt(
            campaignID: UUID(),
            version: 2,
            creatorID: UUID(),
            accountIDs: [],
            pitch: "A saved request",
            requestID: UUID()
        )

        precondition(
            CampaignApplicationReceiptLookup.initialVersion(
                savedAttempt: attempt,
                currentPublishedVersion: 3
            ) == nil,
            "A saved request must be retried by its request ID before a receipt can resolve it."
        )
        precondition(
            CampaignApplicationReceiptLookup.initialVersion(
                savedAttempt: nil,
                currentPublishedVersion: 3
            ) == 3,
            "Without a pending request, load the current version's existing receipt."
        )
        precondition(
            CampaignApplicationReceiptLookup.initialVersion(
                savedAttempt: nil,
                currentPublishedVersion: 0
            ) == nil,
            "Never query a receipt for an invalid published version."
        )

        precondition(
            CreatorApplicationStatusPresentation.title(for: .submitted) == "Submitted"
                && CreatorApplicationStatusPresentation.title(for: .underReview) == "Under review"
                && CreatorApplicationStatusPresentation.title(for: .accepted) == "Accepted"
                && CreatorApplicationStatusPresentation.title(for: .passed) == "Passed"
                && CreatorApplicationStatusPresentation.title(for: .withdrawnByCreator) == "Withdrawn"
                && CreatorApplicationStatusPresentation.title(for: .campaignClosed) == "Campaign closed",
            "Each server application state must retain its exact user-facing status."
        )
        precondition(
            CreatorApplicationStatusPresentation.detail(for: .accepted) == "Your application was accepted."
                && CreatorApplicationStatusPresentation.symbol(for: .accepted) == "checkmark.circle.fill",
            "Accepted applications must clearly lead to their accepted state."
        )

        let campaignID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherCampaignID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let creatorID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherCreatorID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        precondition(
            CampaignApplicationAttemptKey.account(
                campaignID: campaignID, creatorID: creatorID
            ) != CampaignApplicationAttemptKey.account(
                campaignID: campaignID, creatorID: otherCreatorID
            ),
            "An unresolved local request from one Creator must not block another Creator on this device."
        )
        precondition(
            CampaignApplicationAttemptKey.account(
                campaignID: campaignID, creatorID: creatorID
            ) == CampaignApplicationAttemptKey.account(
                campaignID: campaignID, creatorID: creatorID
            ),
            "The same Creator must find the original campaign request for safe retry."
        )
        precondition(CampaignApplicationContextPolicy.matches(
            requestGeneration: 3,
            activeGeneration: 3,
            requestedCampaignID: campaignID,
            activeCampaignID: campaignID,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A current campaign, published version, actor, and request should apply")
        precondition(!CampaignApplicationContextPolicy.matches(
            requestGeneration: 3,
            activeGeneration: 4,
            requestedCampaignID: campaignID,
            activeCampaignID: campaignID,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A stale load or submission generation must be ignored")
        precondition(!CampaignApplicationContextPolicy.matches(
            requestGeneration: 3,
            activeGeneration: 3,
            requestedCampaignID: campaignID,
            activeCampaignID: otherCampaignID,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A result for another campaign must be ignored")
        precondition(!CampaignApplicationContextPolicy.matches(
            requestGeneration: 3,
            activeGeneration: 3,
            requestedCampaignID: campaignID,
            activeCampaignID: campaignID,
            requestedPublishedVersion: 4,
            activePublishedVersion: 5,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A result for another published version must be ignored")
        precondition(!CampaignApplicationContextPolicy.matches(
            requestGeneration: 3,
            activeGeneration: 3,
            requestedCampaignID: campaignID,
            activeCampaignID: campaignID,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: otherCreatorID
        ), "A result for another signed-in Creator must be ignored")
        precondition(CampaignApplicationContextPolicy.attemptBelongsToCurrentContext(
            attemptCampaignID: campaignID,
            currentCampaignID: campaignID,
            attemptCreatorID: creatorID,
            authenticatedCreatorID: creatorID,
            currentCreatorID: creatorID
        ), "A saved attempt can resume only for its campaign owner")
        precondition(!CampaignApplicationContextPolicy.attemptBelongsToCurrentContext(
            attemptCampaignID: campaignID,
            currentCampaignID: campaignID,
            attemptCreatorID: creatorID,
            authenticatedCreatorID: otherCreatorID,
            currentCreatorID: otherCreatorID
        ), "A saved attempt must not be retried under another account")
        precondition(!CampaignApplicationContextPolicy.attemptBelongsToCurrentContext(
            attemptCampaignID: campaignID,
            currentCampaignID: otherCampaignID,
            attemptCreatorID: creatorID,
            authenticatedCreatorID: creatorID,
            currentCreatorID: creatorID
        ), "A saved attempt must not be sent for another campaign")

        precondition(CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasSavedSubmission: true,
            hasAuthenticatedCreator: true,
            isLoading: false,
            isSending: false
        ), "Returning to a pending or submitted application should refresh its server status")
        precondition(!CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasSavedSubmission: false,
            hasAuthenticatedCreator: true,
            isLoading: false,
            isSending: false
        ), "An unsent draft should not be reloaded when the app becomes active")
        precondition(!CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasSavedSubmission: true,
            hasAuthenticatedCreator: false,
            isLoading: false,
            isSending: false
        ), "Do not refresh private application status for a stale or signed-out Creator")
        precondition(!CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
            wasActive: true,
            isActive: true,
            hasSavedSubmission: true,
            hasAuthenticatedCreator: true,
            isLoading: false,
            isSending: false
        ), "Only a real return from background should trigger a status refresh")
        precondition(!CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasSavedSubmission: true,
            hasAuthenticatedCreator: true,
            isLoading: true,
            isSending: false
        ), "Do not overlap an active request with a foreground status refresh")
        precondition(!CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasSavedSubmission: true,
            hasAuthenticatedCreator: true,
            isLoading: false,
            isSending: true
        ), "Do not interrupt an in-flight submission")

        precondition(CampaignApplicationForegroundBriefPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCurrentCreator: true,
            hasUnresolvedApplication: false,
            isLoading: false,
            isSending: false,
            isAlreadyChecking: false
        ), "A fresh application form must recheck the public brief when the app returns.")
        precondition(!CampaignApplicationForegroundBriefPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCurrentCreator: true,
            hasUnresolvedApplication: true,
            isLoading: false,
            isSending: false,
            isAlreadyChecking: false
        ), "An unresolved application must keep its original idempotent retry path.")
        precondition(!CampaignApplicationForegroundBriefPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCurrentCreator: true,
            hasUnresolvedApplication: false,
            isLoading: true,
            isSending: false,
            isAlreadyChecking: false
        ), "Do not overlap an existing form load with the brief check.")
        precondition(!CampaignApplicationForegroundBriefPolicy.shouldRefresh(
            wasActive: true,
            isActive: true,
            hasCurrentCreator: true,
            hasUnresolvedApplication: false,
            isLoading: false,
            isSending: false,
            isAlreadyChecking: false
        ), "Only a return from background should run the brief check.")

        precondition(CampaignApplicationForegroundBriefPolicy.matchesAvailability(
            expectedCampaignID: campaignID,
            latestCampaignID: campaignID,
            expectedVersion: 4,
            latestVersion: 4,
            expectedIntake: "open",
            latestIntake: "open",
            expectedClosesAt: "2026-10-24T20:00:00Z",
            latestClosesAt: "2026-10-24T20:00:00Z"
        ), "A current published version with unchanged intake can proceed.")
        precondition(!CampaignApplicationForegroundBriefPolicy.matchesAvailability(
            expectedCampaignID: campaignID,
            latestCampaignID: campaignID,
            expectedVersion: 4,
            latestVersion: 5,
            expectedIntake: "open",
            latestIntake: "open",
            expectedClosesAt: nil,
            latestClosesAt: nil
        ), "A newly published version blocks the stale application draft.")
        precondition(!CampaignApplicationForegroundBriefPolicy.matchesAvailability(
            expectedCampaignID: campaignID,
            latestCampaignID: campaignID,
            expectedVersion: 4,
            latestVersion: 4,
            expectedIntake: "open",
            latestIntake: "paused",
            expectedClosesAt: nil,
            latestClosesAt: nil
        ), "Changed intake must block the stale application draft.")
        precondition(!CampaignApplicationForegroundBriefPolicy.matchesAvailability(
            expectedCampaignID: campaignID,
            latestCampaignID: nil,
            expectedVersion: 4,
            latestVersion: nil,
            expectedIntake: "open",
            latestIntake: nil,
            expectedClosesAt: nil,
            latestClosesAt: nil
        ), "A brief that is no longer publicly available cannot be applied to.")

        let selectedAccountA = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let selectedAccountB = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!
        let selectedAccountC = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        precondition(
            CampaignApplicationAccountRefreshPolicy.blocksSubmission(
                refreshFailed: true, accountRequired: true, hasSelectedAccounts: false
            ) && CampaignApplicationAccountRefreshPolicy.blocksSubmission(
                refreshFailed: true, accountRequired: false, hasSelectedAccounts: true
            ),
            "Do not submit required or explicitly selected accounts when eligibility could not be refreshed."
        )
        precondition(
            !CampaignApplicationAccountRefreshPolicy.blocksSubmission(
                refreshFailed: true, accountRequired: false, hasSelectedAccounts: false
            ) && !CampaignApplicationAccountRefreshPolicy.blocksSubmission(
                refreshFailed: false, accountRequired: true, hasSelectedAccounts: true
            ),
            "Optional account-free applications can still proceed, and a successful refresh should unblock submission."
        )
        precondition(
            CampaignApplicationAccountRefreshPolicy.retainedSelectedIDs(
                [selectedAccountA, selectedAccountB, selectedAccountC],
                eligibleConnectionIDs: [selectedAccountC, selectedAccountA]
            ) == [selectedAccountA, selectedAccountC],
            "After account revalidation, preserve the Creator's order while dropping a revoked or ineligible selection."
        )
        precondition(
            CampaignApplicationAccountRefreshPolicy.retainedSelectedIDs(
                [selectedAccountA], eligibleConnectionIDs: []
            ).isEmpty,
            "A selection that is no longer verified must not remain attached to the application."
        )

        print("Campaign application resume and context policy tests passed.")
    }
}
