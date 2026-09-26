import Foundation
import Supabase

enum CosignNotificationRole: String, Encodable {
    case creator, brand
}

enum CosignNotificationEvent: String, Decodable {
    case privateMessage = "private_message"
    case creatorFriendMessage = "creator_friend_message"
    case circleInvite = "circle_invite"
    case campaignAnnouncement = "campaign_announcement"
    case campaignRoomMessage = "campaign_room_message"
    case applicationAccepted = "application_accepted"
    case newApplication = "new_application"
    case deliverableSubmitted = "deliverable_submitted"
    case revisionRequested = "revision_requested"
    case deliverableApproved = "deliverable_approved"
}

enum CosignNotificationTarget: Hashable {
    case creatorMessage(dealID: UUID)
    case creatorFriendMessage(profileID: UUID)
    case creatorCircleInvite(invitationID: UUID)
    case creatorDeliverable(dealID: UUID, deliverableID: UUID)
    case creatorRoom(campaignID: UUID, dealID: UUID)
    case brandMessage(dealID: UUID)
    case brandDeliverable(dealID: UUID, deliverableID: UUID, workspaceID: UUID)
    case brandRoom(campaignID: UUID, workspaceID: UUID)
    case brandApplication(applicationID: UUID, campaignID: UUID, workspaceID: UUID)
}

struct InAppNotificationRow: Decodable, Identifiable {
    let notification_id: UUID
    let event_type: CosignNotificationEvent
    let source_message_id: UUID
    let campaign_id: UUID?
    let deal_id: UUID?
    let target_path: String
    let created_at: String
    var read_at: String?

    var id: UUID { notification_id }

    func target(for role: CosignNotificationRole) -> CosignNotificationTarget? {
        let anchor = target_path.split(separator: "#", omittingEmptySubsequences: false)
        guard anchor.count <= 2 else { return nil }
        let parts = anchor[0].split(separator: "?", omittingEmptySubsequences: false)
        let path = parts[0].split(separator: "/", omittingEmptySubsequences: false)
        func exactID(_ value: Substring) -> UUID? {
            guard let id = UUID(uuidString: String(value)),
                  id.uuidString.lowercased() == value.lowercased() else { return nil }
            return id
        }
        if event_type == .deliverableSubmitted || event_type == .revisionRequested ||
            event_type == .deliverableApproved {
            guard anchor.count == 2,
                  anchor[1].hasPrefix("deliverable-"),
                  let deliverableID = exactID(anchor[1].dropFirst("deliverable-".count)),
                  let dealID = deal_id else { return nil }
            switch role {
            case .creator:
                guard event_type != .deliverableSubmitted,
                      parts.count == 1, path.count == 3, path[0].isEmpty,
                      path[1] == "deals", let targetDealID = exactID(path[2]),
                      targetDealID == dealID else { return nil }
                return .creatorDeliverable(dealID: dealID, deliverableID: deliverableID)
            case .brand:
                guard event_type == .deliverableSubmitted,
                      parts.count == 2, parts[1].hasPrefix("workspace="),
                      let workspaceID = exactID(parts[1].dropFirst("workspace=".count)),
                      path.count == 4, path[0].isEmpty, path[1] == "brand",
                      path[2] == "inbox", let targetDealID = exactID(path[3]),
                      targetDealID == dealID else { return nil }
                return .brandDeliverable(
                    dealID: dealID, deliverableID: deliverableID,
                    workspaceID: workspaceID
                )
            }
        }
        guard anchor.count == 1 else { return nil }
        switch role {
        case .creator:
            if event_type == .creatorFriendMessage {
                guard parts.count == 1, path.count == 7, path[0].isEmpty,
                      path[1] == "app", path[2] == "creator",
                      path[3] == "community", path[4] == "friends",
                      let profileID = exactID(path[5]), path[6] == "messages",
                      campaign_id == nil, deal_id == nil else { return nil }
                return .creatorFriendMessage(profileID: profileID)
            }
            if event_type == .circleInvite {
                guard parts.count == 2, path.count == 4, path[0].isEmpty,
                      path[1] == "app", path[2] == "creator", path[3] == "community",
                      parts[1].hasPrefix("circleInvite="),
                      let invitationID = exactID(parts[1].dropFirst("circleInvite=".count)),
                      invitationID == source_message_id,
                      campaign_id == nil, deal_id == nil else { return nil }
                return .creatorCircleInvite(invitationID: invitationID)
            }
            guard event_type != .newApplication,
                  parts.count == 1, path.count == 4, path[0].isEmpty,
                  path[1] == "deals", let id = exactID(path[2]),
                  id == deal_id else { return nil }
            if path[3] == "messages", event_type == .privateMessage {
                return .creatorMessage(dealID: id)
            }
            if path[3] == "room", event_type != .privateMessage {
                guard let campaignID = campaign_id else { return nil }
                return .creatorRoom(campaignID: campaignID, dealID: id)
            }
        case .brand:
            guard event_type != .applicationAccepted, parts.count == 2,
                  parts[1].hasPrefix("workspace="),
                  let workspaceID = exactID(parts[1].dropFirst("workspace=".count)),
                  path[0].isEmpty, path.count >= 4,
                  path[1] == "brand" else { return nil }
            if event_type == .newApplication {
                guard path.count == 6, path[2] == "campaigns",
                      path[4] == "applicants", deal_id == nil,
                      let notificationCampaignID = campaign_id,
                      let campaignID = exactID(path[3]),
                      let applicationID = exactID(path[5]),
                      campaignID == notificationCampaignID,
                      applicationID == source_message_id else { return nil }
                return .brandApplication(
                    applicationID: applicationID, campaignID: campaignID,
                    workspaceID: workspaceID
                )
            }
            guard path[2] == "inbox" else { return nil }
            if path.count == 4, let id = exactID(path[3]),
               id == deal_id, event_type == .privateMessage {
                return .brandMessage(dealID: id)
            }
            if path.count == 5, path[3] == "room",
               let notificationCampaignID = campaign_id,
               let id = exactID(path[4]), id == notificationCampaignID,
               event_type != .privateMessage {
                return .brandRoom(campaignID: id, workspaceID: workspaceID)
            }
        }
        return nil
    }
}

struct InAppNotificationCursor {
    let createdAt: String
    let notificationID: UUID
}

struct InAppNotificationPage {
    let notifications: [InAppNotificationRow]
    let nextCursor: InAppNotificationCursor?
}

enum InAppNotificationsError: Error {
    case invalidPage
    case mismatchedResult
}

private struct NotificationListParameters: Encodable {
    let p_role: CosignNotificationRole
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct NotificationCountParameters: Encodable {
    let p_role: CosignNotificationRole
}

private struct NotificationReadParameters: Encodable {
    let p_notification_id: UUID
}

// Migrations thirty-one and thirty-two are hosted. The server rechecks
// the recipient's current deal party or active Brand membership on each read.
enum InAppNotificationsService {
    static func list(
        role: CosignNotificationRole, before: InAppNotificationCursor? = nil,
        limit: Int = 20
    ) async throws -> InAppNotificationPage {
        guard (1...49).contains(limit),
              before.map({ validTimestamp($0.createdAt) }) ?? true else {
            throw InAppNotificationsError.invalidPage
        }
        let rows: [InAppNotificationRow] = try await CosignBackend.client
            .rpc("list_my_in_app_notifications_for_role", params:
                NotificationListParameters(
                    p_role: role, p_before_at: before?.createdAt,
                    p_before_id: before?.notificationID, p_limit: limit + 1
                ))
            .execute().value
        guard rows.count <= limit + 1,
              rows.allSatisfy({ row in
                  row.target(for: role) != nil && validTimestamp(row.created_at) &&
                      (row.read_at.map(validTimestamp) ?? true)
              }) else { throw InAppNotificationsError.mismatchedResult }
        let notifications = Array(rows.prefix(limit))
        let next = rows.count > limit ? notifications.last.map {
            InAppNotificationCursor(
                createdAt: $0.created_at, notificationID: $0.notification_id
            )
        } : nil
        return InAppNotificationPage(notifications: notifications, nextCursor: next)
    }

    static func unreadCount(role: CosignNotificationRole) async throws -> Int {
        let count: Int = try await CosignBackend.client
            .rpc("count_my_unread_in_app_notifications_for_role", params:
                NotificationCountParameters(p_role: role))
            .execute().value
        guard count >= 0 else { throw InAppNotificationsError.mismatchedResult }
        return count
    }

    static func markRead(id: UUID) async throws -> String {
        let readAt: String = try await CosignBackend.client
            .rpc("mark_my_in_app_notification_read", params:
                NotificationReadParameters(p_notification_id: id))
            .execute().value
        guard validTimestamp(readAt) else {
            throw InAppNotificationsError.mismatchedResult
        }
        return readAt
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
