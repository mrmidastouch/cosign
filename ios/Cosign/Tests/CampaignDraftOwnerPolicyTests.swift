import Foundation

@main
enum CampaignDraftOwnerPolicyTests {
    static func main() {
        let brandID = UUID()
        precondition(CampaignDraftOwnerPolicy.mayDispatch(
            expectedActorID: brandID, activeActorID: brandID
        ))
        precondition(!CampaignDraftOwnerPolicy.mayDispatch(
            expectedActorID: brandID, activeActorID: UUID()
        ))
        precondition(!CampaignDraftOwnerPolicy.mayDispatch(
            expectedActorID: brandID, activeActorID: nil
        ))

        print("Campaign draft owner policy tests passed.")
    }
}
