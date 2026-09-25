import Foundation
import Supabase

enum CosignDealStage: String, Decodable {
    case acceptedOrOutreach = "accepted_or_outreach"
    case contractPending = "contract_pending"
    case signedPreStart = "signed_pre_start"
    case inProgress = "in_progress"
    case creatorMarkedComplete = "creator_marked_complete"
    case brandDispute = "brand_dispute"
    case approved
    case paymentDue = "payment_due"
    case paymentInProgress = "payment_in_progress"
    case completed
    case readOnlyArchive = "read_only_archive"
}

enum CosignDealOrigin: String, Decodable {
    case campaignApplication = "campaign_application"
    case brandOutreach = "brand_outreach"
}

struct CreatorDealCard: Decodable, Identifiable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let accepted_at: String
    let deal_stage: CosignDealStage
    let deal_origin: CosignDealOrigin
    let campaign_type: CosignCampaignType
    let title: String?
    let brand_profile_id: UUID
    let brand_handle: String
    let brand_display_name: String
    let brand_avatar_path: String?

    var id: UUID { deal_id }
}

struct CreatorDealCursor {
    let acceptedAt: String
    let dealID: UUID
}

struct CreatorDealPage {
    let deals: [CreatorDealCard]
    let nextCursor: CreatorDealCursor?
}

enum CreatorDealsError: Error {
    case invalidPage
    case mismatchedResult
}

private struct CreatorDealParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Migration twenty-six is local-only. The server returns accepted deals for
// auth.uid() without exposing Brand-only contract drafts or applications.
enum CreatorDealsService {
    static func list(
        before: CreatorDealCursor? = nil, limit: Int = 20
    ) async throws -> CreatorDealPage {
        guard (1...49).contains(limit) else {
            throw CreatorDealsError.invalidPage
        }
        if let before, !validTimestamp(before.acceptedAt) {
            throw CreatorDealsError.invalidPage
        }
        let rows: [CreatorDealCard] = try await CosignBackend.client
            .rpc("list_creator_deal_cards", params: CreatorDealParameters(
                p_before_at: before?.acceptedAt,
                p_before_id: before?.dealID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.campaign_version > 0 && validTimestamp(row.accepted_at)
        }) else { throw CreatorDealsError.mismatchedResult }
        let deals = Array(rows.prefix(limit))
        let next = rows.count > limit ? deals.last.map {
            CreatorDealCursor(acceptedAt: $0.accepted_at, dealID: $0.deal_id)
        } : nil
        return CreatorDealPage(deals: deals, nextCursor: next)
    }

    static func brandAvatarURL(for card: CreatorDealCard) async -> URL? {
        guard let path = PublicCampaignCardsService.safeName(
            card.brand_avatar_path,
            bucket: "brand-public-media",
            ownerID: card.brand_profile_id
        ) else { return nil }
        return try? await CosignBackend.client.storage
            .from("brand-public-media")
            .createSignedURL(path: path, expiresIn: 300)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
