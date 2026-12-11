import Foundation

@main
enum CampaignIntakeMutationOwnerPolicyTests {
    static func main() {
        let initiatingBrand = UUID()
        precondition(CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: initiatingBrand, activeActorID: initiatingBrand
        ))
        precondition(!CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: initiatingBrand, activeActorID: UUID()
        ))
        precondition(!CampaignIntakeMutationOwnerPolicy.mayDispatch(
            expectedActorID: initiatingBrand, activeActorID: nil
        ))

        precondition(CampaignIntakeReceiptPresentation.message(
            version: 1, currentVersion: 1, state: "published", intake: .open
        ).contains("Version 1 is accepting applications."))
        precondition(CampaignIntakeReceiptPresentation.message(
            version: 1, currentVersion: 3, state: "published", intake: .paused
        ) == "The intake change for version 1 was confirmed. Applications are paused for version 3.")
        precondition(CampaignIntakeReceiptPresentation.message(
            version: 1, currentVersion: 3, state: "published", intake: .closed
        ).contains("Applications are closed for version 3."))
        precondition(CampaignIntakeReceiptPresentation.message(
            version: 1, currentVersion: 3, state: "filled_or_closed", intake: nil
        ).contains("This listing has ended."))
        precondition(CampaignIntakeReceiptPresentation.message(
            version: 1, currentVersion: 3, state: "paused", intake: nil
        ).contains("The listing is now paused."))

        print("Campaign intake mutation owner and current status tests passed.")
    }
}
