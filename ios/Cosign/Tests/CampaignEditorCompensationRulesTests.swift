import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
private struct CampaignEditorCompensationRulesTests {
    static func main() {
        expect(
            CampaignEditorAmountRules.readinessIssue(amount: "", currencyCode: "USD") == nil,
            "A blank flat payout remains valid when other compensation terms are present."
        )
        expect(
            CampaignEditorAmountRules.readinessIssue(amount: "125.50", currencyCode: "USD") == nil,
            "A valid payout using the currency's precision should pass readiness."
        )
        expect(
            CampaignEditorAmountRules.readinessIssue(amount: "125.501", currencyCode: "USD") != nil,
            "A payout with excess decimal precision must block publication."
        )
        expect(
            CampaignEditorAmountRules.readinessIssue(amount: "-10", currencyCode: "USD") != nil,
            "A negative payout must block publication."
        )
        expect(
            CampaignEditorAmountRules.readinessIssue(amount: "10", currencyCode: "ZZZ") != nil,
            "A payout with an unsupported currency must block publication."
        )
        print("Campaign editor flat-payout readiness checks passed.")
    }
}
