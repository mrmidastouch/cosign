import Foundation
import Supabase

enum CampaignRoomChannel: String, Codable {
    case announcement
    case main
}

enum CampaignRoomMessageRealtimeContract {
    static let event = "campaign_room_messages_changed"
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000

    static func topic(campaignID: UUID, channel: CampaignRoomChannel) -> String {
        "campaign:\(campaignID.uuidString.lowercased()):channel:\(channel.rawValue):messages"
    }
}

typealias CampaignRoomCursor = DealMessageCursor
typealias CampaignRoomPage = DealMessagePage

struct CampaignRoomAttempt: Codable, Equatable {
    let campaignID: UUID
    let messageID: UUID
    let channel: CampaignRoomChannel
    let body: String
}

struct CampaignRoomContext {
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverablesSummary: String?
    let rightsSummary: String?
    let accountRequirements: String?
    let dueAt: String?
    let archived: Bool
}

private struct CampaignRoomBriefRow: Decodable {
    let campaign_id: UUID
    let version: Int
    let kind: CosignCampaignType
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverables_summary: String?
    let rights_summary: String?
    let account_requirements: String?
    let due_at: String?
}

enum CampaignRoomError: Error {
    case invalidPage
    case invalidMessage
    case unavailable
    case mismatchedResult
    case ownerChanged
}

enum CampaignRoomOwnerPolicy {
    static func accepts(expectedOwnerID: UUID, currentOwnerID: UUID?) -> Bool {
        currentOwnerID == expectedOwnerID
    }
}

enum CampaignRoomRetryPolicy {
    static func matchesSentDraft(_ draft: String?, body: String) -> Bool {
        draft?.trimmingCharacters(in: .whitespacesAndNewlines) == body
    }

    static func mayFallbackToPinnedSend(
        ownerIsCurrent: Bool,
        roomIsCurrent: Bool,
        authorizationWasRejected: Bool,
        recoveryStateWasInvalid: Bool
    ) -> Bool {
        ownerIsCurrent && roomIsCurrent &&
            !authorizationWasRejected && !recoveryStateWasInvalid
    }
}

enum CampaignRoomSendReceiptStatus: Equatable {
    case missing
    case confirmed
    case conflicting
}

private struct CampaignRoomSendReceipt: Decodable {
    let message_id: UUID
    let body: String
}

private struct CampaignRoomSendReceiptParameters: Encodable {
    let p_campaign_id: UUID
    let p_channel: CampaignRoomChannel
    let p_message_id: UUID
}

private struct ListCampaignRoomParameters: Encodable {
    let p_campaign_id: UUID
    let p_channel: CampaignRoomChannel
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct SendCampaignRoomParameters: Encodable {
    let p_campaign_id: UUID
    let p_message_id: UUID
    let p_channel: CampaignRoomChannel
    let p_body: String
}

private struct CampaignRoomContextParameters: Encodable {
    let p_campaign_id: UUID
}

private struct CampaignRoomContextRow: Decodable {
    let campaign_id: UUID
    let campaign_type: CosignCampaignType
    let title: String?
    let brief: String?
    let requirements: String?
    let deliverables_summary: String?
    let rights_summary: String?
    let account_requirements: String?
    let due_at: String?
    let archived: Bool
}

private struct CreatorRoomDealRow: Decodable {
    let campaign_id: UUID
    let creator_user_id: UUID
    let stage: CosignDealStage
}

// Migration twenty-nine is hosted. Both RPCs check current membership;
// the client receives speaker role without another user's private ID.
enum CampaignRoomService {
    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func brandContext(
        campaignID: UUID, workspaceID: UUID, expectedOwnerID: UUID
    ) async throws -> CampaignRoomContext {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let campaign: CampaignRecord = try await context.requestClient
            .from("campaigns")
            .select("id,brand_workspace_id,kind,visibility,state,application_intake,latest_version,published_version")
            .eq("id", value: campaignID.uuidString)
            .single()
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard campaign.brand_workspace_id == workspaceID else {
            throw CampaignRoomError.unavailable
        }
        let versionNumber = campaign.published_version ?? campaign.latest_version
        let version: CampaignRoomBriefRow = try await context.requestClient
            .from("campaign_versions")
            .select("campaign_id,version,kind,title,brief,requirements,deliverables_summary,rights_summary,account_requirements,due_at")
            .eq("campaign_id", value: campaignID.uuidString)
            .eq("version", value: String(versionNumber))
            .single()
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard version.campaign_id == campaignID, version.version == versionNumber,
              version.kind == campaign.kind else {
            throw CampaignRoomError.mismatchedResult
        }
        return CampaignRoomContext(
            title: version.title, brief: version.brief,
            requirements: version.requirements,
            deliverablesSummary: version.deliverables_summary,
            rightsSummary: version.rights_summary,
            accountRequirements: version.account_requirements,
            dueAt: version.due_at,
            archived: campaign.state == "archived" || campaign.state == "removed"
        )
    }

    static func creatorContext(
        campaignID: UUID, dealID: UUID, userID: UUID
    ) async throws -> (CampaignRoomContext, CosignDealStage) {
        let context = try await ownerRequestContext(expectedOwnerID: userID)
        let deal: CreatorRoomDealRow = try await context.requestClient
            .from("deals")
            .select("campaign_id,creator_user_id,stage")
            .eq("id", value: dealID.uuidString)
            .single()
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: userID)
        guard deal.campaign_id == campaignID,
              deal.creator_user_id == userID else {
            throw CampaignRoomError.unavailable
        }
        let rows: [CampaignRoomContextRow] = try await context.requestClient
            .rpc("get_campaign_room_context", params:
                CampaignRoomContextParameters(p_campaign_id: campaignID))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: userID)
        guard rows.count == 1, let row = rows.first,
              row.campaign_id == campaignID else {
            throw CampaignRoomError.mismatchedResult
        }
        return (
            CampaignRoomContext(
                title: row.title, brief: row.brief,
                requirements: row.requirements,
                deliverablesSummary: row.deliverables_summary,
                rightsSummary: row.rights_summary,
                accountRequirements: row.account_requirements,
                dueAt: row.due_at, archived: row.archived
            ),
            deal.stage
        )
    }

    @MainActor static func latestPages(
        campaignID: UUID, channel: CampaignRoomChannel, expectedOwnerID: UUID,
        overlapping loadedIDs: Set<UUID>
    ) async throws -> CampaignRoomPage {
        try await DealMessageHistoryRefresh.latestPages(overlapping: loadedIDs) { before in
            try await list(campaignID: campaignID, channel: channel, before: before,
                           expectedOwnerID: expectedOwnerID)
        }
    }

    static func list(
        campaignID: UUID, channel: CampaignRoomChannel,
        before: CampaignRoomCursor? = nil, limit: Int = 20,
        expectedOwnerID: UUID
    ) async throws -> CampaignRoomPage {
        guard (1...49).contains(limit) else { throw CampaignRoomError.invalidPage }
        if let before, !validTimestamp(before.sentAt) {
            throw CampaignRoomError.invalidPage
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealMessage] = try await context.requestClient
            .rpc("list_campaign_room_messages", params: ListCampaignRoomParameters(
                p_campaign_id: campaignID,
                p_channel: channel,
                p_before_at: before?.sentAt,
                p_before_id: before?.messageID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        // A session can change while the room RPC is in flight. Never hand a
        // previous owner's messages back to a view that has not observed the
        // auth-state event yet.
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= limit + 1, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ row in
                  !row.body.isEmpty && row.body.unicodeScalars.count <= 4000 && validTimestamp(row.sent_at)
              }) else { throw CampaignRoomError.mismatchedResult }
        let messages = Array(rows.prefix(limit))
        let next = rows.count > limit ? messages.last.map {
            CampaignRoomCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CampaignRoomPage(messages: messages, nextCursor: next)
    }

    static func send(
        _ attempt: CampaignRoomAttempt, expectedOwnerID: UUID
    ) async throws -> UUID {
        let trimmed = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, attempt.body == trimmed,
              attempt.body.unicodeScalars.count <= 4000 else {
            throw CampaignRoomError.invalidMessage
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let confirmedID: UUID = try await context.requestClient
            .rpc("send_campaign_room_message", params: SendCampaignRoomParameters(
                p_campaign_id: attempt.campaignID,
                p_message_id: attempt.messageID,
                p_channel: attempt.channel,
                p_body: attempt.body
            ))
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard confirmedID == attempt.messageID else {
            throw CampaignRoomError.mismatchedResult
        }
        return confirmedID
    }

    static func sendReceipt(
        _ attempt: CampaignRoomAttempt, expectedOwnerID: UUID,
        legacyMessages: [DealMessage]? = nil
    ) async throws -> CampaignRoomSendReceiptStatus {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CampaignRoomSendReceipt] = try await context.requestClient
                .rpc("get_my_campaign_room_send_receipt", params: CampaignRoomSendReceiptParameters(
                    p_campaign_id: attempt.campaignID, p_channel: attempt.channel,
                    p_message_id: attempt.messageID
                )).execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count <= 1 else { throw CampaignRoomError.mismatchedResult }
            guard let receipt = rows.first else { return .missing }
            guard receipt.message_id == attempt.messageID else { throw CampaignRoomError.mismatchedResult }
            return receipt.body == attempt.body ? .confirmed : .conflicting
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let messages: [DealMessage]
            if let legacyMessages {
                messages = legacyMessages
            } else {
                messages = try await list(
                    campaignID: attempt.campaignID, channel: attempt.channel, expectedOwnerID: expectedOwnerID
                ).messages
            }
            guard let message = messages.first(where: { $0.message_id == attempt.messageID }) else {
                return .missing
            }
            return message.sent_by_me && message.body == attempt.body ? .confirmed : .conflicting
        }
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignRoomOwnerPolicy.accepts(
            expectedOwnerID: expectedOwnerID, currentOwnerID: session.user.id
        ) else { throw CampaignRoomError.ownerChanged }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = OwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id
        )
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifyOwner(
        _ context: OwnerRequestContext, expectedOwnerID: UUID
    ) throws {
        let currentOwnerID = context.authClient.auth.currentSession?.user.id
        guard CampaignRoomOwnerPolicy.accepts(
            expectedOwnerID: expectedOwnerID,
            currentOwnerID: currentOwnerID
        ), context.ownerID == expectedOwnerID else {
            throw CampaignRoomError.ownerChanged
        }
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
