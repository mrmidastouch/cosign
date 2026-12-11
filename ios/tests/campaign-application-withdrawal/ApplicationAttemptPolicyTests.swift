import Foundation

@main
enum CampaignApplicationAttemptPolicyTests {
    static func main() {
        let campaign = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let creator = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let accountA = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let accountB = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let requestID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let attempt = CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [accountA, accountB],
            pitch: "A concise pitch",
            requestID: requestID
        )

        precondition(attempt.isValid, "A scoped application submission is valid.")
        let exactRetry = CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [accountA, accountB],
            pitch: "A concise pitch",
            requestID: requestID
        )
        precondition(attempt == exactRetry, "An unknown-result retry preserves the full payload and request ID.")
        precondition(attempt.accountIDs == [accountA, accountB])
        precondition(attempt != CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [accountB, accountA],
            pitch: "A concise pitch",
            requestID: requestID
        ), "Receipt replay must keep the original ordered account selection.")
        precondition(attempt != CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [accountA, accountB],
            pitch: "A changed pitch",
            requestID: requestID
        ), "Receipt replay must keep the original pitch.")
        precondition(attempt != CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [accountA, accountB],
            pitch: "A concise pitch",
            requestID: UUID()
        ), "Receipt replay must keep the original request ID.")
        precondition(!CampaignApplicationAttempt(
            campaignID: campaign,
            version: 0,
            creatorID: creator,
            accountIDs: [accountA],
            pitch: nil,
            requestID: requestID
        ).isValid, "A submission must bind to a positive published version.")
        precondition(!CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [accountA, accountA],
            pitch: nil,
            requestID: requestID
        ).isValid, "A request cannot contain duplicate account selections.")
        precondition(!CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: Array(repeating: accountA, count: 11),
            pitch: nil,
            requestID: requestID
        ).isValid, "A request cannot exceed the server's ten-account bound.")
        precondition(!CampaignApplicationAttempt(
            campaignID: campaign,
            version: 7,
            creatorID: creator,
            accountIDs: [],
            pitch: "  untrimmed  ",
            requestID: requestID
        ).isValid, "A saved attempt must keep the normalized pitch sent to the server.")

        precondition(CampaignApplicationReceiptLookup.initialVersion(
            savedAttempt: nil, currentPublishedVersion: 7
        ) == 7, "Without a saved attempt, receipt lookup checks the current published brief.")
        precondition(CampaignApplicationReceiptLookup.initialVersion(
            savedAttempt: attempt, currentPublishedVersion: 7
        ) == nil, "A saved attempt is resolved by exact request replay, not a broad receipt lookup.")
        precondition(CampaignApplicationReceiptLookup.initialVersion(
            savedAttempt: nil, currentPublishedVersion: 0
        ) == nil, "An invalid published version cannot be used for receipt lookup.")

        precondition(CampaignApplicationReceiptContext.matches(
            receiptID: UUID(), receiptVersion: 7, receiptCreatorID: creator,
            campaignVersion: 7, currentCreatorID: creator
        ), "A receipt is visible only for its exact Creator and campaign version.")
        precondition(!CampaignApplicationReceiptContext.matches(
            receiptID: UUID(), receiptVersion: 6, receiptCreatorID: creator,
            campaignVersion: 7, currentCreatorID: creator
        ), "A receipt from an older published version cannot confirm the current brief.")
        precondition(!CampaignApplicationReceiptContext.matches(
            receiptID: UUID(), receiptVersion: 7, receiptCreatorID: creator,
            campaignVersion: 7, currentCreatorID: UUID()
        ), "A receipt cannot cross Creator accounts.")
        precondition(!CampaignApplicationReceiptContext.matches(
            receiptID: nil, receiptVersion: 7, receiptCreatorID: creator,
            campaignVersion: 7, currentCreatorID: creator
        ), "A receipt without an application ID cannot present success.")

        print("Campaign application attempt and receipt policy checks passed.")
    }
}
