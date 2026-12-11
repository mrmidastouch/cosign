import Foundation

@main
private struct SupportTicketReplyResultPolicyTests {
    static func main() {
        precondition(
            SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: 1),
            "A positive version below the PostgreSQL ceiling can advance"
        )
        precondition(
            SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: Int(Int32.max) - 1),
            "The maximum valid mutation advances to int32 max"
        )
        precondition(
            !SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: 0)
                && !SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: Int(Int32.max))
                && !SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: Int(Int32.max) + 1),
            "Mutations that cannot increment exactly once must be rejected before persistence"
        )

        for status in [SupportTicketStatus.open, .awaitingSupport, .awaitingUser] {
            precondition(
                SupportTicketReplyResultPolicy.accepts(
                    status: status,
                    returnedVersion: 8,
                    expectedVersion: 7
                ),
                "Each status returned by the requester/staff reply RPC should be accepted"
            )
        }
        precondition(
            !SupportTicketReplyResultPolicy.accepts(
                status: .resolved,
                returnedVersion: 8,
                expectedVersion: 7
            ),
            "A resolved result must not be reported as a successful reply"
        )
        precondition(
            !SupportTicketReplyResultPolicy.accepts(
                status: .awaitingSupport,
                returnedVersion: 7,
                expectedVersion: 7
            ),
            "A reply result must advance the case version"
        )
        precondition(
            !SupportTicketReplyResultPolicy.accepts(
                status: .awaitingUser,
                returnedVersion: 9,
                expectedVersion: 7
            ),
            "A reply result must advance exactly one version, as the RPC does"
        )
        precondition(
            !SupportTicketReplyResultPolicy.accepts(
                status: .open,
                returnedVersion: 6,
                expectedVersion: 7
            ),
            "A stale reply result must be rejected"
        )
        precondition(
            !SupportTicketReplyResultPolicy.accepts(
                status: .awaitingUser,
                returnedVersion: 1,
                expectedVersion: 0
            ),
            "The reply RPC requires a positive expected case version"
        )
        precondition(
            !SupportTicketReplyResultPolicy.accepts(
                status: .awaitingUser,
                returnedVersion: Int(Int32.max),
                expectedVersion: Int(Int32.max)
            ),
            "The reply policy must reject the PostgreSQL int32 overflow boundary"
        )

        for nextStatus in [SupportTicketStatus.awaitingUser, .resolved] {
            precondition(
                SupportTicketTransitionResultPolicy.accepts(
                    status: nextStatus,
                    expectedStatus: nextStatus,
                    returnedVersion: 8,
                    expectedVersion: 7
                ),
                "A transition with the requested status and exact next version should be accepted"
            )
        }
        precondition(
            !SupportTicketTransitionResultPolicy.accepts(
                status: .awaitingSupport,
                expectedStatus: .resolved,
                returnedVersion: 8,
                expectedVersion: 7
            ),
            "A transition result must match the requested status"
        )
        precondition(
            !SupportTicketTransitionResultPolicy.accepts(
                status: .resolved,
                expectedStatus: .resolved,
                returnedVersion: 9,
                expectedVersion: 7
            ),
            "A transition result must advance exactly one version"
        )
        precondition(
            !SupportTicketTransitionResultPolicy.accepts(
                status: .awaitingSupport,
                expectedStatus: .awaitingSupport,
                returnedVersion: 8,
                expectedVersion: 7
            ),
            "A transition policy must reject statuses unsupported by its RPC"
        )

        precondition(
            SupportTicketOwnerReviewResultPolicy.accepts(
                state: .requested,
                expectedState: .requested,
                returnedVersion: 7,
                expectedVersion: 7
            ),
            "A repeated request may be a no-op at the current version"
        )
        precondition(
            SupportTicketOwnerReviewResultPolicy.accepts(
                state: .requested,
                expectedState: .requested,
                returnedVersion: 8,
                expectedVersion: 7
            ),
            "A new owner-review request advances the version exactly once"
        )
        precondition(
            SupportTicketOwnerReviewResultPolicy.accepts(
                state: .reviewed,
                expectedState: .reviewed,
                returnedVersion: 8,
                expectedVersion: 7
            ),
            "Completing a requested owner review advances the version exactly once"
        )
        precondition(
            SupportTicketOwnerReviewResultPolicy.accepts(
                state: .reviewed,
                expectedState: .reviewed,
                returnedVersion: Int(Int32.max),
                expectedVersion: Int(Int32.max) - 1
            ),
            "A review may advance from max-minus-one to the int32 ceiling"
        )
        precondition(
            SupportTicketOwnerReviewResultPolicy.accepts(
                state: .requested,
                expectedState: .requested,
                returnedVersion: Int(Int32.max),
                expectedVersion: Int(Int32.max)
            ),
            "A same-version requested no-op remains valid at the PostgreSQL int32 ceiling"
        )
        precondition(
            !SupportTicketOwnerReviewResultPolicy.accepts(
                state: .requested,
                expectedState: .requested,
                returnedVersion: 9,
                expectedVersion: 7
            ),
            "An owner-review request must not skip versions"
        )
        precondition(
            !SupportTicketOwnerReviewResultPolicy.accepts(
                state: .reviewed,
                expectedState: .reviewed,
                returnedVersion: 7,
                expectedVersion: 7
            ),
            "Completing a review must advance the version"
        )
        precondition(
            !SupportTicketOwnerReviewResultPolicy.accepts(
                state: .reviewed,
                expectedState: .reviewed,
                returnedVersion: Int(Int32.max),
                expectedVersion: Int(Int32.max)
            ),
            "A review at int32 max cannot produce a successful result"
        )
        precondition(
            !SupportTicketOwnerReviewResultPolicy.accepts(
                state: .requested,
                expectedState: .reviewed,
                returnedVersion: 8,
                expectedVersion: 7
            ),
            "An owner-review result must match the requested state"
        )
        precondition(
            !SupportTicketOwnerReviewResultPolicy.accepts(
                state: .none,
                expectedState: .none,
                returnedVersion: 7,
                expectedVersion: 7
            ),
            "The owner-review RPC does not accept the none state as a mutation"
        )
        precondition(
            !SupportTicketOwnerReviewResultPolicy.accepts(
                state: .requested,
                expectedState: .requested,
                returnedVersion: Int(Int32.max),
                expectedVersion: Int(Int32.max) + 1
            ),
            "Owner-review input above PostgreSQL's int32 limit must be rejected"
        )

        precondition(
            SupportTicketOwnerReviewAttemptPolicy.accepts(nextState: .requested, expectedVersion: 7),
            "Requester review requests may use a positive in-range case version"
        )
        precondition(
            SupportTicketOwnerReviewAttemptPolicy.accepts(
                nextState: .reviewed,
                expectedVersion: Int(Int32.max) - 1
            ),
            "Staff review completion is allowed when one version increment still fits"
        )
        precondition(
            !SupportTicketOwnerReviewAttemptPolicy.accepts(
                nextState: .reviewed,
                expectedVersion: Int(Int32.max)
            ),
            "Staff review completion at int32 max must be rejected before saving an attempt"
        )
        precondition(
            SupportTicketOwnerReviewAttemptPolicy.accepts(
                nextState: .requested,
                expectedVersion: Int(Int32.max)
            ),
            "A requested-state retry at int32 max may be the SQL's valid no-op"
        )
        precondition(
            !SupportTicketOwnerReviewAttemptPolicy.accepts(nextState: .none, expectedVersion: 7),
            "The none state is not a valid owner-review mutation attempt"
        )
        precondition(
            !SupportTicketOwnerReviewAttemptPolicy.accepts(
                nextState: .requested,
                expectedVersion: Int(Int32.max) + 1
            ),
            "Owner-review attempts above the PostgreSQL int32 limit must be rejected"
        )
        print("Support ticket mutation result policy tests passed.")
    }
}
