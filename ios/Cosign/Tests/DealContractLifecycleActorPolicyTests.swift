import Foundation

@main
enum DealContractLifecycleActorPolicyTests {
    static func main() {
        let brandOwner = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let otherOwner = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        precondition(DealContractLifecycleActorPolicy.accepts(
            expectedActorID: brandOwner,
            currentActorID: brandOwner
        ), "A lifecycle action can proceed for the account that loaded its status.")
        precondition(!DealContractLifecycleActorPolicy.accepts(
            expectedActorID: brandOwner,
            currentActorID: otherOwner
        ), "An account switch must reject a previously loaded contract action.")
        precondition(!DealContractLifecycleActorPolicy.accepts(
            expectedActorID: brandOwner,
            currentActorID: nil
        ), "Signing out must reject an in-flight contract action.")
        precondition(!DealContractLifecycleActorPolicy.accepts(
            expectedActorID: nil,
            currentActorID: brandOwner
        ), "A contract action without a captured owner must fail closed.")
    }
}
