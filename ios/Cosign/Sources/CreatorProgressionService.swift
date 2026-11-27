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
        guard credits_balance >= 0,
              milestones_completed >= 0,
              milestones_total >= milestones_completed else { return false }

        let currentRankEmpty = current_rank_key == nil && current_rank_name == nil
            && current_rank_credits == nil
        let currentRankComplete = current_rank_key != nil && current_rank_name != nil
            && current_rank_credits != nil
        let nextRankEmpty = next_rank_key == nil && next_rank_name == nil
            && next_rank_credits == nil
        let nextRankComplete = next_rank_key != nil && next_rank_name != nil
            && next_rank_credits != nil

        guard (currentRankEmpty || currentRankComplete),
              (nextRankEmpty || nextRankComplete) else { return false }

        if !rank_configured {
            return milestones_total == 0 && milestones_completed == 0
                && currentRankEmpty && nextRankEmpty
                && credits_to_next_rank == nil && !private_campaign_access
        }

        guard !(currentRankEmpty && nextRankEmpty),
              milestones_total > 0 || (current_rank_credits == 0 && nextRankEmpty),
              !private_campaign_access || !currentRankEmpty else { return false }
        if let current_rank_credits, current_rank_credits > credits_balance {
            return false
        }
        if let next_rank_credits {
            guard next_rank_credits > credits_balance,
                  credits_to_next_rank == next_rank_credits - credits_balance else {
                return false
            }
            if let current_rank_credits, next_rank_credits <= current_rank_credits {
                return false
            }
        } else if credits_to_next_rank != nil {
            return false
        }
        return true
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
