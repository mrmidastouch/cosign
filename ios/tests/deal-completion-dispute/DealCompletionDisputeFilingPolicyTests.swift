import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func canFile(
    status: DealCompletionDisputeStatus? = nil,
    isBrand: Bool = true,
    isCreatorMarkedComplete: Bool = true,
    hasApprovedDeliverables: Bool = true,
    hasPendingAttempt: Bool = false,
    isLoading: Bool = false,
    didFail: Bool = false,
    isBusy: Bool = false
) -> Bool {
    DealCompletionDisputeFilingPolicy.canFile(
        isBrand: isBrand,
        isCreatorMarkedComplete: isCreatorMarkedComplete,
        status: status,
        hasApprovedDeliverables: hasApprovedDeliverables,
        hasPendingAttempt: hasPendingAttempt,
        isLoading: isLoading,
        didFail: didFail,
        isBusy: isBusy
    )
}

private func disputeRecord(
    status: DealCompletionDisputeStatus = .open,
    version: Int = 1,
    filedAt: String = "2026-11-20T12:00:00Z",
    responseDeadline: String = "2026-11-27T12:00:00Z",
    creatorResponse: String? = nil,
    respondedAt: String? = nil,
    creatorCanRespond: Bool = true
) -> DealCompletionDispute {
    DealCompletionDispute(
        dispute_id: UUID(),
        deal_id: UUID(),
        status: status,
        version: version,
        reason_code: .qualityConcern,
        brand_statement: "The submitted video misses the approved product feature.",
        deliverable_id: UUID(),
        deliverable_title: "Campaign video",
        deliverable_version: 1,
        creator_response: creatorResponse,
        outcome: nil,
        resolution_summary: nil,
        filed_at: filedAt,
        responded_at: respondedAt,
        resolved_at: nil,
        creator_response_deadline_at: responseDeadline,
        creator_can_respond: creatorCanRespond
    )
}

@main
private struct DealCompletionDisputeFilingPolicyTests {
    static func main() {
        responseResultPolicy()
        expect(canFile(), "A Brand can start a review when no case exists and approved work is available")
        expect(
            DealCompletionDisputeFilingPolicy.buttonTitle(
                for: nil, isStatusLoaded: true, hasPendingAttempt: false
            ) == "Raise a completion dispute",
            "A new case has a clear filing label"
        )
        expect(
            DealCompletionDisputeFilingPolicy.buttonTitle(
                for: nil, isStatusLoaded: false, hasPendingAttempt: false
            ) == nil,
            "Unknown status must not look like no prior case"
        )
        expect(
            DealCompletionDisputeFilingPolicy.buttonTitle(
                for: nil, isStatusLoaded: true, hasPendingAttempt: true
            ) == nil,
            "An uncertain saved request exposes its retry instead of another filing action"
        )

        for activeStatus in [DealCompletionDisputeStatus.open, .creatorResponded] {
            expect(!canFile(status: activeStatus), "An active case cannot be filed again")
            expect(
                DealCompletionDisputeFilingPolicy.buttonTitle(
                    for: activeStatus, isStatusLoaded: true, hasPendingAttempt: false
                ) == nil,
                "An active case does not expose a duplicate filing action"
            )
        }

        expect(!canFile(status: .creatorUpheld), "A Creator-upheld completion cannot be disputed again")
        expect(
            DealCompletionDisputeFilingPolicy.buttonTitle(
                for: .creatorUpheld, isStatusLoaded: true, hasPendingAttempt: false
            ) == nil,
            "A Creator-upheld completion does not show a re-review action"
        )
        expect(canFile(status: .brandUpheld), "A Brand may request another review after a revision is upheld")
        expect(
            DealCompletionDisputeFilingPolicy.buttonTitle(
                for: .brandUpheld, isStatusLoaded: true, hasPendingAttempt: false
            ) == "Request another review",
            "A resolved revision has the re-review label"
        )

        expect(!canFile(isBrand: false), "Creators cannot file a Brand-side completion dispute")
        expect(!canFile(isCreatorMarkedComplete: false), "A dispute cannot be filed outside the completion stage")
        expect(!canFile(hasApprovedDeliverables: false), "A dispute requires an approved deliverable")
        expect(!canFile(hasPendingAttempt: true), "A pending request must be retried before another is created")
        expect(!canFile(isLoading: true), "A filing action stays closed until status loads")
        expect(!canFile(didFail: true), "A filing action stays closed when status is unknown")
        expect(!canFile(isBusy: true), "A filing action stays closed during a mutation")

        expect(disputeRecord().isValid, "A dispute record with the exact seven-day deadline is valid")
        expect(
            disputeRecord(responseDeadline: "2026-11-27T11:59:59Z").isValid == false,
            "A deadline shorter than the server's seven-day response window is rejected"
        )
        expect(
            disputeRecord(responseDeadline: "not-a-timestamp").isValid == false,
            "Malformed filing/deadline timestamps are rejected"
        )
        expect(
            disputeRecord(
                status: .creatorResponded,
                version: 2,
                creatorResponse: "The submitted work includes the feature shown in the brief.",
                respondedAt: "2026-11-21T12:00:00Z",
                creatorCanRespond: false
            ).isValid,
            "A version-two Creator response is accepted with its response timestamp"
        )
        expect(
            disputeRecord(
                status: .creatorResponded,
                version: 2,
                creatorResponse: "The submitted work includes the feature shown in the brief.",
                respondedAt: nil,
                creatorCanRespond: false
            ).isValid == false,
            "A Creator response without its timestamp is rejected"
        )

        print("DealCompletionDisputeFilingPolicyTests PASS (response retry result, filing gates, and seven-day record validation)")
    }

    private static func responseResultPolicy() {
        let disputeID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let attempt = DealCompletionDisputeResponseAttempt(
            dealID: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!,
            disputeID: disputeID,
            expectedVersion: 1,
            response: "The approved video includes the missing product detail.",
            requestID: UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        )

        expect(
            DealCompletionDisputeResponseResultPolicy.accepts(
                disputeID: disputeID, status: .creatorResponded, version: 2, for: attempt
            ),
            "A first Creator response confirms the exact version-two transition"
        )
        for resolvedStatus in [DealCompletionDisputeStatus.creatorUpheld, .brandUpheld] {
            expect(
                DealCompletionDisputeResponseResultPolicy.accepts(
                    disputeID: disputeID, status: resolvedStatus, version: 3, for: attempt
                ),
                "A same-ID retry remains successful if Cosign resolved the response before readback"
            )
        }
        expect(
            !DealCompletionDisputeResponseResultPolicy.accepts(
                disputeID: UUID(), status: .creatorResponded, version: 2, for: attempt
            ),
            "A response result for a different dispute is rejected"
        )
        expect(
            !DealCompletionDisputeResponseResultPolicy.accepts(
                disputeID: disputeID, status: .creatorResponded, version: 3, for: attempt
            ),
            "A Creator-responded result cannot skip the exact version-two transition"
        )
        expect(
            !DealCompletionDisputeResponseResultPolicy.accepts(
                disputeID: disputeID, status: .brandUpheld, version: 2, for: attempt
            ),
            "A resolved case without the response-plus-resolution version sequence is rejected"
        )
        let staleAttempt = DealCompletionDisputeResponseAttempt(
            dealID: attempt.dealID,
            disputeID: disputeID,
            expectedVersion: 2,
            response: attempt.response,
            requestID: attempt.requestID
        )
        expect(
            !DealCompletionDisputeResponseResultPolicy.accepts(
                disputeID: disputeID, status: .creatorResponded, version: 3, for: staleAttempt
            ),
            "A response attempt cannot claim success from an impossible expected version"
        )
    }
}
