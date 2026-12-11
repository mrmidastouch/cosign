import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private struct ClearTestAttempt: Equatable {
    let version: Int
    let payload: String
    let requestID: UUID
}

@main
private struct DealDeliverablePolicyTests {
    static func main() {
        releaseAndPreviewAvailability()
        signedInstallmentAssignments()
        expect(DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: true, userChoice: nil
        ), "The next deliverable should show its instructions by default")
        expect(!DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: false, userChoice: nil
        ), "Other deliverables should keep instructions collapsed by default")
        expect(!DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: true, userChoice: false
        ), "Creators must be able to collapse the next deliverable instructions")
        expect(DealDeliverablePresentationPolicy.instructionsExpanded(
            isNext: false, userChoice: true
        ), "Creators must be able to expand instructions on another deliverable")

        expect(DealDeliverablesRealtimeRefreshPolicy.realtimeReconnectGraceNanoseconds ==
            5_000_000_000,
            "Give an established notifications channel a short socket-reconnect grace period")
        expect(DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ), "A deliverables listener that stays unsubscribed must recover")
        expect(!DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: false, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ), "An initial subscription failure must stay on the normal retry path")
        expect(!DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: false,
            isSceneActive: true, isCancelled: false
        ), "A channel that rejoined during the grace period must remain in place")
        expect(!DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: false, isCancelled: false
        ), "A backgrounded deliverables screen must not restart its channel")
        expect(!DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: true
        ), "A cancelled deliverables screen must not restart its channel")
        expect(!DealDeliverablesRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false, isLoading: false, isMutating: true
        ), "A remote invalidation must wait for the active review or submission")
        expect(!DealDeliverablesRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false, isLoading: true, isMutating: false
        ), "A remote invalidation must wait for an already pending read")
        expect(DealDeliverablesRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false, isLoading: false, isMutating: false
        ), "A queued invalidation should refresh when the current operation finishes")
        expect(DealDeliverableAccessPolicy.deniesAccess(code: "42501") &&
            DealDeliverableAccessPolicy.deniesAccess(code: "28000"),
            "Access denial must clear private deliverables")
        expect(!DealDeliverableAccessPolicy.deniesAccess(code: "40001") &&
            !DealDeliverableAccessPolicy.deniesAccess(code: nil),
            "A version conflict or temporary read failure is not an access denial")

        let dealID = UUID()
        let deliverableID = UUID()
        let userID = UUID()
        let otherUserID = UUID()
        let requestID = UUID()

        expect(DealDeliverableAccessPolicy.ownerForRoute(userID, expected: userID) == userID,
            "An alert opens only for the account that received it")
        for replacement in [otherUserID, nil] as [UUID?] {
            let routedOwner = DealDeliverableAccessPolicy.ownerForRoute(replacement, expected: userID)
            expect(routedOwner == nil, "An alert must reject a replacement account or sign-out")
            expect(!DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
                operationGeneration: 4, currentGeneration: 4,
                operationDealID: dealID, currentDealID: dealID,
                operationUserID: userID, currentUserID: userID, currentSessionUserID: routedOwner
            ), "Even a matching pending request cannot apply after the alert loses its owner")
            expect(!DealDeliverableMutationOwnerPolicy.mayDispatch(expectedUserID: userID, sessionUserID: routedOwner),
                "A pinned alert cannot dispatch a retry after the account changes")
        }
        expect(DealDeliverableAccessPolicy.ownerForRoute(otherUserID, expected: nil) == otherUserID &&
            DealDeliverableAccessPolicy.ownerForRoute(userID, expected: nil) == userID &&
            DealDeliverableAccessPolicy.ownerForRoute(nil, expected: nil) == nil,
            "The direct route continues to follow the current signed-in account")

        let savedAttempt = ClearTestAttempt(
            version: 2, payload: "https://example.test/submission-v2", requestID: requestID
        )
        expect(DealDeliverableAttemptClearPolicy.mayDelete(
            saved: savedAttempt, matching: savedAttempt
        ), "An exact confirmed Creator submission or Brand review may clear its own attempt")
        expect(!DealDeliverableAttemptClearPolicy.mayDelete(
            saved: ClearTestAttempt(
                version: 3, payload: "https://example.test/submission-v3", requestID: UUID()
            ), matching: savedAttempt
        ), "A stale result cannot delete a newer deliverable version attempt")
        expect(!DealDeliverableAttemptClearPolicy.mayDelete(
            saved: ClearTestAttempt(
                version: 2, payload: "https://example.test/changed-payload", requestID: UUID()
            ), matching: savedAttempt
        ), "A stale result cannot delete a replacement payload or request ID")
        expect(!DealDeliverableAttemptClearPolicy.mayDelete(
            saved: nil, matching: savedAttempt
        ), "A missing saved attempt is not eligible for deletion")

        expect(DealDeliverableMutationOwnerPolicy.mayDispatch(
            expectedUserID: userID, sessionUserID: userID
        ), "A deliverable action can dispatch for the Creator or Brand that initiated it")
        expect(!DealDeliverableMutationOwnerPolicy.mayDispatch(
            expectedUserID: userID, sessionUserID: otherUserID
        ), "A deliverable action must stop if a different account is signed in")
        expect(!DealDeliverableMutationOwnerPolicy.mayDispatch(
            expectedUserID: userID, sessionUserID: nil
        ), "A deliverable action must stop after sign-out")

        let draftScope = DealDeliverableDraftPolicy.scope(
            userID: userID, dealID: dealID, deliverableID: deliverableID
        )
        expect(!draftScope.isEmpty, "A deliverable draft gets a stable device-only scope")
        expect(draftScope != DealDeliverableDraftPolicy.scope(
            userID: otherUserID, dealID: dealID, deliverableID: deliverableID
        ), "Device draft keys are isolated by signed-in owner")
        expect(draftScope != DealDeliverableDraftPolicy.scope(
            userID: userID, dealID: dealID, deliverableID: UUID()
        ), "Each deliverable draft has its own storage scope")
        expect(DealDeliverableDraftPolicy.contextKey(userID: userID, dealID: dealID) !=
            DealDeliverableDraftPolicy.contextKey(userID: otherUserID, dealID: dealID),
            "Draft contexts are isolated by signed-in owner")
        expect(DealDeliverableDraftPolicy.shouldRestore(
            isCreator: true, contextChanged: true
        ), "Creator drafts restore when entering a new deal context")
        expect(!DealDeliverableDraftPolicy.shouldRestore(
            isCreator: true, contextChanged: false
        ), "Refreshing the same context keeps in-memory edits")
        expect(!DealDeliverableDraftPolicy.shouldRestore(
            isCreator: false, contextChanged: true
        ), "Brand review views never load Creator link drafts")
        let sentLink = "https://example.test/work/original"
        let newerDraft = "https://example.test/work/new-draft"
        let otherDraft = "https://example.test/work/other-item"
        let otherDeliverableID = UUID()
        let pendingDraftAttempt = DealDeliverableSubmissionAttempt(
            dealID: dealID, deliverableID: deliverableID, expectedVersion: 0,
            requestID: UUID(), url: sentLink
        )
        expect(DealDeliverableDraftPolicy.displayedLink(
            draft: newerDraft, deliverableID: deliverableID, pending: pendingDraftAttempt
        ) == sentLink, "The retry field presents the immutable submitted link")
        expect(DealDeliverableDraftPolicy.displayedLink(
            draft: otherDraft, deliverableID: otherDeliverableID, pending: pendingDraftAttempt
        ) == otherDraft, "A pending submission leaves another deliverable's draft visible")
        expect(DealDeliverableDraftPolicy.displayedLink(
            draft: newerDraft, deliverableID: deliverableID, pending: nil
        ) == newerDraft, "The newer draft becomes visible again after the original attempt resolves")
        expect(DealDeliverableDraftPolicy.matchesSubmittedLink("  \(sentLink)\n", submittedURL: sentLink),
            "A saved draft with surrounding whitespace matches its submitted URL")
        expect(!DealDeliverableDraftPolicy.matchesSubmittedLink(newerDraft, submittedURL: sentLink),
            "Confirmation must preserve a different saved link for the same deliverable")
        expect(!DealDeliverableDraftPolicy.matchesSubmittedLink(nil, submittedURL: sentLink),
            "An absent draft requires no deletion")
        expect(DealDeliverableDraftPolicy.shouldPersist(
            isCreator: true, contextLoaded: true,
            hasPendingSubmission: false, isBusy: false
        ), "An editable Creator draft can be persisted")
        expect(!DealDeliverableDraftPolicy.shouldPersist(
            isCreator: true, contextLoaded: true,
            hasPendingSubmission: true, isBusy: false
        ), "An uncertain submission cannot overwrite its immutable retry")
        expect(!DealDeliverableDraftPolicy.shouldPersist(
            isCreator: true, contextLoaded: false,
            hasPendingSubmission: false, isBusy: false
        ), "Drafts are not persisted before their owner/deal context is verified")
        expect(DealDeliverableDraftPolicy.isValid(String(repeating: "x", count: 4_000)),
            "Device drafts accept the established 4,000-character cap")
        expect(!DealDeliverableDraftPolicy.isValid(String(repeating: "x", count: 4_001)),
            "Device drafts reject overlong input")

    expect(
        DealDeliverableWorkflowPolicy.normalizedHTTPSLink("  https://example.com/work  ")
            == "https://example.com/work",
        "HTTPS links should normalize surrounding whitespace"
    )
    expect(DealDeliverableWorkflowPolicy.normalizedHTTPSLink("http://example.com/work") == nil,
           "HTTP links must be rejected")
    expect(DealDeliverableWorkflowPolicy.normalizedHTTPSLink("https://user:pass@example.com/work") == nil,
           "Credential-bearing links must be rejected")
    expect(DealDeliverableWorkflowPolicy.normalizedHTTPSLink("https:///missing-host") == nil,
           "Links without a host must be rejected")
    
    let submission = DealDeliverableSubmissionAttempt(
        dealID: dealID, deliverableID: deliverableID, expectedVersion: 0,
        requestID: requestID, url: "https://example.com/work"
    )
    expect(DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(submission),
           "A version-zero HTTPS submission should be valid")
    let overflowingSubmission = DealDeliverableSubmissionAttempt(
        dealID: dealID, deliverableID: deliverableID, expectedVersion: Int(Int32.max),
        requestID: requestID, url: "https://example.com/work"
    )
    expect(!DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(overflowingSubmission),
           "A submission that cannot advance the Int32 version must be rejected")
    
    let savedSubmission = DealDeliverableSubmission(
        version: 1, url: submission.url, request_id: requestID,
        submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: true
    )
    expect(DealDeliverableWorkflowPolicy.currentSubmissionMatchesSnapshot(
        version: 1, url: submission.url, requestID: requestID,
        submittedAt: "2026-10-17T08:00:00-04:00", submittedByMe: true,
        history: [savedSubmission]
    ), "The current projection should match the same historical submission across time zones")
    expect(!DealDeliverableWorkflowPolicy.currentSubmissionMatchesSnapshot(
        version: 1, url: submission.url, requestID: requestID,
        submittedAt: "2026-10-17T12:00:00Z", submittedByMe: false,
        history: [savedSubmission]
    ), "The current actor flag must match the historical submitter")
    expect(!DealDeliverableWorkflowPolicy.currentSubmissionMatchesSnapshot(
        version: 1, url: submission.url, requestID: requestID,
        submittedAt: "2026-10-17T12:00:01Z", submittedByMe: true,
        history: [savedSubmission]
    ), "The current timestamp must match the historical submission timestamp")
    expect(!DealDeliverableWorkflowPolicy.currentSubmissionMatchesSnapshot(
        version: 0, url: nil, requestID: nil, submittedAt: nil,
        submittedByMe: true, history: []
    ), "An unsubmitted deliverable cannot claim a current submitter")
    expect(DealDeliverableWorkflowPolicy.submissionIsConfirmed(submission, in: [savedSubmission]),
           "Confirmation must match the next version, request key, link, and actor")
    expect(!DealDeliverableWorkflowPolicy.submissionIsConfirmed(submission, in: []),
           "A lagging history snapshot must keep the saved retry recoverable")
    expect(!DealDeliverableWorkflowPolicy.submissionIsConfirmed(submission, in: [
        DealDeliverableSubmission(
            version: 1, url: "https://example.com/other", request_id: requestID,
            submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: true
        )
    ]), "A different link must not confirm a saved submission")
    expect(!DealDeliverableWorkflowPolicy.submissionIsConfirmed(submission, in: [
        DealDeliverableSubmission(
            version: 1, url: submission.url, request_id: UUID(),
            submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: true
        )
    ]), "Another idempotency key must not confirm a saved submission")
    expect(!DealDeliverableWorkflowPolicy.submissionIsConfirmed(submission, in: [
        DealDeliverableSubmission(
            version: 1, url: submission.url, request_id: requestID,
            submitted_at: "2026-10-17T12:00:00Z", submitted_by_me: false
        )
    ]), "Another actor’s matching link must not confirm this Creator submission")
    
    let revision = DealDeliverableReviewAttempt(
        dealID: dealID, deliverableID: deliverableID, expectedVersion: 1,
        requestID: requestID, action: .revision, feedback: "Fix pacing"
    )
    expect(DealDeliverableWorkflowPolicy.isValidReviewAttempt(revision),
           "A concise revision request should be valid")
    expect(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(DealDeliverableReviewAttempt(
        dealID: dealID, deliverableID: deliverableID, expectedVersion: 1,
        requestID: requestID, action: .revision, feedback: "  Fix pacing  "
    )), "Revision feedback must be trimmed before it is saved")
    expect(!DealDeliverableWorkflowPolicy.isValidReviewAttempt(DealDeliverableReviewAttempt(
        dealID: dealID, deliverableID: deliverableID, expectedVersion: 1,
        requestID: requestID, action: .approve, feedback: "unexpected"
    )), "Approval attempts cannot carry revision feedback")
    
    let revisionEvent = DealDeliverableReviewEvent(
        version: 1, event: "revision_requested", request_id: revision.requestID,
        feedback: revision.feedback,
        occurred_at: "2026-10-17T12:00:00Z", by_me: true
    )
    expect(DealDeliverableWorkflowPolicy.reviewIsConfirmed(revision, in: [revisionEvent]),
           "Review confirmation must match request ID, version, action, feedback, and actor")
    expect(!DealDeliverableWorkflowPolicy.reviewIsConfirmed(revision, in: [
        DealDeliverableReviewEvent(
            version: 1, event: "revision_requested", request_id: revision.requestID,
            feedback: revision.feedback,
            occurred_at: "2026-10-17T12:00:00Z", by_me: false
        )
    ]), "Another actor's review must not confirm this review attempt")
    
    expect(DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
        operationGeneration: 4, currentGeneration: 4,
        operationDealID: dealID, currentDealID: dealID,
        operationUserID: userID, currentUserID: userID,
        currentSessionUserID: userID
    ), "A response from the active deal and actor should apply")
    expect(!DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
        operationGeneration: 4, currentGeneration: 5,
        operationDealID: dealID, currentDealID: dealID,
        operationUserID: userID, currentUserID: userID,
        currentSessionUserID: userID
    ), "A response from an invalidated screen generation must be ignored")
    expect(!DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
        operationGeneration: 4, currentGeneration: 4,
        operationDealID: dealID, currentDealID: UUID(),
        operationUserID: userID, currentUserID: userID,
        currentSessionUserID: userID
    ), "A response for another deal must be ignored")
    expect(!DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
        operationGeneration: 4, currentGeneration: 4,
        operationDealID: dealID, currentDealID: dealID,
        operationUserID: userID, currentUserID: UUID(),
        currentSessionUserID: userID
    ), "A response for another signed-in actor must be ignored")

    expect(!DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
        operationGeneration: 4, currentGeneration: 4,
        operationDealID: dealID, currentDealID: dealID,
        operationUserID: userID, currentUserID: userID,
        currentSessionUserID: otherUserID
    ), "A response must be ignored as soon as the authenticated session changes")
    expect(!DealDeliverableWorkflowPolicy.responseBelongsToCurrentContext(
        operationGeneration: 4, currentGeneration: 4,
        operationDealID: dealID, currentDealID: dealID,
        operationUserID: userID, currentUserID: userID,
        currentSessionUserID: nil
    ), "A signed-out session must not receive a prior account's response")
    
            print("Deal deliverable policy and stale-context checks passed.")
    }

    private static func signedInstallmentAssignments() {
        let dealID = UUID(), firstItem = UUID(), secondItem = UUID()
        let itemIDs: Set<UUID> = [firstItem, secondItem]
        func installment(
            _ sequence: Int, _ due: String, _ items: [UUID], deal: UUID? = nil, version: Int = 3
        ) -> DealDeliverableInstallment {
            DealDeliverableInstallment(
                deal_id: deal ?? dealID, contract_version: version, installment_sequence: sequence,
                installment_count: 2, due_on: due, deliverable_ids: items
            )
        }
        let first = installment(1, "2026-12-09", [firstItem])
        let final = installment(2, "2026-12-16", [firstItem, secondItem])
        let assignments = try? DealDeliverableInstallment.assignments([first, final], for: dealID, deliverableIDs: itemIDs)
        expect(assignments?[firstItem]?.map(\.id) == [1, 2] && assignments?[secondItem]?.map(\.id) == [2],
               "A deliverable can retain several signed installments without crossing assignments")

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeZone = .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let signedDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9))!
        expect(first.dateLabel == formatter.string(from: signedDay), "The signed calendar date must survive a UTC offset")

        let invalidSchedules = [
            [final, first],
            [first, installment(2, "2026-12-16", [secondItem], deal: UUID())],
            [first, installment(2, "2026-12-16", [secondItem], version: 4)],
            [first, installment(2, "2026-02-31", [secondItem])],
            [first, installment(2, "2026-12-16", [UUID()])],
            [first, installment(2, "2026-12-16", [firstItem])],
        ]
        for rows in invalidSchedules {
            expect((try? DealDeliverableInstallment.assignments(rows, for: dealID, deliverableIDs: itemIDs)) == nil,
                   "An invalid or cross-deal signed schedule must be rejected in full")
        }
    }

    private static func releaseAndPreviewAvailability() {
        var info: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://\(SupabaseBackendHostPolicy.productionProjectHost)",
            NativeWorkspaceAvailability.releaseFlag: "YES",
            NativeCampaignMarketplace.releaseFlag: "YES",
            "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW": "YES",
            "COSIGN_ENABLE_CREATOR_DEALS_PREVIEW": "YES",
            "COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW": "YES",
            "COSIGN_ENABLE_BRAND_INBOX_PREVIEW": "YES",
        ]
        func allows(_ surface: NativeDealDeliverables.Surface, configured: Bool = true) -> Bool {
            NativeDealDeliverables.isEnabled(surface, info: info, backendConfigured: configured)
        }
        expect(!allows(.creator) && !allows(.brand), "Preview settings cannot enable Release deliverables")
        info[NativeDealDeliverables.releaseFlag] = "YES"
        expect(allows(.creator) && allows(.brand), "Release deliverables work without a chat or payment opt-in")
        expect(!allows(.creator, configured: false) && !allows(.brand, configured: false),
               "Release deliverables require a configured backend")
        info[NativeCampaignMarketplace.releaseFlag] = "NO"
        expect(!allows(.creator) && !allows(.brand), "Release deliverables require marketplace access")
        info[NativeCampaignMarketplace.releaseFlag] = "YES"
        info["COSIGN_SUPABASE_URL"] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        expect(!allows(.creator) && !allows(.brand), "Release deliverables reject a Staging URL")

        info["COSIGN_BACKEND_ENVIRONMENT"] = "staging"
        expect(allows(.creator) && allows(.brand), "Staging retains both existing Preview paths")
        info["COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW"] = "NO"
        expect(!allows(.creator) && allows(.brand), "Brand review is independent of the Creator workroom")
        info["COSIGN_ENABLE_BRAND_INBOX_PREVIEW"] = "NO"
        expect(!allows(.creator) && !allows(.brand), "Preview still requires each role's own entry flag")
        info["COSIGN_BACKEND_ENVIRONMENT"] = "unknown"
        expect(!allows(.creator) && !allows(.brand), "Deliverables reject unknown environments")
    }
}
