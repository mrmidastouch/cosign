import Foundation

@main
enum DealDeliverableWorkflowPolicyTests {
    static func main() {
        precondition(DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: true, userChoice: nil
        ), "The next deliverable should show its instructions by default")
        precondition(!DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: false, userChoice: nil
        ), "Other deliverables should keep instructions collapsed by default")
        precondition(!DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: true, userChoice: false
        ), "Creators must be able to collapse the next deliverable instructions")
        precondition(DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: false, userChoice: true
        ), "Creators must be able to expand instructions on another deliverable")
        precondition(DealDeliverablePresentationPolicy.creatorProgressSummary(
            approvedCount: 2, totalCount: 2, withBrandReviewCount: 0,
            hasNextAction: false
        ) == "All deliverables approved")
        precondition(DealDeliverablePresentationPolicy.creatorProgressSummary(
            approvedCount: 0, totalCount: 1, withBrandReviewCount: 1,
            hasNextAction: false
        ) == "1 with the Brand for review",
        "An actively reviewed deliverable must not be described as still awaiting review")
        precondition(DealDeliverablePresentationPolicy.creatorProgressSummary(
            approvedCount: 1, totalCount: 3, withBrandReviewCount: 1,
            hasNextAction: true
        ) == "1 of 3 approved",
        "The progress total remains visible when the Creator still has an actionable item")

        let dealID = UUID()
        let deliverableID = UUID()

        precondition(DealDeliverableWorkflowPolicy.canStartWorkflowAction(
            serverAllowsWorkflow: true, dealStageRawValue: nil
        ), "Routes without a deal stage must retain the authoritative server gate")
        precondition(DealDeliverableWorkflowPolicy.canStartWorkflowAction(
            serverAllowsWorkflow: true, dealStageRawValue: "in_progress"
        ), "New deliverable actions may start on an active deal")
        precondition(!DealDeliverableWorkflowPolicy.canStartWorkflowAction(
            serverAllowsWorkflow: false, dealStageRawValue: "in_progress"
        ), "A false server authorization must always close new actions")
        for closedStage in [
            "accepted_or_outreach", "contract_pending", "signed_pre_start",
            "creator_marked_complete", "brand_dispute", "approved", "payment_due",
            "payment_in_progress", "completed", "read_only_archive", "unknown"
        ] {
            precondition(!DealDeliverableWorkflowPolicy.canStartWorkflowAction(
                serverAllowsWorkflow: true, dealStageRawValue: closedStage
            ), "Known non-active stages must close new actions: \(closedStage)")
        }

        let normalized = DealDeliverableWorkflowPolicy.normalizedHTTPSLink(
            "  HTTPS://example.com/creator-work  "
        )
        precondition(normalized != nil)
        precondition(URL(string: normalized!)?.host == "example.com")
        precondition(
            DealDeliverableWorkflowPolicy.normalizedHTTPSLink("http://example.com/work") == nil
        )
        precondition(
            DealDeliverableWorkflowPolicy.normalizedHTTPSLink("https://user:secret@example.com/work") == nil
        )
        precondition(
            DealDeliverableWorkflowPolicy.normalizedHTTPSLink("https:///missing-host") == nil
        )
        precondition(
            DealDeliverableWorkflowPolicy.normalizedHTTPSLink(
                "https://example.com/" + String(repeating: "x", count: 2_100)
            ) == nil
        )

        let validSubmission = DealDeliverableSubmissionAttempt(
            dealID: dealID, deliverableID: deliverableID, expectedVersion: 0,
            requestID: UUID(), url: "https://example.com/work"
        )
        precondition(DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(validSubmission))
        precondition(DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(
            DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: deliverableID,
                expectedVersion: Int(Int32.max) - 1, requestID: UUID(),
                url: validSubmission.url
            )
        ))
        let savedSubmission = DealDeliverableSubmission(
            version: 1, url: validSubmission.url, request_id: validSubmission.requestID,
            submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: true
        )
        precondition(DealDeliverableWorkflowPolicy.submissionIsConfirmed(
            validSubmission, in: [savedSubmission]
        ))
        precondition(!DealDeliverableWorkflowPolicy.submissionIsConfirmed(
            validSubmission, in: [DealDeliverableSubmission(
                version: 1, url: validSubmission.url, request_id: validSubmission.requestID,
                submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: false
            )]
        ))
        precondition(!DealDeliverableWorkflowPolicy.submissionIsConfirmed(
            validSubmission, in: [DealDeliverableSubmission(
                version: 1, url: "https://example.com/other", request_id: validSubmission.requestID,
                submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: true
            )]
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(
            DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: deliverableID, expectedVersion: -1,
                requestID: UUID(), url: validSubmission.url
            )
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(
            DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: deliverableID, expectedVersion: Int(Int32.max),
                requestID: UUID(), url: validSubmission.url
            )
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(
            DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: deliverableID, expectedVersion: 0,
                requestID: UUID(), url: "javascript:alert(1)"
            )
        ))

        func review(
            _ action: DealDeliverableReviewAction,
            version: Int = 1,
            feedback: String? = nil,
            requestID: UUID = UUID()
        ) -> DealDeliverableReviewAttempt {
            DealDeliverableReviewAttempt(
                dealID: dealID, deliverableID: deliverableID,
                expectedVersion: version, requestID: requestID,
                action: action, feedback: feedback
            )
        }

        precondition(DealDeliverableWorkflowPolicy.isValidReviewAttempt(review(.begin)))
        precondition(DealDeliverableWorkflowPolicy.isValidReviewAttempt(review(.approve)))
        precondition(DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.approve, version: Int(Int32.max))
        ))
        let revisionAttempt = review(.revision, feedback: "Please update the opening shot")
        let savedReview = DealDeliverableReviewEvent(
            version: 1, event: "revision_requested", request_id: revisionAttempt.requestID,
            feedback: revisionAttempt.feedback,
            occurred_at: "2026-10-17T12:00:00Z", by_me: true
        )
        precondition(DealDeliverableWorkflowPolicy.reviewIsConfirmed(
            revisionAttempt, in: [savedReview]
        ))
        precondition(!DealDeliverableWorkflowPolicy.reviewIsConfirmed(
            revisionAttempt, in: [DealDeliverableReviewEvent(
                version: 1, event: "revision_requested", request_id: revisionAttempt.requestID,
                feedback: revisionAttempt.feedback,
                occurred_at: "2026-10-17T12:00:00Z", by_me: false
            )]
        ))
        precondition(!DealDeliverableWorkflowPolicy.reviewIsConfirmed(
            revisionAttempt, in: [DealDeliverableReviewEvent(
                version: 1, event: "revision_requested", request_id: revisionAttempt.requestID,
                feedback: "Different feedback",
                occurred_at: "2026-10-17T12:00:00Z", by_me: true
            )]
        ))
        precondition(!DealDeliverableWorkflowPolicy.reviewIsConfirmed(
            revisionAttempt, in: [DealDeliverableReviewEvent(
                version: 1, event: "revision_requested", request_id: UUID(),
                feedback: revisionAttempt.feedback,
                occurred_at: "2026-10-17T12:00:00Z", by_me: true
            )]
        ), "A different idempotency key must not confirm a saved review")
        precondition(DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.revision, feedback: String(repeating: "x", count: 2_000))
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.revision, feedback: " \n ")
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.revision, feedback: " leading whitespace")
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.revision, feedback: String(repeating: "x", count: 2_001))
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.begin, feedback: "unexpected")
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.revision, version: 0, feedback: "Please update the opening shot")
        ))
        precondition(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(
            review(.approve, version: Int(Int32.max) + 1)
        ))

        precondition(DealDeliverablesRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ))
        precondition(!DealDeliverablesRealtimeRefreshPolicy.shouldListen(
            isSceneActive: false, isCancelled: false
        ))
        precondition(!DealDeliverablesRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: true
        ))
        precondition(DealDeliverablesRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isMutating: false
        ))
        precondition(!DealDeliverablesRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: true, isMutating: false
        ))
        precondition(!DealDeliverablesRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isMutating: true
        ))

        print("Deal deliverable workflow policy tests passed.")
    }
}
