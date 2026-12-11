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
    let all_pending_review_count: Int?
    // Optional until the assignment-permission response is deployed everywhere.
    let edit_campaigns_visible: Bool?
    let review_applications_visible: Bool?
    // Optional while deployed Staging may still return the pre-migration row.
    // Treat missing confirmation as restricted until the server proves access.
    let budget_visible: Bool?
    // Missing view authorization is restricted for non-owners; older summary
    // RPC deployments did not return the assignment-scoped view decision.
    let view_campaigns_visible: Bool?

    var id: UUID { campaign_id }
    var allPendingReviewCount: Int { all_pending_review_count ?? pending_review_count }
    var shouldReviewAllApplicantVersions: Bool {
        BrandCampaignApplicantReviewPolicy.includesAllBriefVersions(
            allPendingReviewCount: all_pending_review_count,
            currentVersionPendingReviewCount: pending_review_count
        )
    }
}

enum BrandCampaignApplicantReviewPolicy {
    /// A missing all-version total means the client cannot safely limit the
    /// queue to the currently published brief version.
    static func includesAllBriefVersions(
        allPendingReviewCount: Int?, currentVersionPendingReviewCount: Int
    ) -> Bool {
        guard let allPendingReviewCount else { return true }
        return allPendingReviewCount > currentVersionPendingReviewCount
    }

    /// A missing count is not zero: start in the review filter so older
    /// version applications are visible when the complete queue is opened.
    static func shouldStartInReviewFilter(
        allPendingReviewCount: Int?, currentVersionPendingReviewCount: Int
    ) -> Bool {
        guard let allPendingReviewCount else { return true }
        return allPendingReviewCount > 0 || currentVersionPendingReviewCount > 0
    }

    static func pendingReviewCountLabel(
        allPendingReviewCount: Int?, currentVersionPendingReviewCount: Int
    ) -> String {
        if let allPendingReviewCount { return "\(allPendingReviewCount)" }
        return currentVersionPendingReviewCount > 0
            ? "≥\(currentVersionPendingReviewCount)"
            : "Unknown"
    }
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
    case ownerChanged
}

enum BrandCampaignSummaryOwnerContext {
    static func matches(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        activeOwnerID == expectedOwnerID
    }
}

enum BrandCampaignSummaryPageRules {
    static func hasMore(returnedCount: Int, pageSize: Int) -> Bool {
        returnedCount > pageSize || (pageSize == 50 && returnedCount == 50)
    }

    static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    static func isStrictlyDescending(
        previousUpdatedAt: Date,
        previousCampaignID: UUID,
        nextUpdatedAt: Date,
        nextCampaignID: UUID
    ) -> Bool {
        if previousUpdatedAt != nextUpdatedAt {
            return previousUpdatedAt > nextUpdatedAt
        }
        return previousCampaignID.uuidString.lowercased() >
            nextCampaignID.uuidString.lowercased()
    }

    static func precedesCursor(
        updatedAt: Date,
        campaignID: UUID,
        cursorUpdatedAt: Date,
        cursorCampaignID: UUID
    ) -> Bool {
        if updatedAt != cursorUpdatedAt {
            return updatedAt < cursorUpdatedAt
        }
        return campaignID.uuidString.lowercased() <
            cursorCampaignID.uuidString.lowercased()
    }
}

private struct BrandCampaignSummaryParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandCampaignDeadlineNotificationParameters: Encodable {
    let p_workspace_id: UUID
}

// Keep campaign reads in the server-scoped RPC and reject pages whose order
// or cursor window does not match its contract. The assignment-filtering
// forward migration is local until it is applied in Staging.
enum BrandCampaignSummariesService {
    /// Creates one in-app reminder per open campaign nearing its application
    /// cutoff for authorized workspace reviewers. Delivery stays in-app only.
    static func materializeDeadlineNotifications(
        workspaceID: UUID, expectedOwnerID: UUID
    ) async throws -> Int {
        // The server deduplicates each campaign/reviewer notice, so retrying
        // a request with an uncertain response cannot create duplicate alerts.
        let retryDelays: [UInt64] = [0, 2_000_000_000, 8_000_000_000]
        var lastError: Error?

        for delay in retryDelays {
            if Task.isCancelled { throw CancellationError() }
            if delay > 0 {
                try await Task.sleep(nanoseconds: delay)
            }

            do {
                return try await materializeDeadlineNotificationsOnce(
                    workspaceID: workspaceID,
                    expectedOwnerID: expectedOwnerID
                )
            } catch BrandCampaignSummariesError.ownerChanged {
                // Stop immediately if another account took over the session.
                throw BrandCampaignSummariesError.ownerChanged
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if Task.isCancelled { throw CancellationError() }
            }
        }

        throw lastError ?? BrandCampaignSummariesError.mismatchedResult
    }

    private static func materializeDeadlineNotificationsOnce(
        workspaceID: UUID, expectedOwnerID: UUID
    ) async throws -> Int {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw BrandCampaignSummariesError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let created: Int = try await requestClient
            .rpc("materialize_my_brand_campaign_deadline_notifications",
                 params: BrandCampaignDeadlineNotificationParameters(
                    p_workspace_id: workspaceID
                 ))
            .execute()
            .value
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw BrandCampaignSummariesError.ownerChanged
        }
        guard created >= 0 else { throw BrandCampaignSummariesError.mismatchedResult }
        return created
    }

    /// Resolves an exact campaign through the same workspace-authorized list
    /// RPC used by the Brand campaign screen. Paging avoids assuming the target
    /// is among the first twenty recent campaigns.
    static func findCampaign(
        campaignID: UUID, workspaceID: UUID, ownerID: UUID
    ) async throws -> BrandCampaignSummary? {
        var cursor: BrandCampaignCursor?
        repeat {
            let page = try await list(
                workspaceID: workspaceID, ownerID: ownerID,
                before: cursor, limit: 49
            )
            if let campaign = page.campaigns.first(where: {
                $0.campaign_id == campaignID
            }) {
                return campaign
            }
            cursor = page.nextCursor
        } while cursor != nil
        return nil
    }

    static func list(
        workspaceID: UUID,
        ownerID: UUID,
        before: BrandCampaignCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandCampaignPage {
        guard (1...50).contains(limit) else {
            throw BrandCampaignSummariesError.invalidPage
        }
        let cursorUpdatedAt = before.flatMap {
            BrandCampaignSummaryPageRules.timestamp($0.updatedAt)
        }
        guard before == nil || cursorUpdatedAt != nil else {
            throw BrandCampaignSummariesError.invalidPage
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard BrandCampaignSummaryOwnerContext.matches(
            expectedOwnerID: ownerID, activeOwnerID: session.user.id
        ) else {
            throw BrandCampaignSummariesError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let queryLimit = min(limit + 1, 50)
        let rows: [BrandCampaignSummary] = try await requestClient
            .rpc("list_brand_campaign_summaries", params: BrandCampaignSummaryParameters(
                p_workspace_id: workspaceID,
                p_before_at: before?.updatedAt,
                p_before_id: before?.campaignID,
                p_limit: queryLimit
            ))
            .execute()
            .value
        let activeOwnerID = try? await authClient.auth.session.user.id
        guard BrandCampaignSummaryOwnerContext.matches(
            expectedOwnerID: ownerID, activeOwnerID: activeOwnerID
        ) else {
            throw BrandCampaignSummariesError.ownerChanged
        }
        let rowsAreOrdered = zip(rows, rows.dropFirst()).allSatisfy { previous, next in
            guard let previousUpdatedAt = BrandCampaignSummaryPageRules.timestamp(previous.updated_at),
                  let nextUpdatedAt = BrandCampaignSummaryPageRules.timestamp(next.updated_at) else {
                return false
            }
            return BrandCampaignSummaryPageRules.isStrictlyDescending(
                previousUpdatedAt: previousUpdatedAt,
                previousCampaignID: previous.campaign_id,
                nextUpdatedAt: nextUpdatedAt,
                nextCampaignID: next.campaign_id
            )
        }
        guard rows.count <= queryLimit,
              Set(rows.map(\.campaign_id)).count == rows.count,
              rows.allSatisfy({ row in
            guard row.latest_version > 0 && row.applicant_count >= 0 &&
                    row.pending_review_count >= 0 &&
                    row.pending_review_count <= row.applicant_count &&
                    row.allPendingReviewCount >= row.pending_review_count,
                  let updatedAt = BrandCampaignSummaryPageRules.timestamp(row.updated_at) else {
                return false
            }
            guard let before, let cursorUpdatedAt else { return true }
            return BrandCampaignSummaryPageRules.precedesCursor(
                updatedAt: updatedAt,
                campaignID: row.campaign_id,
                cursorUpdatedAt: cursorUpdatedAt,
                cursorCampaignID: before.campaignID
            )
        }), rowsAreOrdered else { throw BrandCampaignSummariesError.mismatchedResult }
        let campaigns = Array(rows.prefix(limit))
        let next = BrandCampaignSummaryPageRules.hasMore(
            returnedCount: rows.count, pageSize: limit
        ) ? campaigns.last.map {
            BrandCampaignCursor(updatedAt: $0.updated_at, campaignID: $0.campaign_id)
        } : nil
        return BrandCampaignPage(campaigns: campaigns, nextCursor: next)
    }
}
