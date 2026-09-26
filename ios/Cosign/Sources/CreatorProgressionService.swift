import Foundation
import Supabase

struct CreatorProgressionSnapshot: Decodable {
    let credits_balance: Int
    let rank_configured: Bool
    let current_rank_key: String?
    let current_rank_name: String?
    let current_rank_credits: Int?
    let next_rank_key: String?
    let next_rank_name: String?
    let next_rank_credits: Int?
    let credits_to_next_rank: Int?
    let milestones_completed: Int
    let milestones_total: Int
    let private_campaign_access: Bool

    var isValid: Bool {
        credits_balance >= 0
            && milestones_completed >= 0
            && milestones_total >= milestones_completed
            && (rank_configured
                || (current_rank_key == nil && current_rank_name == nil
                    && current_rank_credits == nil && next_rank_key == nil
                    && next_rank_name == nil && next_rank_credits == nil
                    && credits_to_next_rank == nil && !private_campaign_access))
    }
}

private struct EmptyCreatorProgressionParameters: Encodable {}

enum CreatorProgressionServiceError: LocalizedError {
    case mismatchedResult

    var errorDescription: String? {
        "Creator progression returned an unexpected result."
    }
}

enum CreatorProgressionService {
    static func load() async throws -> CreatorProgressionSnapshot? {
        let rows: [CreatorProgressionSnapshot] = try await CosignBackend.client
            .rpc("get_my_creator_progression", params: EmptyCreatorProgressionParameters())
            .execute()
            .value
        guard rows.count <= 1 else {
            throw CreatorProgressionServiceError.mismatchedResult
        }
        guard let snapshot = rows.first else { return nil }
        guard snapshot.isValid else {
            throw CreatorProgressionServiceError.mismatchedResult
        }
        return snapshot
    }
}
