import Foundation

@main
enum OnboardingCompletionRecoveryPolicyTests {
    private enum MarkerError: Error, Equatable {
        case completionTransport
        case validationFailure
        case receiptRead
        case staleOwner
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var storedValue = 0

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return storedValue
        }

        func increment() {
            lock.lock()
            defer { lock.unlock() }
            storedValue += 1
        }
    }

    static func main() async throws {
        try await testLostCompletionResponseRecoversExactProfile()
        try await testNilMismatchedAndUnreadableReadinessPreservesOriginalError()
        try await testStaleOwnerBeforeOrAfterReadCannotSucceed()
        try await testExplicitFailuresAndCancellationDoNotCheckReadiness()
        try await testCancellationDuringRecoveryCannotSucceed()
        testAmbiguousTransportAndDecodeClassification()

        precondition(OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "40001", message: "onboarding_draft_changed"
        ))
        precondition(OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "23505", message: "onboarding_already_complete"
        ))
        precondition(!OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "23505", message: "other_unique_violation"
        ))
        precondition(OnboardingCompletionRecoveryPolicy.shouldReloadDraft(
            postgresCode: "22023", message: "brand_onboarding_incomplete"
        ))
        print("Onboarding completion recovery policy checks passed.")
    }

    private static func testLostCompletionResponseRecoversExactProfile() async throws {
        let expected = UUID()
        let ownerChecks = Counter()
        let reads = Counter()
        let recovered = try await OnboardingCompletionRecoveryPolicy.recoverProfile(
            profileID: expected,
            after: URLError(.timedOut),
            httpStatus: nil,
            verifyOwner: { ownerChecks.increment() },
            readReadyProfile: {
                reads.increment()
                return expected
            }
        )
        precondition(recovered == expected)
        precondition(ownerChecks.value == 2, "Owner must be checked before and after the receipt read.")
        precondition(reads.value == 1)
    }

    private static func testNilMismatchedAndUnreadableReadinessPreservesOriginalError() async throws {
        let expected = UUID()
        let original = MarkerError.completionTransport

        for receipt in [UUID?.none, UUID?.some(UUID())] {
            let ownerChecks = Counter()
            let reads = Counter()
            do {
                _ = try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                    profileID: expected,
                    after: original,
                    httpStatus: 503,
                    verifyOwner: { ownerChecks.increment() },
                    readReadyProfile: {
                        reads.increment()
                        return receipt
                    }
                )
                preconditionFailure("A missing or mismatched receipt must not report completion.")
            } catch let error as MarkerError {
                precondition(error == original, "The original completion error must be preserved.")
            }
            precondition(ownerChecks.value == 2)
            precondition(reads.value == 1)
        }

        let ownerChecks = Counter()
        let reads = Counter()
        do {
            _ = try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                profileID: expected,
                after: original,
                httpStatus: 503,
                verifyOwner: { ownerChecks.increment() },
                readReadyProfile: {
                    reads.increment()
                    throw MarkerError.receiptRead
                }
            )
            preconditionFailure("A failed receipt read must not report completion.")
        } catch let error as MarkerError {
            precondition(error == original, "Receipt errors must not replace the original transport error.")
        }
        precondition(ownerChecks.value == 2, "Owner must be rechecked even after an unreadable receipt.")
        precondition(reads.value == 1)
    }

    private static func testStaleOwnerBeforeOrAfterReadCannotSucceed() async throws {
        let expected = UUID()
        let original = MarkerError.completionTransport

        let beforeChecks = Counter()
        let beforeReads = Counter()
        do {
            _ = try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                profileID: expected,
                after: original,
                httpStatus: 500,
                verifyOwner: {
                    beforeChecks.increment()
                    throw MarkerError.staleOwner
                },
                readReadyProfile: {
                    beforeReads.increment()
                    return expected
                }
            )
            preconditionFailure("A stale owner before the read must not recover completion.")
        } catch let error as MarkerError {
            precondition(error == .staleOwner)
        }
        precondition(beforeChecks.value == 1)
        precondition(beforeReads.value == 0)

        let afterChecks = Counter()
        let afterReads = Counter()
        do {
            _ = try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                profileID: expected,
                after: original,
                httpStatus: 500,
                verifyOwner: {
                    afterChecks.increment()
                    if afterChecks.value == 2 { throw MarkerError.staleOwner }
                },
                readReadyProfile: {
                    afterReads.increment()
                    return expected
                }
            )
            preconditionFailure("An owner change during the receipt read must not recover completion.")
        } catch let error as MarkerError {
            precondition(error == .staleOwner)
        }
        precondition(afterChecks.value == 2)
        precondition(afterReads.value == 1)
    }

    private static func testExplicitFailuresAndCancellationDoNotCheckReadiness() async throws {
        let expected = UUID()
        let ownerChecks = Counter()
        let reads = Counter()

        for (error, status) in [
            (URLError(.timedOut) as Error, Optional(400)),
            (URLError(.badURL) as Error, Optional<Int>.none),
            (MarkerError.validationFailure as Error, Optional<Int>.none),
            (CancellationError() as Error, Optional<Int>.none),
        ] {
            do {
                _ = try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                    profileID: expected,
                    after: error,
                    httpStatus: status,
                    verifyOwner: { ownerChecks.increment() },
                    readReadyProfile: {
                        reads.increment()
                        return expected
                    }
                )
                preconditionFailure("Explicit errors and cancellation must preserve the failed completion.")
            } catch {
                precondition(ownerChecks.value == 0)
                precondition(reads.value == 0)
            }
        }
    }

    private static func testCancellationDuringRecoveryCannotSucceed() async throws {
        let expected = UUID()
        let ownerChecks = Counter()
        let reads = Counter()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await OnboardingCompletionRecoveryPolicy.recoverProfile(
                profileID: expected,
                after: URLError(.timedOut),
                httpStatus: nil,
                verifyOwner: { ownerChecks.increment() },
                readReadyProfile: {
                    reads.increment()
                    return expected
                }
            )
        }
        do {
            _ = try await task.value
            preconditionFailure("A cancelled recovery task must not report completion.")
        } catch is CancellationError {
            precondition(ownerChecks.value == 0)
            precondition(reads.value == 0)
        }
    }

    private static func testAmbiguousTransportAndDecodeClassification() {
        for status in [408, 500, 599] {
            precondition(OnboardingCompletionRecoveryPolicy.shouldCheckReadiness(
                after: MarkerError.completionTransport,
                httpStatus: status
            ))
        }
        for status in [400, 401, 403, 404, 409] {
            precondition(!OnboardingCompletionRecoveryPolicy.shouldCheckReadiness(
                after: URLError(.timedOut),
                httpStatus: status
            ), "An explicit non-ambiguous HTTP status must take precedence over transport-shaped error.")
        }
        precondition(OnboardingCompletionRecoveryPolicy.shouldCheckReadiness(
            after: DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "fixture")),
            httpStatus: nil
        ))
        for code in [URLError.Code.networkConnectionLost, .notConnectedToInternet, .badServerResponse,
                     .cannotDecodeRawData, .cannotDecodeContentData] {
            precondition(OnboardingCompletionRecoveryPolicy.shouldCheckReadiness(
                after: URLError(code),
                httpStatus: nil
            ))
        }
        precondition(!OnboardingCompletionRecoveryPolicy.shouldCheckReadiness(
            after: URLError(.badURL),
            httpStatus: nil
        ))
        precondition(!OnboardingCompletionRecoveryPolicy.shouldCheckReadiness(
            after: CancellationError(),
            httpStatus: nil
        ))
    }
}
