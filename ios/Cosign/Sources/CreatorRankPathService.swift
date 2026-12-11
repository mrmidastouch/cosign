import Foundation
import Supabase

struct CreatorRankMilestone: Decodable, Identifiable {
    let rank_key: String
    let display_name: String
    let credits_required: Int
    let sort_order: Int
    let private_campaign_access: Bool

    var id: String { rank_key }

    var isValid: Bool {
        !rank_key.isEmpty
            && rank_key.range(of: "^[a-z][a-z0-9_]{0,39}$", options: .regularExpression) != nil
            && !display_name.isEmpty
            && display_name == display_name.trimmingCharacters(in: .whitespacesAndNewlines)
            && display_name.count <= 40
            && credits_required >= 0
            && sort_order > 0
    }
}

struct CreatorRankPathSnapshot: Decodable {
    let credits_balance: Int
    let private_campaign_access: Bool
    let rank_path: [CreatorRankMilestone]

    var isValid: Bool {
        guard credits_balance >= 0, rank_path.allSatisfy(\.isValid) else { return false }
        let keys = rank_path.map(\.rank_key)
        let thresholds = rank_path.map(\.credits_required)
        let orders = rank_path.map(\.sort_order)
        guard Set(keys).count == keys.count,
              Set(thresholds).count == thresholds.count,
              Set(orders).count == orders.count,
              zip(thresholds, thresholds.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else {
            return false
        }

        let current = rank_path.last { $0.credits_required <= credits_balance }
        return private_campaign_access == (current?.private_campaign_access ?? false)
    }
}

private struct EmptyCreatorRankPathParameters: Encodable {}

enum CreatorRankPathServiceError: LocalizedError {
    case mismatchedResult

    var errorDescription: String? {
        "Creator rank path returned an unexpected result."
    }
}

enum CreatorRankPathService {
    static func load(accessToken: String) async throws -> CreatorRankPathSnapshot {
        let client = try CosignBackend.client(accessToken: accessToken)
        let rows: [CreatorRankPathSnapshot] = try await client
            .rpc("get_my_creator_rank_path", params: EmptyCreatorRankPathParameters())
            .execute()
            .value
        guard rows.count == 1, let snapshot = rows.first, snapshot.isValid else {
            throw CreatorRankPathServiceError.mismatchedResult
        }
        return snapshot
    }
}
