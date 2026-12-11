import Foundation

@main
enum BrandContractTemplateOwnerPolicyTests {
    static func main() {
        let originalBrand = UUID()
        precondition(BrandContractTemplateOwnerPolicy.maySave(
            expectedActorID: originalBrand, activeActorID: originalBrand
        ))
        precondition(!BrandContractTemplateOwnerPolicy.maySave(
            expectedActorID: originalBrand, activeActorID: UUID()
        ))
        precondition(!BrandContractTemplateOwnerPolicy.maySave(
            expectedActorID: originalBrand, activeActorID: nil
        ))

        print("Brand contract template owner policy tests passed.")
    }
}
