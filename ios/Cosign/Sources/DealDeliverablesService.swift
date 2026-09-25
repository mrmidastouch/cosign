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

struct DealDeliverableSubmissionAttempt: Codable, Equatable, Sendable {
    let dealID: UUID
    let deliverableID: UUID
    let expectedVersion: Int
    let requestID: UUID
    let url: String
}

enum DealDeliverablesError: Error {
    case invalidInput
    case mismatchedResult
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

// Migration 41 is hosted. Keep deliverable entry behind its preview gate
// until real-account permissions and retry behavior are verified.
enum DealDeliverablesService {
    static func list(dealID: UUID) async throws -> [DealDeliverable] {
        let rows: [DealDeliverable] = try await CosignBackend.client
            .rpc("list_deal_deliverables", params: ListDealDeliverablesParameters(
                p_deal_id: dealID
            ))
            .execute()
            .value
        guard rows.count <= 50, rows.allSatisfy({ row in
            row.item_position > 0 && row.title.count <= 120 && !row.title.isEmpty &&
                (row.instructions?.count ?? 0) <= 2_000 &&
                row.current_version >= 0 && row.submission_history.count <= 100 &&
                row.review_history.count <= 200 && valid(row)
        }) else { throw DealDeliverablesError.mismatchedResult }
        return rows
    }

    static func submit(
        _ attempt: DealDeliverableSubmissionAttempt
    ) async throws -> DealDeliverableMutationResult {
        guard attempt.expectedVersion >= 0,
              normalizedHTTPSLink(attempt.url) == attempt.url else {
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
            advancesVersion: true
        )
    }

    static func beginReview(
        dealID: UUID, item: DealDeliverable, requestID: UUID
    ) async throws -> DealDeliverableMutationResult {
        try await mutate(
            "begin_deal_deliverable_review",
            params: DealDeliverableActionParameters(
                p_deal_id: dealID, p_deliverable_id: item.deliverable_id,
                p_expected_version: item.current_version, p_request_id: requestID
            ),
            deliverableID: item.deliverable_id,
            expectedVersion: item.current_version,
            expectedStates: [.inReview], advancesVersion: false
        )
    }

    static func requestRevision(
        dealID: UUID, item: DealDeliverable, requestID: UUID, feedback: String
    ) async throws -> DealDeliverableMutationResult {
        let value = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 2_000,
              let version = item.reviewed_version else {
            throw DealDeliverablesError.invalidInput
        }
        return try await mutate(
            "request_deal_deliverable_revision",
            params: RequestDeliverableRevisionParameters(
                p_deal_id: dealID, p_deliverable_id: item.deliverable_id,
                p_expected_version: version, p_request_id: requestID,
                p_feedback: value
            ),
            deliverableID: item.deliverable_id,
            expectedVersion: version,
            expectedStates: [.revisionRequested], advancesVersion: false
        )
    }

    static func approve(
        dealID: UUID, item: DealDeliverable, requestID: UUID
    ) async throws -> DealDeliverableMutationResult {
        guard let version = item.reviewed_version else {
            throw DealDeliverablesError.invalidInput
        }
        return try await mutate(
            "approve_deal_deliverable",
            params: DealDeliverableActionParameters(
                p_deal_id: dealID, p_deliverable_id: item.deliverable_id,
                p_expected_version: version, p_request_id: requestID
            ),
            deliverableID: item.deliverable_id,
            expectedVersion: version,
            expectedStates: [.approved], advancesVersion: false
        )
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

    static func dateLabel(_ value: String) -> String? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened)
    }

    private static func valid(_ item: DealDeliverable) -> Bool {
        let historyIsValid = item.submission_history.allSatisfy { submission in
            submission.version > 0 &&
                normalizedHTTPSLink(submission.url) == submission.url &&
                dateLabel(submission.submitted_at) != nil
        }
        let reviewsAreValid = item.review_history.allSatisfy { event in
            event.version > 0 &&
                ["review_started", "revision_requested", "approved"].contains(event.event) &&
                (event.feedback?.count ?? 0) <= 2_000 &&
                dateLabel(event.occurred_at) != nil
        }
        guard historyIsValid, reviewsAreValid,
              item.review_started_at.map({ dateLabel($0) != nil }) ?? true,
              item.current_submitted_at.map({ dateLabel($0) != nil }) ?? true,
              item.current_url.map({ normalizedHTTPSLink($0) == $0 }) ?? true,
              item.current_request_id != nil || item.current_version == 0 else {
            return false
        }
        return item.reviewed_version.map { $0 > 0 && $0 <= item.current_version } ?? true
    }

    private static func mutate<Parameters: Encodable>(
        _ function: String, params: Parameters,
        deliverableID: UUID, expectedVersion: Int,
        expectedStates: Set<DealDeliverableState>, advancesVersion: Bool
    ) async throws -> DealDeliverableMutationResult {
        let rows: [DealDeliverableMutationResult] = try await CosignBackend.client
            .rpc(function, params: params)
            .execute()
            .value
        guard rows.count == 1, let result = rows.first,
              result.deliverable_id == deliverableID,
              expectedStates.contains(result.state),
              result.current_version == expectedVersion + (advancesVersion ? 1 : 0) else {
            throw DealDeliverablesError.mismatchedResult
        }
        return result
    }
}
