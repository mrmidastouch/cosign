import Foundation

@main
enum PublicCampaignExperienceRulesTests {
    static func main() {
        precondition(PublicCampaignPageRules.isValidPageSize(returnedCount: 21, limit: 20))
        precondition(!PublicCampaignPageRules.isValidPageSize(returnedCount: 22, limit: 20))

        let formatter = ISO8601DateFormatter()
        let newer = formatter.date(from: "2026-10-17T10:00:00Z")!
        let older = formatter.date(from: "2026-10-17T09:00:00Z")!
        let id1 = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let id2 = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let creatorID = UUID()
        let otherCreatorID = UUID()
        let beforeDeadline = formatter.date(from: "2026-10-17T09:59:59Z")!
        let atDeadline = formatter.date(from: "2026-10-17T10:00:00Z")!
        let deadline = "2026-10-17T10:00:00Z"

        precondition(CampaignIntakePresentation.isOpen(
            .open, closesAt: deadline, now: beforeDeadline
        ), "An open brief should accept applications before its deadline.")
        precondition(!CampaignIntakePresentation.isOpen(
            .open, closesAt: deadline, now: atDeadline
        ), "The deadline is exclusive: intake closes at the exact timestamp.")
        precondition(CampaignIntakePresentation.label(
            .open, closesAt: deadline, now: atDeadline
        ) == "Applications closed", "A brief should show closed at its deadline.")
        precondition(!CampaignIntakePresentation.isOpen(
            .paused, closesAt: deadline, now: beforeDeadline
        ), "Paused intake remains closed before its deadline.")

        precondition(PublicCampaignPageRules.isStrictlyDescending(
            previousPublishedAt: newer,
            previousCampaignID: id1,
            nextPublishedAt: older,
            nextCampaignID: id2
        ))
        precondition(PublicCampaignPageRules.isStrictlyDescending(
            previousPublishedAt: newer,
            previousCampaignID: id2,
            nextPublishedAt: newer,
            nextCampaignID: id1
        ))
        precondition(!PublicCampaignPageRules.precedesCursor(
            publishedAt: newer,
            campaignID: id2,
            cursorPublishedAt: newer,
            cursorCampaignID: id2
        ))
        precondition(PublicCampaignPageRules.precedesCursor(
            publishedAt: newer,
            campaignID: id1,
            cursorPublishedAt: newer,
            cursorCampaignID: id2
        ))

        precondition(PublicCampaignDetailStructureRules.hasUniqueValues([id1, id2]))
        precondition(!PublicCampaignDetailStructureRules.hasUniqueValues([id1, id1]))
        precondition(PublicCampaignDetailStructureRules.hasUniquePositivePositions([1, 2, 3]))
        precondition(!PublicCampaignDetailStructureRules.hasUniquePositivePositions([1, 1]))
        precondition(!PublicCampaignDetailStructureRules.hasUniquePositivePositions([0]))
        precondition(PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "tiktok_shop",
            primaryText: "Ceramic skin serum",
            usageTerms: nil,
            productURL: "https://brand.example/product",
            shopImageCount: 3
        ), "A Shop brief needs product details, a valid product link, and its published images.")
        precondition(!PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "tiktok_shop",
            primaryText: "Ceramic skin serum",
            usageTerms: nil,
            productURL: "javascript:alert(1)",
            shopImageCount: 3
        ), "A Shop brief must not load with a non-web product URL.")
        precondition(!PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "tiktok_shop",
            primaryText: "Ceramic skin serum",
            usageTerms: nil,
            productURL: "https://brand.example/product",
            shopImageCount: 2
        ), "A Shop brief must include the minimum published product imagery.")
        precondition(PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "ugc",
            primaryText: "Short-form video",
            usageTerms: "Organic and paid social usage",
            productURL: nil,
            shopImageCount: 0
        ))
        precondition(!PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "ugc",
            primaryText: "Short-form video",
            usageTerms: nil,
            productURL: nil,
            shopImageCount: 0
        ), "UGC campaigns must carry usage terms before they can be reviewed or applied to.")
        precondition(PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "meta_ads",
            primaryText: "Three paid social concepts",
            usageTerms: "Digital ads for six months",
            productURL: nil,
            shopImageCount: 0
        ))
        precondition(!PublicCampaignDetailStructureRules.hasCompleteCategoryDetails(
            campaignType: "future_campaign_type",
            primaryText: "Any text",
            usageTerms: "Any terms",
            productURL: nil,
            shopImageCount: 0
        ), "An unknown campaign type must fail closed until its required detail rules are known.")

        precondition(CampaignApplicationStatusRules.requiresVerifiedAccount(
            accountRequired: true,
            eligibleCount: 0
        ))
        precondition(!CampaignApplicationStatusRules.requiresVerifiedAccount(
            accountRequired: false,
            eligibleCount: 0
        ))
        precondition(!CampaignApplicationStatusRules.requiresVerifiedAccount(
            accountRequired: true,
            eligibleCount: 1
        ))
        precondition(!CampaignApplicationStatusRules.needsStandaloneAccountRequirement(
            allowedPlatforms: [.instagram],
            twoAccountPlatforms: [.instagram]
        ), "A two-account requirement already satisfies the single Instagram requirement")
        precondition(!CampaignApplicationStatusRules.needsStandaloneAccountRequirement(
            allowedPlatforms: [.instagram, .facebook],
            twoAccountPlatforms: [.facebook]
        ), "A required Facebook pair already satisfies Meta Ads account eligibility")
        precondition(CampaignApplicationStatusRules.needsStandaloneAccountRequirement(
            allowedPlatforms: [.tiktokShop],
            twoAccountPlatforms: [.instagram]
        ), "An unrelated two-account requirement must not hide the TikTok Shop account requirement")

        precondition(CampaignApplicationAccountRequirementPresentation.summary(
            selectionSummary: "2 verified Instagram accounts required",
            notes: nil
        ) == "2 verified Instagram accounts required",
        "The review must show structured account requirements even when no prose note exists")
        precondition(CampaignApplicationAccountRequirementPresentation.summary(
            selectionSummary: nil,
            notes: "Use the brand-provided product account"
        ) == "Use the brand-provided product account",
        "Free-text account notes remain visible when no structured selection is required")
        precondition(CampaignApplicationAccountRequirementPresentation.summary(
            selectionSummary: "2 verified Instagram accounts required",
            notes: "Two verified Instagram accounts required. Use the brand-provided account."
        ) == "Two verified Instagram accounts required. Use the brand-provided account.",
        "When notes already state the structured requirement, don't repeat it")
        precondition(CampaignApplicationAccountRequirementPresentation.summary(
            selectionSummary: "2 verified Instagram accounts required",
            notes: "Use the brand-provided product account"
        ) == "2 verified Instagram accounts required. Use the brand-provided product account",
        "Structured eligibility and any extra account notes must both be shown")

        precondition(CampaignApplicationEntryPolicy.shouldOpenAutomatically(
            intakeOpen: true,
            hasConfirmedReceipt: false,
            loadedCurrentVersionAfterMismatch: false
        ), "An Apply action should continue directly to the form when the listed brief is current")
        precondition(!CampaignApplicationEntryPolicy.shouldOpenAutomatically(
            intakeOpen: true,
            hasConfirmedReceipt: false,
            loadedCurrentVersionAfterMismatch: true
        ), "A changed brief must be shown before opening the application form")
        precondition(!CampaignApplicationEntryPolicy.shouldOpenAutomatically(
            intakeOpen: true,
            hasConfirmedReceipt: true,
            loadedCurrentVersionAfterMismatch: false
        ), "An existing application should not reopen a new application form")
        precondition(!CampaignApplicationEntryPolicy.shouldOpenAutomatically(
            intakeOpen: false,
            hasConfirmedReceipt: false,
            loadedCurrentVersionAfterMismatch: false
        ), "A closed campaign must not open an application form")
        precondition(!CampaignApplicationEntryPolicy.shouldOpenAutomatically(
            intakeOpen: true,
            hasConfirmedReceipt: false,
            loadedCurrentVersionAfterMismatch: false,
            applicationStatusFailed: true
        ), "A failed receipt check must not open a new application form")

        precondition(CampaignApplicationStatusRetryPolicy.matches(
            requestedCampaignID: id1,
            activeCampaignID: id1,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A retry result should apply to its current campaign, version, and Creator")
        precondition(CampaignApplicationStatusRetryPolicy.canBegin(isChecking: false),
                     "A receipt lookup can start when none is in flight")
        precondition(!CampaignApplicationStatusRetryPolicy.canBegin(isChecking: true),
                     "A second receipt lookup must not race an in-flight status read")
        precondition(!CampaignApplicationStatusRetryPolicy.matches(
            requestedCampaignID: id1,
            activeCampaignID: id2,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A retry result must not be applied to another campaign")
        precondition(!CampaignApplicationStatusRetryPolicy.matches(
            requestedCampaignID: id1,
            activeCampaignID: id1,
            requestedPublishedVersion: 3,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: creatorID
        ), "A retry result must not be applied after the published brief changes")
        precondition(!CampaignApplicationStatusRetryPolicy.matches(
            requestedCampaignID: id1,
            activeCampaignID: id1,
            requestedPublishedVersion: 4,
            activePublishedVersion: 4,
            requestedCreatorID: creatorID,
            activeCreatorID: otherCreatorID
        ), "A retry result must not be shown to another signed-in Creator")

        precondition(CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCampaign: true,
            hasSignedInCreator: true,
            isLoading: false,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: false
        ), "Returning to the app should refresh an open Creator campaign’s application status")
        precondition(!CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCampaign: true,
            hasSignedInCreator: false,
            isLoading: false,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: false
        ), "A signed-out visitor has no private Creator status to refresh")
        precondition(!CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(
            wasActive: true,
            isActive: true,
            hasCampaign: true,
            hasSignedInCreator: true,
            isLoading: false,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: false
        ), "A status refresh should run only on a real return to the foreground")
        precondition(!CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCampaign: true,
            hasSignedInCreator: true,
            isLoading: false,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: true
        ), "Foreground refresh must not interfere with an active application or withdrawal confirmation")
        precondition(!CampaignApplicationForegroundStatusRefreshPolicy.shouldRefresh(
            wasActive: false,
            isActive: true,
            hasCampaign: false,
            hasSignedInCreator: true,
            isLoading: false,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: false
        ), "No campaign detail means no application status refresh")

        precondition(CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true
        ), "An active signed-in Creator can receive campaign status invalidations")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: false
        ), "Campaign status Realtime must not start for a signed-out visitor")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: false,
            isCancelled: false,
            hasSignedInCreator: true
        ), "Campaign status Realtime should pause in the background")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldListen(
            isSceneActive: true,
            isCancelled: true,
            hasSignedInCreator: true
        ), "A cancelled detail task must not keep its private channel alive")
        precondition(CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true
        ), "Replace a stale campaign detail channel after it connected once")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true
        ), "Do not loop on the initial campaign detail subscription failure")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false,
            hasSignedInCreator: true
        ), "Do not reconnect private campaign status in the background")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: true,
            hasSignedInCreator: true
        ), "Do not restart a cancelled campaign detail listener")
        precondition(!CampaignApplicationDetailRealtimePolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: false
        ), "Do not recreate a signed-out campaign detail channel")
        precondition(CampaignApplicationDetailRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: false
        ), "An active detail can refresh the Creator's application status")
        precondition(!CampaignApplicationDetailRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true,
            isChecking: true,
            isWithdrawing: false,
            applicationFlowPresented: false
        ), "Realtime refreshes must not overlap an application status request")
        precondition(!CampaignApplicationDetailRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true,
            isChecking: false,
            isWithdrawing: true,
            applicationFlowPresented: false
        ), "Realtime refreshes must not overlap a withdrawal")
        precondition(!CampaignApplicationDetailRealtimePolicy.canRefresh(
            isSceneActive: true,
            isCancelled: false,
            hasSignedInCreator: true,
            isChecking: false,
            isWithdrawing: false,
            applicationFlowPresented: true
        ), "Realtime refreshes must not interrupt the application or confirmation flow")

        let receiptID = UUID()
        precondition(CampaignApplicationReceiptContext.matches(
            receiptID: receiptID,
            receiptVersion: 4,
            receiptCreatorID: creatorID,
            campaignVersion: 4,
            currentCreatorID: creatorID
        ), "A confirmed receipt should be shown for its Creator and brief version")
        precondition(!CampaignApplicationReceiptContext.matches(
            receiptID: receiptID,
            receiptVersion: 3,
            receiptCreatorID: creatorID,
            campaignVersion: 4,
            currentCreatorID: creatorID
        ), "A receipt for an older brief version must not block a current application")
        precondition(!CampaignApplicationReceiptContext.matches(
            receiptID: receiptID,
            receiptVersion: 4,
            receiptCreatorID: creatorID,
            campaignVersion: 4,
            currentCreatorID: otherCreatorID
        ), "A receipt belonging to another signed-in Creator must not be shown")
        precondition(CampaignApplicationReceiptContext.needsLookup(
            currentCreatorID: creatorID,
            hasMatchingReceipt: false
        ), "A signed-in Creator needs a receipt lookup before Apply is shown")
        precondition(!CampaignApplicationReceiptContext.needsLookup(
            currentCreatorID: nil,
            hasMatchingReceipt: false
        ), "Signed-out visitors can continue to the application sign-in gate")
        precondition(!CampaignApplicationReceiptContext.needsLookup(
            currentCreatorID: creatorID,
            hasMatchingReceipt: true
        ), "A locally confirmed receipt does not need another lookup")

        print("Public campaign pagination, detail structure, and application status tests passed.")
    }
}
