import Foundation
import Supabase

enum DealDeliverableActorRole: String, Sendable {
    case creator
    case brand
}

enum DealDeliverableState: String, Decodable, Hashable, Sendable {
    case notStarted = "not_started"
    case submitted
    case replacedPreReview = "replaced_pre_review"
    case inReview = "in_review"
    case revisionRequested = "revision_requested"
    case resubmitted
    case approved
}

enum DealDeliverablePresentationPolicy {
    static func instructionsExpanded(isNext: Bool, userChoice: Bool?) -> Bool {
        userChoice ?? isNext
    }

    static func creatorProgressSummary(
        approvedCount: Int,
        totalCount: Int,
        withBrandReviewCount: Int,
        hasNextAction: Bool
    ) -> String {
        guard totalCount > 0 else { return "No deliverables" }
        if approvedCount >= totalCount { return "All deliverables approved" }
        if !hasNextAction, withBrandReviewCount > 0 {
            return "\(withBrandReviewCount) with the Brand for review"
        }
        return "\(max(0, approvedCount)) of \(totalCount) approved"
    }
}

struct DealDeliverableSubmission: Decodable, Identifiable, Sendable {
    let version: Int
    let url: String
    let request_id: UUID
    let submitted_at: String
    let submitted_by_me: Bool

    var id: Int { version }
}

struct DealDeliverableReviewEvent: Decodable, Identifiable, Sendable {
    let version: Int
    let event: String
    let request_id: UUID
    let feedback: String?
    let occurred_at: String
    let by_me: Bool

    var id: String { "\(version)-\(event)" }
}

struct DealDeliverable: Decodable, Identifiable, Sendable {
    let deliverable_id: UUID
    let campaign_item_id: UUID
    let item_position: Int
    let title: String
    let instructions: String?
    let state: DealDeliverableState
    let current_version: Int
    let workflow_open: Bool
    let reviewed_version: Int?
    let review_started_at: String?
    let current_url: String?
    let current_request_id: UUID?
    let current_submitted_at: String?
    let current_submitted_by_me: Bool
    let submission_history: [DealDeliverableSubmission]
    let review_history: [DealDeliverableReviewEvent]

    var id: UUID { deliverable_id }
}

extension CreatorDeliverableNoticeTarget {
    func review(in items: [DealDeliverable], dealID expectedDealID: UUID) -> DealDeliverableReviewEvent? {
        let reviewEvent: String
        switch event {
        case .revisionRequested: reviewEvent = "revision_requested"
        case .deliverableApproved: reviewEvent = "approved"
        default: return nil
        }
        guard dealID == expectedDealID else { return nil }
        let targets = items.filter { $0.deliverable_id == deliverableID }
        guard targets.count == 1, let item = targets.first else { return nil }
        let matches = item.review_history.filter { $0.request_id == requestID }
        guard matches.count == 1, let match = matches.first,
              match.event == reviewEvent, !match.by_me else { return nil }
        return match
    }
}

struct DealDeliverableTitle: Decodable, Identifiable, Sendable {
    let deliverable_id: UUID
    let item_position: Int
    let title: String
    let state: DealDeliverableState
    let current_version: Int

    var id: UUID { deliverable_id }
}

struct DealDeliverableInstallment: Decodable, Identifiable, Sendable {
    let deal_id: UUID
    let contract_version: Int
    let installment_sequence: Int
    let installment_count: Int
    let due_on: String
    let deliverable_ids: [UUID]

    var id: Int { installment_sequence }

    var dateLabel: String {
        guard let date = BrandContractInstallmentPlanRules.parseDate(due_on, timeZone: .gmt) else { return due_on }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeZone = .gmt
        return formatter.string(from: date)
    }

    static func assignments(
        _ rows: [Self], for dealID: UUID, deliverableIDs: Set<UUID>
    ) throws -> [UUID: [Self]] {
        guard let first = rows.first else { return [:] }
        guard (2...52).contains(rows.count), first.contract_version > 0,
              rows.enumerated().allSatisfy({ offset, row in
                  let ids = Set(row.deliverable_ids)
                  return row.deal_id == dealID && row.contract_version == first.contract_version
                      && row.installment_sequence == offset + 1 && row.installment_count == rows.count
                      && BrandContractInstallmentPlanRules.parseDate(row.due_on, timeZone: .gmt) != nil
                      && !ids.isEmpty && ids.count == row.deliverable_ids.count
                      && ids.isSubset(of: deliverableIDs)
              }),
              zip(rows, rows.dropFirst()).allSatisfy({ $0.0.due_on < $0.1.due_on }),
              Set(rows.flatMap(\.deliverable_ids)) == deliverableIDs else {
            throw DealDeliverablesError.mismatchedResult
        }

        var assignments: [UUID: [Self]] = [:]
        for row in rows {
            for deliverableID in row.deliverable_ids {
                assignments[deliverableID, default: []].append(row)
            }
        }
        return assignments
    }
}

struct DealDeliverableSubmissionAttempt: Codable, Equatable, Sendable {
    let dealID: UUID
    let deliverableID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let url: String
}

enum DealDeliverablesError: Error, Equatable {
    case invalidInput
    case mismatchedResult
    case ownerChanged
}

enum DealDeliverableMutationOwnerPolicy {
    static func mayDispatch(expectedUserID: UUID, sessionUserID: UUID?) -> Bool {
        expectedUserID == sessionUserID
    }
}

enum DealDeliverableWorkflowPolicy {
    /// Server authorization is authoritative. When a route also has the
    /// current deal stage, require the signed-and-started stage before showing
    /// new creator submissions or Brand review actions. Nil preserves the
    /// server gate on routes that do not carry a workspace snapshot.
    static func canStartWorkflowAction(
        serverAllowsWorkflow: Bool,
        dealStageRawValue: String?
    ) -> Bool {
        serverAllowsWorkflow && (dealStageRawValue == nil || dealStageRawValue == "in_progress")
    }

    static func responseBelongsToCurrentContext(
        operationGeneration: Int,
        currentGeneration: Int,
        operationDealID: UUID,
        currentDealID: UUID,
        operationUserID: UUID,
        currentUserID: UUID?,
        currentSessionUserID: UUID?
    ) -> Bool {
        operationGeneration == currentGeneration &&
            operationDealID == currentDealID &&
            operationUserID == currentUserID &&
            operationUserID == currentSessionUserID
    }

    static func normalizedHTTPSLink(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12, trimmed.count <= 2_048,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url.absoluteString.count <= 2_048 ? url.absoluteString : nil
    }

    static func isValidSubmissionAttempt(
        _ attempt: DealDeliverableSubmissionAttempt
    ) -> Bool {
        attempt.expectedVersion >= 0 &&
            attempt.expectedVersion < Int(Int32.max) &&
            normalizedHTTPSLink(attempt.url) == attempt.url
    }

    static func isValidReviewAttempt(
        _ attempt: DealDeliverableReviewAttempt
    ) -> Bool {
        guard attempt.expectedVersion > 0,
              attempt.expectedVersion <= Int(Int32.max) else { return false }
        switch attempt.action {
        case .begin, .approve:
            return attempt.feedback == nil
        case .revision:
            guard let feedback = attempt.feedback else { return false }
            let trimmed = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed == feedback &&
                feedback.unicodeScalars.count <= 2_000
        }
    }

    static func submissionIsConfirmed(
        _ attempt: DealDeliverableSubmissionAttempt,
        in submissions: [DealDeliverableSubmission]
    ) -> Bool {
        guard isValidSubmissionAttempt(attempt) else { return false }
        let submittedVersion = attempt.expectedVersion + 1
        return submissions.contains {
            $0.submitted_by_me && $0.version == submittedVersion &&
                $0.request_id == attempt.requestID && $0.url == attempt.url
        }
    }

    static func currentSubmissionMatchesSnapshot(
        version: Int,
        url: String?,
        requestID: UUID?,
        submittedAt: String?,
        submittedByMe: Bool,
        history: [DealDeliverableSubmission]
    ) -> Bool {
        guard version >= 0 else { return false }
        if version == 0 {
            return url == nil && requestID == nil && submittedAt == nil &&
                !submittedByMe && history.isEmpty
        }
        guard let current = history.first(where: { $0.version == version }),
              current.url == url, current.request_id == requestID,
              current.submitted_by_me == submittedByMe,
              let currentDate = parsedSubmissionDate(submittedAt),
              let historyDate = parsedSubmissionDate(current.submitted_at) else {
            return false
        }
        return abs(currentDate.timeIntervalSince(historyDate)) <= 0.000_001
    }

    private static func parsedSubmissionDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    static func reviewIsConfirmed(
        _ attempt: DealDeliverableReviewAttempt,
        in events: [DealDeliverableReviewEvent]
    ) -> Bool {
        guard isValidReviewAttempt(attempt) else { return false }
        let expectedEvent: String = switch attempt.action {
        case .begin: "review_started"
        case .revision: "revision_requested"
        case .approve: "approved"
        }
        return events.contains { event in
            event.version == attempt.expectedVersion &&
                event.event == expectedEvent && event.by_me &&
                event.request_id == attempt.requestID &&
                event.feedback == attempt.feedback
        }
    }
}

enum DealDeliverableDraftPolicy {
    static func contextKey(userID: UUID, dealID: UUID) -> String {
        "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
    }

    static func scope(userID: UUID, dealID: UUID, deliverableID: UUID) -> String {
        "deal-deliverable:\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased()):\(deliverableID.uuidString.lowercased())"
    }

    static func isValid(_ draft: String) -> Bool {
        draft.unicodeScalars.count <= 4_000
    }

    static func shouldRestore(isCreator: Bool, contextChanged: Bool) -> Bool {
        isCreator && contextChanged
    }

    static func displayedLink(
        draft: String?, deliverableID: UUID, pending: DealDeliverableSubmissionAttempt?
    ) -> String {
        if let pending, pending.deliverableID == deliverableID { return pending.url }
        return draft ?? ""
    }

    static func matchesSubmittedLink(_ draft: String?, submittedURL: String) -> Bool {
        guard let draft else { return false }
        return DealDeliverableWorkflowPolicy.normalizedHTTPSLink(draft) == submittedURL
    }

    static func shouldPersist(
        isCreator: Bool, contextLoaded: Bool, hasPendingSubmission: Bool, isBusy: Bool
    ) -> Bool {
        isCreator && contextLoaded && !hasPendingSubmission && !isBusy
    }
}

enum DealDeliverablesRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    // Let Supabase's socket retry rejoin before rebuilding a channel that
    // dropped after a successful subscription.
    static let realtimeReconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        isSceneActive && !isCancelled
    }

    static func shouldRecoverUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && shouldListen(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled
        )
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isMutating: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isLoading && !isMutating
    }
}

enum DealDeliverableAccessPolicy {
    static func ownerForRoute(_ current: UUID?, expected: UUID?) -> UUID? {
        expected == nil || expected == current ? current : nil
    }

    static func deniesAccess(code: String?) -> Bool {
        code == "42501" || code == "28000"
    }
}

private struct ListDealDeliverablesParameters: Encodable {
    let p_deal_id: UUID
}

private struct SubmitDealDeliverableParameters: Encodable {
    let p_deal_id: UUID
    let p_deliverable_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
    let p_url: String
}

private struct DealDeliverableActionParameters: Encodable {
    let p_deal_id: UUID
    let p_deliverable_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
}

private struct DealDeliverableReviewReceiptParameters: Encodable {
    let p_deal_id: UUID
    let p_deliverable_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
    let p_operation: String
    let p_feedback: String?
}

private struct RequestDeliverableRevisionParameters: Encodable {
    let p_deal_id: UUID
    let p_deliverable_id: UUID
    let p_expected_version: Int
    let p_request_id: UUID
    let p_feedback: String
}

struct DealDeliverableMutationResult: Decodable {
    let deliverable_id: UUID
    let state: DealDeliverableState
    let current_version: Int
}

// Reads and mutations use the role-checked, idempotent deal RPCs.
enum DealDeliverablesService {
    static func confirms(
        _ attempt: DealDeliverableSubmissionAttempt,
        in items: [DealDeliverable],
        acknowledgedMutation: Bool = false
    ) -> Bool {
        guard DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(attempt),
              let item = items.first(where: {
                  $0.deliverable_id == attempt.deliverableID
              }) else { return false }
        // A validated write acknowledgement still proves the exact attempt
        // when the authorized history only shows a newer replacement.
        return (acknowledgedMutation && item.current_version > attempt.expectedVersion + 1)
            || DealDeliverableWorkflowPolicy.submissionIsConfirmed(
                attempt, in: item.submission_history
            )
    }

    static func confirms(
        _ attempt: DealDeliverableReviewAttempt,
        in items: [DealDeliverable]
    ) -> Bool {
        guard let item = items.first(where: {
            $0.deliverable_id == attempt.deliverableID
        }) else { return false }
        return DealDeliverableWorkflowPolicy.reviewIsConfirmed(
            attempt, in: item.review_history
        )
    }

    static func hasSubmissionReceipt(
        _ attempt: DealDeliverableSubmissionAttempt, expectedUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> Bool {
        guard DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(attempt) else { return false }
        do {
            return try await execute(
                "has_my_deal_deliverable_submission_receipt",
                params: SubmitDealDeliverableParameters(
                    p_deal_id: attempt.dealID,
                    p_deliverable_id: attempt.deliverableID,
                    p_expected_version: attempt.expectedVersion,
                    p_request_id: attempt.requestID,
                    p_url: attempt.url
                ),
                expectedUserID: expectedUserID, expectedSession: expectedSession
            )
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return false
        }
    }

    static func hasReviewReceipt(
        _ attempt: DealDeliverableReviewAttempt, expectedUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> Bool {
        guard DealDeliverableWorkflowPolicy.isValidReviewAttempt(attempt) else { return false }
        do {
            return try await execute(
                "has_my_deal_deliverable_review_receipt",
                params: DealDeliverableReviewReceiptParameters(
                    p_deal_id: attempt.dealID, p_deliverable_id: attempt.deliverableID,
                    p_expected_version: attempt.expectedVersion, p_request_id: attempt.requestID,
                    p_operation: attempt.action.receiptOperation, p_feedback: attempt.feedback
                ),
                expectedUserID: expectedUserID, expectedSession: expectedSession
            )
        } catch let error as PostgrestError where error.code == "PGRST202" {
            // Older deployments still support the exact idempotent mutation.
            return false
        }
    }

    static func list(
        dealID: UUID, expectedUserID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [DealDeliverable] {
        let rows: [DealDeliverable] = try await execute(
            "list_deal_deliverables", params: ListDealDeliverablesParameters(p_deal_id: dealID),
            expectedUserID: expectedUserID, expectedSession: expectedSession
        )
        guard rows.count <= 50,
              Set(rows.map(\.deliverable_id)).count == rows.count,
              Set(rows.map(\.item_position)).count == rows.count,
              rows.allSatisfy({ row in
            row.item_position > 0 && row.title.unicodeScalars.count <= 120 && !row.title.isEmpty &&
                (row.instructions?.unicodeScalars.count ?? 0) <= 2_000 &&
                row.current_version >= 0 && row.current_version <= Int(Int32.max) &&
                row.submission_history.count <= 100 &&
                row.review_history.count <= 200 && valid(row)
        }) else { throw DealDeliverablesError.mismatchedResult }
        return rows
    }

    static func creatorInstallmentAssignments(
        dealID: UUID, expectedUserID: UUID, deliverableIDs: Set<UUID>,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> [UUID: [DealDeliverableInstallment]] {
        let rows: [DealDeliverableInstallment] = try await execute(
            "list_my_creator_deliverable_installments", params: ListDealDeliverablesParameters(p_deal_id: dealID),
            expectedUserID: expectedUserID, expectedSession: expectedSession
        )
        return try DealDeliverableInstallment.assignments(rows, for: dealID, deliverableIDs: deliverableIDs)
    }

    static func listTitles(
        dealID: UUID,
        expectedUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [DealDeliverableTitle] {
        let rows: [DealDeliverableTitle] = try await execute(
            "list_deal_deliverables", params: ListDealDeliverablesParameters(p_deal_id: dealID),
            expectedUserID: expectedUserID, expectedSession: expectedSession
        )
        guard rows.count <= 50,
              Set(rows.map(\.deliverable_id)).count == rows.count,
              Set(rows.map(\.item_position)).count == rows.count,
              rows.allSatisfy({ row in
                  row.item_position > 0 && !row.title.isEmpty
                      && row.title.unicodeScalars.count <= 120
                      && row.current_version >= 0 && row.current_version <= Int(Int32.max)
              }) else { throw DealDeliverablesError.mismatchedResult }
        return rows
    }

    static func submit(
        _ attempt: DealDeliverableSubmissionAttempt,
        expectedUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealDeliverableMutationResult {
        guard attempt.expectedVersion >= 0,
              DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(attempt) else {
            throw DealDeliverablesError.invalidInput
        }
        let expectedStates: Set<DealDeliverableState> = attempt.expectedVersion == 0
            ? [.submitted] : [.replacedPreReview, .resubmitted]
        return try await mutate(
            "submit_deal_deliverable_link",
            params: SubmitDealDeliverableParameters(
                p_deal_id: attempt.dealID,
                p_deliverable_id: attempt.deliverableID,
                p_expected_version: attempt.expectedVersion,
                p_request_id: attempt.requestID,
                p_url: attempt.url
            ),
            deliverableID: attempt.deliverableID,
            expectedVersion: attempt.expectedVersion,
            expectedStates: expectedStates,
            advancesVersion: true,
            expectedUserID: expectedUserID, expectedSession: expectedSession
        )
    }

    static func performReview(
        _ attempt: DealDeliverableReviewAttempt,
        expectedUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealDeliverableMutationResult {
        guard DealDeliverableWorkflowPolicy.isValidReviewAttempt(attempt) else {
            throw DealDeliverablesError.invalidInput
        }
        switch attempt.action {
        case .begin:
            return try await mutate(
                "begin_deal_deliverable_review",
                params: DealDeliverableActionParameters(
                    p_deal_id: attempt.dealID,
                    p_deliverable_id: attempt.deliverableID,
                    p_expected_version: attempt.expectedVersion,
                    p_request_id: attempt.requestID
                ),
                deliverableID: attempt.deliverableID,
                expectedVersion: attempt.expectedVersion,
                expectedStates: [.inReview], advancesVersion: false,
                expectedUserID: expectedUserID, expectedSession: expectedSession
            )
        case .revision:
            guard let feedback = attempt.feedback else {
                throw DealDeliverablesError.invalidInput
            }
            return try await mutate(
                "request_deal_deliverable_revision",
                params: RequestDeliverableRevisionParameters(
                    p_deal_id: attempt.dealID,
                    p_deliverable_id: attempt.deliverableID,
                    p_expected_version: attempt.expectedVersion,
                    p_request_id: attempt.requestID,
                    p_feedback: feedback
                ),
                deliverableID: attempt.deliverableID,
                expectedVersion: attempt.expectedVersion,
                expectedStates: [.revisionRequested], advancesVersion: false,
                expectedUserID: expectedUserID, expectedSession: expectedSession
            )
        case .approve:
            return try await mutate(
                "approve_deal_deliverable",
                params: DealDeliverableActionParameters(
                    p_deal_id: attempt.dealID,
                    p_deliverable_id: attempt.deliverableID,
                    p_expected_version: attempt.expectedVersion,
                    p_request_id: attempt.requestID
                ),
                deliverableID: attempt.deliverableID,
                expectedVersion: attempt.expectedVersion,
                expectedStates: [.approved], advancesVersion: false,
                expectedUserID: expectedUserID, expectedSession: expectedSession
            )
        }
    }

    static func normalizedHTTPSLink(_ value: String) -> String? {
        DealDeliverableWorkflowPolicy.normalizedHTTPSLink(value)
    }

    static func dateLabel(_ value: String) -> String? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened)
    }

    private static func valid(_ item: DealDeliverable) -> Bool {
        let submissionVersions = item.submission_history.map(\.version)
        let reviewEventIDs = item.review_history.map(\.id)
        let historyIsValid = item.submission_history.allSatisfy { submission in
            submission.version > 0 && submission.version <= item.current_version &&
                normalizedHTTPSLink(submission.url) == submission.url &&
                dateLabel(submission.submitted_at) != nil
        }
        let reviewsAreValid = item.review_history.allSatisfy { event in
            event.version > 0 && event.version <= item.current_version &&
                ["review_started", "revision_requested", "approved"].contains(event.event) &&
                (event.feedback?.unicodeScalars.count ?? 0) <= 2_000 &&
                (event.event == "revision_requested"
                 ? event.feedback.map {
                     !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                         $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
                 } == true
                 : event.feedback == nil) &&
                dateLabel(event.occurred_at) != nil
        }
        let currentSubmissionMatches =
            DealDeliverableWorkflowPolicy.currentSubmissionMatchesSnapshot(
                version: item.current_version,
                url: item.current_url,
                requestID: item.current_request_id,
                submittedAt: item.current_submitted_at,
                submittedByMe: item.current_submitted_by_me,
                history: item.submission_history
            )
        let stateMatchesSnapshot: Bool = switch item.state {
        case .notStarted:
            item.current_version == 0 && item.reviewed_version == nil &&
                item.review_started_at == nil
        case .submitted, .replacedPreReview:
            item.current_version > 0 && item.reviewed_version == nil &&
                item.review_started_at == nil
        case .inReview, .revisionRequested, .resubmitted, .approved:
            item.current_version > 0 && item.reviewed_version != nil &&
                item.review_started_at != nil
        }
        guard historyIsValid, reviewsAreValid,
              Set(submissionVersions).count == submissionVersions.count,
              Set(reviewEventIDs).count == reviewEventIDs.count,
              item.review_started_at.map({ dateLabel($0) != nil }) ?? true,
              item.current_submitted_at.map({ dateLabel($0) != nil }) ?? true,
              item.current_url.map({ normalizedHTTPSLink($0) == $0 }) ?? true,
              currentSubmissionMatches, stateMatchesSnapshot else {
            return false
        }
        return item.reviewed_version.map { $0 > 0 && $0 <= item.current_version } ?? true
    }

    private static func mutate<Parameters: Encodable>(
        _ function: String, params: Parameters,
        deliverableID: UUID, expectedVersion: Int,
        expectedStates: Set<DealDeliverableState>, advancesVersion: Bool,
        expectedUserID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealDeliverableMutationResult {
        guard expectedVersion >= 0,
              expectedVersion <= Int(Int32.max),
              !(advancesVersion && expectedVersion == Int(Int32.max)) else {
            throw DealDeliverablesError.invalidInput
        }
        let rows: [DealDeliverableMutationResult] = try await execute(
            function, params: params, expectedUserID: expectedUserID, expectedSession: expectedSession
        )
        guard rows.count == 1, let result = rows.first,
              result.deliverable_id == deliverableID,
              expectedStates.contains(result.state),
              result.current_version == expectedVersion + (advancesVersion ? 1 : 0) else {
            throw DealDeliverablesError.mismatchedResult
        }
        return result
    }

    private static func execute<Result: Decodable, Parameters: Encodable>(
        _ function: String, params: Parameters, expectedUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity?
    ) async throws -> Result {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        func verifySession() throws {
            let active = authClient.auth.currentSession
            guard session.user.id == expectedUserID, active?.user.id == expectedUserID else {
                throw DealDeliverablesError.ownerChanged
            }
            if let expectedSession {
                guard !Task.isCancelled, expectedSession.sessionID != nil,
                      EmailAuthService.recoveryIdentity(session) == expectedSession,
                      active.map(EmailAuthService.recoveryIdentity) == expectedSession else {
                    throw DealDeliverablesError.ownerChanged
                }
            }
        }
        try verifySession()
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        try verifySession()
        let result: Result
        do {
            result = try await requestClient.rpc(function, params: params).execute().value
        } catch {
            try verifySession()
            throw error
        }
        try verifySession()
        return result
    }
}
