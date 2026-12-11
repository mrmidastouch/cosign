import Foundation

@main
enum CampaignMetaAdsBudgetRulesTests {
    static func main() {
        precondition(
            CampaignMetaAdsGoalRules.readinessIssue(goal: "  ")?.contains("campaign goal") == true,
            "A Meta Ads campaign should identify the result it is intended to achieve."
        )
        precondition(
            CampaignMetaAdsGoalRules.readinessIssue(goal: "Drive qualified product-page visits") == nil,
            "A stated campaign goal should pass readiness."
        )
        precondition(
            CampaignMetaAdsBudgetRules.readinessIssue(amount: "", currencyCode: "USD") == nil,
            "The Meta ad budget stays optional when the currency is valid."
        )
        precondition(
            CampaignMetaAdsBudgetRules.readinessIssue(amount: "1200.50", currencyCode: " usd ") == nil,
            "A budget with the currency's supported decimal precision should be publishable."
        )

        let unsupportedCurrency = CampaignMetaAdsBudgetRules.readinessIssue(
            amount: "", currencyCode: "ZZZ"
        )
        precondition(unsupportedCurrency?.contains("supported ISO") == true,
                     "Legacy three-letter placeholders must not pass the publish gate."
        )

        let invalidPrecision = CampaignMetaAdsBudgetRules.readinessIssue(
            amount: "1200.50", currencyCode: "JPY"
        )
        precondition(invalidPrecision?.contains("0 decimal places") == true,
                     "Budget precision must follow the selected currency."
        )

        let negativeBudget = CampaignMetaAdsBudgetRules.readinessIssue(
            amount: "-10", currencyCode: "USD"
        )
        precondition(negativeBudget != nil, "Negative Meta ad budgets must not pass readiness.")

        let overflow = CampaignMetaAdsBudgetRules.readinessIssue(
            amount: "999999999999999999999999999999", currencyCode: "USD"
        )
        precondition(overflow?.contains("too large") == true,
                     "Budgets outside the persisted integer range must not pass readiness."
        )
        print("Meta Ads goal and budget readiness checks passed.")
    }
}
