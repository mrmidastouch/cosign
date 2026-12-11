import Foundation

private struct TestAttempt: Equatable {
    let version: Int
    let signatureDigest: String
    let requestID: UUID
}

@main
private enum DealContractLifecycleAttemptRecoveryTests {
    static func main() {
        let requestID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let original = TestAttempt(version: 4, signatureDigest: "terms-v4", requestID: requestID)
        let exactReplay = TestAttempt(version: 4, signatureDigest: "terms-v4", requestID: requestID)
        let newerVersion = TestAttempt(version: 5, signatureDigest: "terms-v5", requestID: UUID())
        let changedSignature = TestAttempt(version: 4, signatureDigest: "different", requestID: UUID())

        precondition(DealContractLifecycleAttemptClearPolicy.mayDelete(
            saved: original, matching: exactReplay
        ), "An exact confirmed attempt may be cleared.")
        precondition(!DealContractLifecycleAttemptClearPolicy.mayDelete(
            saved: newerVersion, matching: original
        ), "A stale response cannot clear a newer contract version's attempt.")
        precondition(!DealContractLifecycleAttemptClearPolicy.mayDelete(
            saved: changedSignature, matching: original
        ), "A stale response cannot clear a different signature attempt for the same version.")
        precondition(!DealContractLifecycleAttemptClearPolicy.mayDelete(
            saved: nil, matching: original
        ), "An absent record is not considered a record to delete.")

        print("Deal contract attempt clear-identity checks passed.")
    }
}
