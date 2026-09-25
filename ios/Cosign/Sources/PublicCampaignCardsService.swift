import Foundation
import Supabase

struct PublicCampaignCard: Decodable {
    let campaign_id: UUID
    let published_version: Int
    let published_at: String
    let campaign_type: CosignCampaignType
    let application_intake: CosignApplicationIntake
    let applications_close_at: String?
    let title: String?
    let deliverables_summary: String?
    let flat_pay_minor: Int?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let brand_profile_id: UUID
    let brand_handle: String
    let brand_display_name: String
    let brand_avatar_path: String?
    let shop_image_path: String?
}

struct PublicCampaignCursor {
    let publishedAt: String
    let campaignID: UUID
}

struct PublicCampaignPage {
    let cards: [PublicCampaignCard]
    let nextCursor: PublicCampaignCursor?
}

enum PublicCampaignCardsError: Error {
    case invalidQuery
}

private struct PublicCampaignCardParameters: Encodable {
    let p_kind: CosignCampaignType?
    let p_search: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Prepared for local migration seventeen. The RPC is deliberately not invoked
// by an app screen until the migration and real campaign publication are live.
enum PublicCampaignCardsService {
    static func list(
        kind: CosignCampaignType? = nil,
        search: String? = nil,
        before: PublicCampaignCursor? = nil,
        limit: Int = 20
    ) async throws -> PublicCampaignPage {
        let trimmedSearch = search?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...50).contains(limit),
              (trimmedSearch?.count ?? 0) <= 80 else {
            throw PublicCampaignCardsError.invalidQuery
        }
        let cards: [PublicCampaignCard] = try await CosignBackend.publicClient
            .rpc("list_public_campaign_cards", params: PublicCampaignCardParameters(
                p_kind: kind,
                p_search: trimmedSearch?.isEmpty == true ? nil : trimmedSearch,
                p_before_at: before?.publishedAt,
                p_before_id: before?.campaignID,
                p_limit: limit
            ))
            .execute()
            .value
        let nextCursor = cards.count == limit ? cards.last.map {
            PublicCampaignCursor(
                publishedAt: $0.published_at,
                campaignID: $0.campaign_id
            )
        } : nil
        return PublicCampaignPage(cards: cards, nextCursor: nextCursor)
    }
}
