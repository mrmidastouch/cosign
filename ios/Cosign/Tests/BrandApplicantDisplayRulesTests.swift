import Foundation

@main
enum BrandApplicantDisplayRulesTests {
    static func main() throws {
        precondition(!BrandApplicantDisplayRules.hasAppliedSearch(""))
        precondition(
            BrandApplicantDisplayRules.hasAppliedSearch("Alice"),
            "An empty-state search message should describe only a submitted query."
        )
        precondition(BrandApplicantDisplayRules.normalizedSearch("  Alice Smith\n") == "Alice Smith")
        precondition(
            BrandApplicantDisplayRules.normalizedSearch("Alice\nSmith") == "Alice Smith",
            "Pasted line breaks must become spaces before the single-line search RPC."
        )
        precondition(
            BrandApplicantDisplayRules.normalizedSearch("Alice\t  Smith") == "Alice Smith",
            "Pasted tabs and repeated whitespace must not trigger the RPC control-character guard."
        )
        precondition(BrandApplicantDisplayRules.normalizedSearch("\n \t") == "")
        precondition(
            BrandApplicantDisplayRules.normalizedSearch(String(repeating: "a", count: 81)).count == 80
        )

        let sample = BrandApplicantDisplayRules.externalURL("  HTTPS://example.com/work  ")
        precondition(sample?.scheme?.lowercased() == "https")
        precondition(sample?.host == "example.com")
        precondition(BrandApplicantDisplayRules.externalURL("javascript:alert(1)") == nil)
        precondition(BrandApplicantDisplayRules.externalURL("file:///tmp/sample") == nil)
        precondition(BrandApplicantDisplayRules.externalURL("https://user:secret@example.com") == nil)
        precondition(BrandApplicantDisplayRules.externalURL("https:///missing-host") == nil)

        let campaignID = UUID()
        let payload = """
            {"campaign_id":"\(campaignID)","version":2,"creator_account_setup":"existing_account",
             "follower_minimum":1250,"account_age_minimum":"6_months"}
            """
        let terms = try JSONDecoder().decode(BrandApplicantUGCAccountTerms.self, from: Data(payload.utf8))
        precondition(terms.matches(campaignID: campaignID, expectedVersion: 2))
        precondition(terms.accountSetupLabel == "Existing Creator account" && terms.follower_minimum == 1250)
        precondition(terms.accountAgeLabel == "At least 6 months")
        precondition(!terms.matches(campaignID: UUID(), expectedVersion: 2))
        precondition(!terms.matches(campaignID: campaignID, expectedVersion: 3))
        let newAccount = BrandApplicantUGCAccountTerms(
            campaign_id: campaignID, version: 3, creator_account_setup: "new_account",
            follower_minimum: nil, account_age_minimum: nil
        )
        precondition(newAccount.matches(campaignID: campaignID, expectedVersion: 3))
        precondition(newAccount.accountSetupLabel == "New Creator account" && newAccount.accountAgeLabel == nil)
        let contradictory = BrandApplicantUGCAccountTerms(
            campaign_id: campaignID, version: 3, creator_account_setup: "new_account",
            follower_minimum: nil, account_age_minimum: "6_months"
        )
        precondition(!contradictory.matches(campaignID: campaignID, expectedVersion: 3))
        let legacy = BrandApplicantUGCAccountTerms(
            campaign_id: campaignID, version: 1, creator_account_setup: nil,
            follower_minimum: nil, account_age_minimum: nil
        )
        precondition(legacy.matches(campaignID: campaignID, expectedVersion: 1))
        precondition(legacy.accountSetupLabel == nil && legacy.accountAgeLabel == nil)

        print("Brand applicant display rules tests passed.")
    }
}
