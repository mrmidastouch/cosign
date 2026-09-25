import Foundation
import Supabase

enum BrandCampaignState: String, Decodable {
    case draft
    case pendingChecks = "pending_checks"
    case published
    case paused
    case filledOrClosed = "filled_or_closed"
    case archived
    case removed
}

struct BrandCampaignSummary: Decodable, Identifiable {
    let campaign_id: UUID
    let campaign_type: CosignCampaignType
    let visibility: CosignCampaignVisibility
    let campaign_state: BrandCampaignState
    let application_intake: CosignApplicationIntake
    let applications_close_at: String?
    let latest_version: Int
    let published_version: Int?
    let updated_at: String
    let title: String?
    let latest_draft_title: String?
    let deliverables_summary: String?
    let flat_pay_minor: Int?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let applicant_count: Int
    let pending_review_count: Int

    var id: UUID { campaign_id }
}

struct BrandCampaignCursor {
    let updatedAt: String
    let campaignID: UUID
}

struct BrandCampaignPage {
    let campaigns: [BrandCampaignSummary]
    let nextCursor: BrandCampaignCursor?
}

enum BrandCampaignSummariesError: Error {
    case invalidPage
    case mismatchedResult
}

private struct BrandCampaignSummaryParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Migration twenty is local-only. The Brand Campaigns preview remains unrouted
// until its read contract and authenticated workspace are live.
enum BrandCampaignSummariesService {
    static func list(
        workspaceID: UUID,
        before: BrandCampaignCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandCampaignPage {
        guard (1...50).contains(limit) else {
            throw BrandCampaignSummariesError.invalidPage
        }
        if let before {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard fractional.date(from: before.updatedAt) != nil ||
                    ISO8601DateFormatter().date(from: before.updatedAt) != nil else {
                throw BrandCampaignSummariesError.invalidPage
            }
        }
        let rows: [BrandCampaignSummary] = try await CosignBackend.client
            .rpc("list_brand_campaign_summaries", params: BrandCampaignSummaryParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.updatedAt,
                p_before_id: before?.campaignID,
                p_limit: limit
            ))
            .execute()
            .value
        guard rows.allSatisfy({ row in
            row.latest_version > 0 && row.applicant_count >= 0 &&
            row.pending_review_count >= 0 &&
            row.pending_review_count <= row.applicant_count
        }) else { throw BrandCampaignSummariesError.mismatchedResult }
        let next = rows.count == limit ? rows.last.map {
            BrandCampaignCursor(updatedAt: $0.updated_at, campaignID: $0.campaign_id)
        } : nil
        return BrandCampaignPage(campaigns: rows, nextCursor: next)
    }
}
