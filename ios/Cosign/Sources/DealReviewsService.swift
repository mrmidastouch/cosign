import Foundation
import Supabase

struct DealReviewSnapshot: Decodable, Equatable, Sendable {
    let review_available: Bool
    let review_submitted: Bool
    let review_published: Bool
    let my_rating: Int?
    let counterpart_rating: Int?
    let review_window_closes_at: String?

    var isValid: Bool {
        (my_rating.map { (1...5).contains($0) } ?? true) &&
            (counterpart_rating.map { (1...5).contains($0) } ?? true) &&
            (!review_available || (
                review_window_closes_at != nil && !review_submitted && !review_published
            )) &&
            (review_submitted == (my_rating != nil)) &&
            (!review_published || my_rating != nil || counterpart_rating != nil)
    }
}

struct DealReviewSubmissionParameters: Encodable, Sendable {
    let p_deal_id: UUID
    let p_rating: Int16
    let p_request_id: UUID
}

enum DealReviewsServiceError: LocalizedError, Equatable {
    case ownerChanged
    case invalidSnapshot
    case unavailable

    var errorDescription: String? {
        switch self {
        case .ownerChanged:
            "The signed-in account changed. Reload the deal before submitting a review."
        case .invalidSnapshot:
            "The review status could not be confirmed. Refresh the deal."
        case .unavailable:
            "This review window is unavailable. Refresh the deal and try again."
        }
    }
}

enum DealReviewsService {
    static func load(dealID: UUID, expectedOwnerID: UUID) async throws -> DealReviewSnapshot? {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw DealReviewsServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw DealReviewsServiceError.ownerChanged
        }
        let rows: [DealReviewSnapshot] = try await requestClient
            .rpc("get_my_deal_review_state", params: DealReviewIDParameters(p_deal_id: dealID))
            .execute()
            .value
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw DealReviewsServiceError.ownerChanged
        }
        guard rows.count == 1, rows[0].isValid else {
            throw DealReviewsServiceError.invalidSnapshot
        }
        let snapshot = rows[0]
        return snapshot.review_window_closes_at == nil ? nil : snapshot
    }

    static func submit(
        dealID: UUID,
        rating: Int,
        requestID: UUID,
        expectedOwnerID: UUID
    ) async throws {
        guard (1...5).contains(rating) else {
            throw DealReviewsServiceError.invalidSnapshot
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw DealReviewsServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw DealReviewsServiceError.ownerChanged
        }
        try await requestClient
            .rpc("submit_my_deal_review", params: DealReviewSubmissionParameters(
                p_deal_id: dealID,
                p_rating: Int16(rating),
                p_request_id: requestID
            ))
            .execute()
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw DealReviewsServiceError.ownerChanged
        }
    }
}

private struct DealReviewIDParameters: Encodable, Sendable {
    let p_deal_id: UUID
}
