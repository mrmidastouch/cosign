import Foundation
import Supabase

struct BrandPrivateInboxRow: Decodable, Identifiable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let campaign_type: CosignCampaignType
    let campaign_title: String?
    let creator_profile_id: UUID
    let creator_handle: String
    let creator_display_name: String
    let deal_stage: CosignDealStage
    let deal_origin: CosignDealOrigin
    let accepted_at: String
    let activity_at: String
    let last_message_at: String?
    let last_message_preview: String?
    let last_message_sender_role: DealMessageSenderRole?
    // Nil only for the older RPC shape. The client may retain that response
    // for an Owner, but assignment-scoped members must fail closed.
    let message_creators_visible: Bool?

    var id: UUID { deal_id }
}

struct BrandInboxCursor {
    let activityAt: String
    let dealID: UUID
}

struct BrandInboxPage {
    let conversations: [BrandPrivateInboxRow]
    let nextCursor: BrandInboxCursor?
    let isWorkspaceOwner: Bool
}

enum BrandPrivateInboxError: Error {
    case invalidPage
    case mismatchedResult
    case accessDenied
    case permissionResponseUnavailable
    case ownerChanged
}

enum BrandPrivateInboxPageRules {
    static func isStrictlyDescending(
        previousActivityAt: Date,
        previousDealID: UUID,
        nextActivityAt: Date,
        nextDealID: UUID
    ) -> Bool {
        if previousActivityAt != nextActivityAt {
            return previousActivityAt > nextActivityAt
        }
        return previousDealID.uuidString.lowercased() > nextDealID.uuidString.lowercased()
    }

    static func precedesCursor(
        activityAt: Date,
        dealID: UUID,
        cursorActivityAt: Date,
        cursorDealID: UUID
    ) -> Bool {
        if activityAt != cursorActivityAt {
            return activityAt < cursorActivityAt
        }
        return dealID.uuidString.lowercased() < cursorDealID.uuidString.lowercased()
    }
}

private struct BrandInboxParameters: Encodable {
    let p_workspace_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandInboxMembership: Decodable {
    let role: String
    let revoked_at: String?
}

// Migration twenty-eight is hosted. A forward migration additionally applies
// campaign-scoped message permission and returns the decision for client gating.
enum BrandPrivateInboxService {
    static func isAccessDenied(_ error: Error) -> Bool {
        if let inboxError = error as? BrandPrivateInboxError,
           case .accessDenied = inboxError {
            return true
        }
        guard let postgrestError = error as? PostgrestError else { return false }
        return ["42501", "28000"].contains(postgrestError.code)
    }

    static func list(
        workspaceID: UUID, before: BrandInboxCursor? = nil,
        limit: Int = 20, expectedOwnerID: UUID
    ) async throws -> BrandInboxPage {
        guard (1...49).contains(limit) else {
            throw BrandPrivateInboxError.invalidPage
        }
        if let before, !validTimestamp(before.activityAt) {
            throw BrandPrivateInboxError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID, isWorkspaceOwner) = try await ownerPinnedClients(
            expectedOwnerID: expectedOwnerID, workspaceID: workspaceID
        )

        let rows: [BrandPrivateInboxRow]
        do {
            rows = try await requestClient
                .rpc("list_brand_private_inbox", params: BrandInboxParameters(
                    p_workspace_id: workspaceID,
                    p_before_at: before?.activityAt,
                    p_before_id: before?.dealID,
                    p_limit: limit + 1
                ))
                .execute()
                .value
        } catch {
            if isAccessDenied(error) { throw BrandPrivateInboxError.accessDenied }
            throw error
        }
        // Auth may change while the RPC is in flight. Never return private rows
        // to a view whose session no longer matches the request owner.
        try requireCurrentOwner(
            expectedOwnerID, sessionOwnerID: sessionOwnerID, authClient: authClient
        )
        if !isWorkspaceOwner && rows.contains(where: { $0.message_creators_visible == nil }) {
            throw BrandPrivateInboxError.permissionResponseUnavailable
        }
        let visibleRows = rows.filter { $0.message_creators_visible != false }
        guard rows.count <= limit + 1,
              Set(visibleRows.map(\.deal_id)).count == visibleRows.count,
              visibleRows.allSatisfy({ row in
            row.campaign_version > 0 && validTimestamp(row.accepted_at) &&
                validTimestamp(row.activity_at) &&
                (row.last_message_at.map(validTimestamp) ?? true) &&
                (row.last_message_preview.map {
                    $0.unicodeScalars.count <= 160
                } ?? true) &&
                isBeforeCursor(row, before: before)
        }), isOrdered(visibleRows) else { throw BrandPrivateInboxError.mismatchedResult }
        let conversations = Array(visibleRows.prefix(limit))
        let next = visibleRows.count > limit ? conversations.last.map {
            BrandInboxCursor(activityAt: $0.activity_at, dealID: $0.deal_id)
        } : nil
        return BrandInboxPage(
            conversations: conversations, nextCursor: next,
            isWorkspaceOwner: isWorkspaceOwner
        )
    }

    private static func ownerPinnedClients(
        expectedOwnerID: UUID, workspaceID: UUID
    ) async throws -> (
        authClient: SupabaseClient, requestClient: SupabaseClient,
        ownerID: UUID, isWorkspaceOwner: Bool
    ) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw BrandPrivateInboxError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let membership: BrandInboxMembership? = try await requestClient
            .from("brand_memberships")
            .select("role,revoked_at")
            .eq("workspace_id", value: workspaceID.uuidString)
            .eq("user_id", value: expectedOwnerID.uuidString)
            .maybeSingle()
            .execute()
            .value
        try requireCurrentOwner(
            expectedOwnerID, sessionOwnerID: session.user.id, authClient: authClient
        )
        guard let membership, membership.revoked_at == nil else {
            throw BrandPrivateInboxError.accessDenied
        }
        return (
            authClient, requestClient, session.user.id,
            membership.role == "owner"
        )
    }

    private static func requireCurrentOwner(
        _ expectedOwnerID: UUID, sessionOwnerID: UUID, authClient: SupabaseClient
    ) throws {
        let currentOwnerID = authClient.auth.currentSession?.user.id
        guard sessionOwnerID == expectedOwnerID && currentOwnerID == expectedOwnerID else {
            throw BrandPrivateInboxError.ownerChanged
        }
    }

    private static func validTimestamp(_ value: String) -> Bool {
        timestamp(value) != nil
    }

    private static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func isBeforeCursor(
        _ row: BrandPrivateInboxRow, before: BrandInboxCursor?
    ) -> Bool {
        guard let before else { return true }
        guard let activityAt = timestamp(row.activity_at),
              let cursorActivityAt = timestamp(before.activityAt) else { return false }
        return BrandPrivateInboxPageRules.precedesCursor(
            activityAt: activityAt,
            dealID: row.deal_id,
            cursorActivityAt: cursorActivityAt,
            cursorDealID: before.dealID
        )
    }

    private static func isOrdered(_ rows: [BrandPrivateInboxRow]) -> Bool {
        guard rows.count > 1 else { return true }
        for index in 1..<rows.count {
            let previous = rows[index - 1]
            let next = rows[index]
            guard let previousActivityAt = timestamp(previous.activity_at),
                  let nextActivityAt = timestamp(next.activity_at),
                  BrandPrivateInboxPageRules.isStrictlyDescending(
                    previousActivityAt: previousActivityAt,
                    previousDealID: previous.deal_id,
                    nextActivityAt: nextActivityAt,
                    nextDealID: next.deal_id
                  ) else { return false }
        }
        return true
    }
}
