import Foundation

@main
enum BrandContractDraftOwnerPolicyTests {
    static func main() {
        let initiatingBrand = UUID()
        let anotherBrand = UUID()

        precondition(BrandContractDraftOwnerPolicy.maySave(
            expectedActorID: initiatingBrand,
            activeActorID: initiatingBrand
        ))
        precondition(!BrandContractDraftOwnerPolicy.maySave(
            expectedActorID: initiatingBrand,
            activeActorID: anotherBrand
        ))
        precondition(!BrandContractDraftOwnerPolicy.maySave(
            expectedActorID: initiatingBrand,
            activeActorID: nil
        ))

        print("Brand contract draft owner policy tests passed.")
    }
}
