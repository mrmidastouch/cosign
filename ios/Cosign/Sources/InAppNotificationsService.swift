import Foundation
import Supabase
import UserNotifications

enum CosignNotificationRole: String, Encodable {
    case creator, brand
}

enum CosignNotificationEvent: String, Decodable {
    case privateMessage = "private_message"
    case creatorFriendMessage = "creator_friend_message"
    case friendRequest = "friend_request"
    case friendAccepted = "friend_accepted"
    case circleInvite = "circle_invite"
    case circleMention = "circle_mention"
    case circleJoinRequest = "circle_join_request"
    case circleJoinApproved = "circle_join_approved"
    case circleJoinDeclined = "circle_join_declined"
    case campaignAnnouncement = "campaign_announcement"
    case campaignRoomMessage = "campaign_room_message"
    case applicationAccepted = "application_accepted"
    case contractForReview = "contract_for_review"
    case contractWithdrawnPreStart = "contract_withdrawn_prestart"
    case applicationPassed = "application_passed"
    case applicationUnderReview = "application_under_review"
    case applicationWithdrawn = "application_withdrawn"
    case brandOutreach = "brand_outreach"
    case campaignOutreachResponse = "campaign_outreach_response"
    case completionSubmitted = "completion_submitted"
    case completionApproved = "completion_approved"
    case completionDisputed = "completion_disputed"
    case disputeResponseReceived = "dispute_response_received"
    case disputeResolved = "dispute_resolved"
    case creatorContractSigned = "creator_contract_signed"
    case newApplication = "new_application"
    case deliverableSubmitted = "deliverable_submitted"
    case revisionRequested = "revision_requested"
    case deliverableApproved = "deliverable_approved"
    case campaignPostLinked = "campaign_post_linked"
    case creatorPayoutPaid = "creator_payout_paid"
    case creatorPayoutFailed = "creator_payout_failed"
    case paymentAvailable = "payment_available"
    case campaignDueSoon = "campaign_due_soon"
    case campaignDeadline = "campaign_deadline"
    case supportTicketReply = "support_ticket_reply"
    case unsupported = "__unsupported__"

    /// A newer app build or a newly deployed event can reach an older client
    /// before its enum is updated. Keep the rest of that user's feed readable;
    /// unsupported events are displayed as generic activity and never routed.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = Self(rawValue: rawValue) ?? .unsupported
    }
}

struct DealMessageNoticeTarget: Hashable {
    let notificationID: UUID
    let dealID: UUID
    let campaignID: UUID
    let messageID: UUID
    let workspaceID: UUID?

    var role: CosignNotificationRole { workspaceID == nil ? .creator : .brand }
}

struct CampaignRoomMessageNoticeTarget: Hashable {
    let notificationID: UUID
    let campaignID: UUID
    let messageID: UUID
    let dealID: UUID?
    let workspaceID: UUID?
    let channel: String
}

struct CircleJoinDecisionNoticeTarget: Hashable {
    enum Decision: String, Decodable {
        case approved, declined
    }

    let notificationID: UUID
    let expectedCircleID: UUID?
    let decision: Decision
}

struct BrandDeliverableNoticeTarget: Hashable {
    let notificationID: UUID
    let dealID: UUID
    let deliverableID: UUID
    let workspaceID: UUID
}

struct CreatorDeliverableNoticeTarget: Hashable {
    let notificationID: UUID
    let dealID: UUID
    let deliverableID: UUID
    let requestID: UUID
    let event: CosignNotificationEvent
}

struct CreatorCompletionApprovalNoticeTarget: Hashable {
    let notificationID: UUID
    let dealID: UUID
    let completionRequestID: UUID
}

enum CosignNotificationTarget: Hashable {
    case dealMessage(DealMessageNoticeTarget)
    case campaignRoomMessage(CampaignRoomMessageNoticeTarget)
    case creatorFriendMessage(profileID: UUID, notificationID: UUID, messageID: UUID)
    case creatorFriendRequest(connectionID: UUID, eventID: UUID)
    case creatorFriendAccepted(connectionID: UUID, eventID: UUID)
    case creatorCircleInvite(invitationID: UUID)
    case creatorCircleMention(circleID: UUID, channelID: UUID, messageID: UUID, notificationID: UUID)
    case creatorCircleJoinRequest(circleID: UUID, notificationID: UUID)
    case creatorCircleJoinDecision(CircleJoinDecisionNoticeTarget)
    case creatorDeliverable(CreatorDeliverableNoticeTarget)
    case creatorRoom(campaignID: UUID, dealID: UUID)
    case creatorApplicationUnderReview(
        applicationID: UUID, campaignID: UUID, campaignVersion: Int
    )
    case creatorApplicationPassed(campaignID: UUID, campaignVersion: Int)
    case creatorOutreachOffer(dealID: UUID)
    case brandMessage(dealID: UUID, workspaceID: UUID)
    case brandDeliverable(BrandDeliverableNoticeTarget)
    case brandCampaignPostLink(dealID: UUID, workspaceID: UUID, notificationID: UUID)
    case brandApplication(applicationID: UUID, campaignID: UUID, workspaceID: UUID)
    case brandCompletion(dealID: UUID, workspaceID: UUID)
    case creatorCompletionDispute(dealID: UUID, notificationID: UUID)
    case brandCompletionDispute(dealID: UUID, workspaceID: UUID, notificationID: UUID)
    case creatorCompletionApproved(CreatorCompletionApprovalNoticeTarget)
    case creatorContractReview(dealID: UUID)
    case creatorWithdrawnDeal(dealID: UUID, campaignID: UUID)
    case brandContract(dealID: UUID, workspaceID: UUID)
    case creatorWallet(notificationID: UUID, event: CosignNotificationEvent)
    case creatorCampaignDeadline(dealID: UUID)
    case brandCampaignDeadline(campaignID: UUID, workspaceID: UUID)
    case supportTicket(ticketID: UUID)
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
    var pageCursor: InAppNotificationCursor {
        InAppNotificationCursor(createdAt: created_at, notificationID: notification_id)
    }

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
        if event_type == .supportTicketReply {
            guard anchor.count == 1, parts.count == 2,
                  path.count == 3, path[0].isEmpty,
                  path[1] == "app", path[2] == "support",
                  parts[1].hasPrefix("ticket="),
                  let ticketID = exactID(parts[1].dropFirst("ticket=".count)),
                  campaign_id == nil, deal_id == nil else { return nil }
            return .supportTicket(ticketID: ticketID)
        }
        if event_type == .creatorPayoutPaid || event_type == .creatorPayoutFailed ||
            event_type == .paymentAvailable {
            guard role == .creator, anchor.count == 1, parts.count == 1,
                  path.count == 5, path[0].isEmpty, path[1] == "app",
                  path[2] == "creator", path[3] == "office", path[4] == "wallet",
                  source_message_id != UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
                  campaign_id == nil, deal_id == nil else { return nil }
            return .creatorWallet(notificationID: notification_id, event: event_type)
        }
        if event_type == .campaignDueSoon {
            guard role == .creator, anchor.count == 1, parts.count == 1,
                  path.count == 3, path[0].isEmpty, path[1] == "deals",
                  let targetDealID = exactID(path[2]), targetDealID == deal_id,
                  campaign_id != nil, source_message_id == targetDealID else { return nil }
            return .creatorCampaignDeadline(dealID: targetDealID)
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
                return .creatorDeliverable(CreatorDeliverableNoticeTarget(
                    notificationID: notification_id, dealID: dealID, deliverableID: deliverableID,
                    requestID: source_message_id, event: event_type
                ))
            case .brand:
                guard event_type == .deliverableSubmitted,
                      parts.count == 2, parts[1].hasPrefix("workspace="),
                      let workspaceID = exactID(parts[1].dropFirst("workspace=".count)),
                      path.count == 4, path[0].isEmpty, path[1] == "brand",
                      path[2] == "inbox", let targetDealID = exactID(path[3]),
                      targetDealID == dealID else { return nil }
                return .brandDeliverable(BrandDeliverableNoticeTarget(
                    notificationID: notification_id, dealID: dealID, deliverableID: deliverableID,
                    workspaceID: workspaceID
                ))
            }
        }
        if event_type == .applicationUnderReview {
            guard role == .creator, anchor.count == 1,
                  parts.count == 2, parts[1].hasPrefix("version="),
                  let campaignVersion = Int(parts[1].dropFirst("version=".count)),
                  campaignVersion > 0,
                  String(campaignVersion) == String(parts[1].dropFirst("version=".count)),
                  path.count == 4, path[0].isEmpty, path[1] == "board",
                  path[2] == "campaigns", let targetCampaignID = exactID(path[3]),
                  targetCampaignID == campaign_id, deal_id == nil else { return nil }
            return .creatorApplicationUnderReview(
                applicationID: source_message_id,
                campaignID: targetCampaignID,
                campaignVersion: campaignVersion
            )
        }
        if event_type == .applicationPassed {
            guard role == .creator, anchor.count == 1,
                  parts.count == 2, parts[1].hasPrefix("version="),
                  let campaignVersion = Int(parts[1].dropFirst("version=".count)),
                  campaignVersion > 0,
                  String(campaignVersion) == String(parts[1].dropFirst("version=".count)),
                  path.count == 4, path[0].isEmpty, path[1] == "board",
                  path[2] == "campaigns", let targetCampaignID = exactID(path[3]),
                  targetCampaignID == campaign_id, deal_id == nil else { return nil }
            return .creatorApplicationPassed(
                campaignID: targetCampaignID,
                campaignVersion: campaignVersion
            )
        }
        if event_type == .completionSubmitted {
            guard role == .brand, anchor.count == 1,
                  parts.count == 2, parts[1].hasPrefix("workspace="),
                  let workspaceID = exactID(parts[1].dropFirst("workspace=".count)),
                  path.count == 4, path[0].isEmpty, path[1] == "brand",
                  path[2] == "inbox", let targetDealID = exactID(path[3]),
                  targetDealID == deal_id, campaign_id != nil else { return nil }
            return .brandCompletion(dealID: targetDealID, workspaceID: workspaceID)
        }
        if (event_type == .completionDisputed || event_type == .disputeResolved) && role == .creator {
            guard anchor.count == 1, parts.count == 1,
                  path.count == 4, path[0].isEmpty, path[1] == "deals",
                  let targetDealID = exactID(path[2]), path[3] == "messages",
                  targetDealID == deal_id, campaign_id != nil,
                  source_message_id != targetDealID,
                  source_message_id != UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            else { return nil }
            return .creatorCompletionDispute(dealID: targetDealID, notificationID: notification_id)
        }
        if (event_type == .disputeResponseReceived || event_type == .disputeResolved) && role == .brand {
            guard anchor.count == 1, parts.count == 2,
                  parts[1].hasPrefix("workspace="),
                  let workspaceID = exactID(parts[1].dropFirst("workspace=".count)),
                  path.count == 4, path[0].isEmpty, path[1] == "brand",
                  path[2] == "inbox", let targetDealID = exactID(path[3]),
                  targetDealID == deal_id, campaign_id != nil,
                  source_message_id != targetDealID,
                  source_message_id != UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            else { return nil }
            return .brandCompletionDispute(
                dealID: targetDealID, workspaceID: workspaceID, notificationID: notification_id
            )
        }
        if event_type == .completionApproved {
            let emptyID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            guard role == .creator, anchor.count == 1, parts.count == 1,
                  path.count == 4, path[0].isEmpty, path[1] == "deals",
                  let targetDealID = exactID(path[2]), path[3] == "messages",
                  targetDealID == deal_id, campaign_id != nil,
                  source_message_id != emptyID,
                  source_message_id != targetDealID else { return nil }
            return .creatorCompletionApproved(CreatorCompletionApprovalNoticeTarget(
                notificationID: notification_id, dealID: targetDealID, completionRequestID: source_message_id
            ))
        }
        if event_type == .friendRequest || event_type == .friendAccepted {
            let bucket = event_type == .friendRequest ? "incoming" : "friends"
            guard role == .creator, anchor.count == 1, parts.count == 2,
                  path.count == 4, path[0].isEmpty, path[1] == "app",
                  path[2] == "creator", path[3] == "community",
                  campaign_id == nil, deal_id == nil else { return nil }
            let query = parts[1].split(separator: "&", omittingEmptySubsequences: false)
            guard query.count == 3,
                  query[0] == Substring("friendBucket=\(bucket)"),
                  query[1].hasPrefix("connection="),
                  let connectionID = exactID(query[1].dropFirst("connection=".count)),
                  query[2].hasPrefix("event="),
                  let eventID = exactID(query[2].dropFirst("event=".count)),
                  eventID == source_message_id else { return nil }
            return event_type == .friendRequest
                ? .creatorFriendRequest(connectionID: connectionID, eventID: eventID)
                : .creatorFriendAccepted(connectionID: connectionID, eventID: eventID)
        }
        if event_type == .circleMention {
            guard role == .creator, anchor.count == 1, parts.count == 2,
                  path.count == 4, path[0].isEmpty, path[1] == "app",
                  path[2] == "creator", path[3] == "community",
                  campaign_id == nil, deal_id == nil else { return nil }
            let query = parts[1].split(separator: "&", omittingEmptySubsequences: false)
            guard query.count == 3,
                  query[0].hasPrefix("circle="),
                  let circleID = exactID(query[0].dropFirst("circle=".count)),
                  query[1].hasPrefix("channel="),
                  let channelID = exactID(query[1].dropFirst("channel=".count)),
                  query[2].hasPrefix("message="),
                  let messageID = exactID(query[2].dropFirst("message=".count)),
                  messageID == source_message_id else { return nil }
            return .creatorCircleMention(
                circleID: circleID, channelID: channelID, messageID: messageID,
                notificationID: notification_id
            )
        }
        if event_type == .circleJoinRequest || event_type == .circleJoinApproved
            || event_type == .circleJoinDeclined {
            guard role == .creator, anchor.count == 1, path.count == 4,
                  path[0].isEmpty, path[1] == "app", path[2] == "creator",
                  path[3] == "community", campaign_id == nil, deal_id == nil else { return nil }
            if event_type == .circleJoinDeclined {
                guard parts.count == 1 else { return nil }
                return .creatorCircleJoinDecision(CircleJoinDecisionNoticeTarget(
                    notificationID: notification_id, expectedCircleID: nil, decision: .declined
                ))
            }
            guard parts.count == 2, parts[1].hasPrefix("circle="),
                  let circleID = exactID(parts[1].dropFirst("circle=".count)) else { return nil }
            if event_type == .circleJoinRequest {
                return .creatorCircleJoinRequest(circleID: circleID, notificationID: notification_id)
            }
            return .creatorCircleJoinDecision(CircleJoinDecisionNoticeTarget(
                notificationID: notification_id, expectedCircleID: circleID, decision: .approved
            ))
        }
        if event_type == .contractForReview {
            guard role == .creator, anchor.count == 2,
                  anchor[1] == "deal-agreement", parts.count == 1,
                  path.count == 3, path[0].isEmpty, path[1] == "deals",
                  let dealID = exactID(path[2]), dealID == deal_id,
                  campaign_id != nil else { return nil }
            return .creatorContractReview(dealID: dealID)
        }
        if event_type == .contractWithdrawnPreStart {
            guard role == .creator, anchor.count == 1, parts.count == 1,
                  path.count == 4, path[0].isEmpty, path[1] == "deals",
                  let targetDealID = exactID(path[2]), path[3] == "messages",
                  targetDealID == deal_id, source_message_id == targetDealID,
                  let campaignID = campaign_id else { return nil }
            return .creatorWithdrawnDeal(dealID: targetDealID, campaignID: campaignID)
        }
        if event_type == .creatorContractSigned {
            let emptyID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            let queryItems = parts.count == 2
                ? parts[1].split(separator: "&", omittingEmptySubsequences: false)
                : []
            guard role == .brand, anchor.count == 1, parts.count == 2,
                  path.count == 3, path[0].isEmpty,
                  path[1] == "brand", path[2] == "contracts",
                  queryItems.count == 2,
                  queryItems[0].hasPrefix("workspace="),
                  queryItems[1].hasPrefix("deal="),
                  let workspaceID = exactID(queryItems[0].dropFirst("workspace=".count)),
                  let targetDealID = exactID(queryItems[1].dropFirst("deal=".count)),
                  targetDealID == deal_id, source_message_id != emptyID,
                  campaign_id != nil else { return nil }
            return .brandContract(dealID: targetDealID, workspaceID: workspaceID)
        }
        if event_type == .brandOutreach {
            let emptyID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            guard role == .creator, anchor.count == 1, parts.count == 1,
                  path.count == 2, path[0].isEmpty, path[1] == "deals",
                  let targetDealID = deal_id, campaign_id != nil,
                  source_message_id != emptyID,
                  source_message_id != targetDealID else { return nil }
            return .creatorOutreachOffer(dealID: targetDealID)
        }
        guard anchor.count == 1 else { return nil }
        switch role {
        case .creator:
            guard event_type != .campaignOutreachResponse, event_type != .campaignPostLinked else { return nil }
            if event_type == .creatorFriendMessage {
                let emptyID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
                guard parts.count == 1, path.count == 7, path[0].isEmpty,
                      path[1] == "app", path[2] == "creator",
                      path[3] == "community", path[4] == "friends",
                      let profileID = exactID(path[5]), path[6] == "messages",
                      campaign_id == nil, deal_id == nil, profileID != emptyID,
                      notification_id != emptyID, source_message_id != emptyID else { return nil }
                return .creatorFriendMessage(
                    profileID: profileID, notificationID: notification_id, messageID: source_message_id
                )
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
            guard event_type != .newApplication, event_type != .applicationWithdrawn,
                  parts.count == 1, path.count == 4, path[0].isEmpty,
                  path[1] == "deals", let id = exactID(path[2]),
                  id == deal_id else { return nil }
            if path[3] == "messages", event_type == .privateMessage {
                guard let campaignID = campaign_id else { return nil }
                return .dealMessage(DealMessageNoticeTarget(
                    notificationID: notification_id, dealID: id, campaignID: campaignID,
                    messageID: source_message_id, workspaceID: nil
                ))
            }
            if path[3] == "room" {
                guard let campaignID = campaign_id else { return nil }
                if event_type == .applicationAccepted {
                    return .creatorRoom(campaignID: campaignID, dealID: id)
                }
                return roomMessageTarget(campaignID: campaignID, dealID: id, workspaceID: nil)
            }
        case .brand:
            guard event_type != .applicationAccepted, parts.count == 2,
                  parts[1].hasPrefix("workspace="),
                  let workspaceID = exactID(parts[1].dropFirst("workspace=".count)),
                  path[0].isEmpty, path.count >= 4,
                  path[1] == "brand" else { return nil }
            if event_type == .campaignDeadline {
                guard anchor.count == 1, path.count == 5, path[2] == "campaigns",
                      path[4] == "applicants", deal_id == nil,
                      let notificationCampaignID = campaign_id,
                      let targetCampaignID = exactID(path[3]),
                      targetCampaignID == notificationCampaignID,
                      source_message_id == notificationCampaignID else { return nil }
                return .brandCampaignDeadline(
                    campaignID: targetCampaignID, workspaceID: workspaceID
                )
            }
            if event_type == .campaignPostLinked {
                guard anchor.count == 1, path.count == 4, path[2] == "inbox",
                      let targetDealID = exactID(path[3]),
                      targetDealID == deal_id, campaign_id != nil,
                      source_message_id.uuidString.lowercased() !=
                        "00000000-0000-0000-0000-000000000000" else {
                    return nil
                }
                return .brandCampaignPostLink(
                    dealID: targetDealID, workspaceID: workspaceID, notificationID: notification_id
                )
            }
            if event_type == .campaignOutreachResponse {
                guard path.count == 4, path[2] == "inbox",
                      let targetDealID = exactID(path[3]),
                      targetDealID == deal_id, campaign_id != nil else { return nil }
                return .brandMessage(dealID: targetDealID, workspaceID: workspaceID)
            }
            if event_type == .newApplication || event_type == .applicationWithdrawn {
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
                guard let campaignID = campaign_id else { return nil }
                return .dealMessage(DealMessageNoticeTarget(
                    notificationID: notification_id, dealID: id, campaignID: campaignID,
                    messageID: source_message_id, workspaceID: workspaceID
                ))
            }
            if path.count == 5, path[3] == "room", deal_id == nil,
               let notificationCampaignID = campaign_id,
               let id = exactID(path[4]), id == notificationCampaignID {
                return roomMessageTarget(campaignID: id, dealID: nil, workspaceID: workspaceID)
            }
        }
        return nil
    }

    private func roomMessageTarget(
        campaignID: UUID, dealID: UUID?, workspaceID: UUID?
    ) -> CosignNotificationTarget? {
        let channel: String
        switch event_type {
        case .campaignRoomMessage: channel = "main"
        case .campaignAnnouncement: channel = "announcement"
        default: return nil
        }
        return .campaignRoomMessage(CampaignRoomMessageNoticeTarget(
            notificationID: notification_id, campaignID: campaignID, messageID: source_message_id,
            dealID: dealID, workspaceID: workspaceID, channel: channel
        ))
    }
}

enum InAppNotificationCompatibilityPolicy {
    /// Unknown future events are safe to display as generic activity, but only
    /// rows with a known, role-validated target may open an app destination.
    static func canDisplay(_ row: InAppNotificationRow, for role: CosignNotificationRole) -> Bool {
        row.event_type == .unsupported || row.target(for: role) != nil
    }
}

enum InAppNotificationInteractionPolicy {
    struct QueuedOpen {
        let notificationID: UUID
        let ownerID: UUID
        let target: CosignNotificationTarget

        func resolve(
            in rows: [InAppNotificationRow], ownerID: UUID?,
            role: CosignNotificationRole, release: ReleaseDestinations?
        ) -> InAppNotificationRow? {
            guard self.ownerID == ownerID,
                  let row = rows.first(where: { $0.id == notificationID }),
                  InAppNotificationInteractionPolicy.openTarget(row, for: role, release: release) == target
            else { return nil }
            return row
        }
    }

    struct ReleaseDestinations {
        let marketplace: Bool
        let dealCommunication: Bool
        let support: Bool
        let deliverables: Bool
        let agreements: Bool
        let completion: Bool
        let creatorFriends: Bool
        let creatorCircles: Bool
        let walletHistory: Bool

        init(
            marketplace: Bool, dealCommunication: Bool, support: Bool,
            deliverables: Bool = false, agreements: Bool = false, completion: Bool = false,
            creatorFriends: Bool = false, creatorCircles: Bool = false, walletHistory: Bool = false
        ) {
            self.marketplace = marketplace
            self.dealCommunication = dealCommunication
            self.support = support
            self.deliverables = deliverables
            self.agreements = agreements
            self.completion = completion
            self.creatorFriends = creatorFriends
            self.creatorCircles = creatorCircles
            self.walletHistory = walletHistory
        }

        func allows(_ target: CosignNotificationTarget) -> Bool {
            switch target {
            case .creatorApplicationUnderReview, .creatorApplicationPassed, .creatorOutreachOffer,
                 .brandApplication, .creatorCampaignDeadline, .brandCampaignDeadline:
                marketplace
            case .dealMessage, .campaignRoomMessage, .creatorRoom, .brandMessage, .creatorWithdrawnDeal:
                dealCommunication
            case .supportTicket:
                support
            case .creatorDeliverable, .brandDeliverable, .brandCampaignPostLink:
                deliverables
            case .creatorContractReview, .brandContract:
                agreements
            case .brandCompletion, .creatorCompletionApproved, .creatorCompletionDispute, .brandCompletionDispute:
                completion
            case .creatorFriendMessage, .creatorFriendRequest, .creatorFriendAccepted:
                creatorFriends
            case .creatorCircleInvite, .creatorCircleMention, .creatorCircleJoinRequest, .creatorCircleJoinDecision:
                creatorCircles
            case .creatorWallet:
                walletHistory
            }
        }
    }

    /// Keep activity readable and markable even when its destination is unavailable.
    static func openTarget(
        _ row: InAppNotificationRow, for role: CosignNotificationRole, release: ReleaseDestinations? = nil
    ) -> CosignNotificationTarget? {
        guard let target = row.target(for: role), release?.allows(target) != false else { return nil }
        return target
    }
}

struct InAppNotificationCursor: Equatable {
    let createdAt: String
    let notificationID: UUID
}

struct InAppNotificationPage {
    let notifications: [InAppNotificationRow]
    let nextCursor: InAppNotificationCursor?
}

enum InAppNotificationPagePolicy {
    struct Key: Comparable {
        let date: Date
        let id: UUID

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    static func timestamp(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    static func key(_ cursor: InAppNotificationCursor) throws -> Key {
        guard let date = timestamp(cursor.createdAt) else { throw InAppNotificationsError.invalidPage }
        return Key(date: date, id: cursor.notificationID)
    }

    @MainActor static func refreshedSnapshot(
        through boundary: InAppNotificationCursor?,
        fetchPage: @MainActor (InAppNotificationCursor?) async throws -> InAppNotificationPage
    ) async throws -> InAppNotificationPage {
        try Task.checkCancellation()
        let first = try await fetchPage(nil)
        var notifications = first.notifications
        var cursor = first.nextCursor
        var seen = Set(notifications.map(\.id))
        let cutoff = try boundary.map { try key($0) }

        while let cutoff, let before = cursor, cutoff < (try key(before)) {
            try Task.checkCancellation()
            let page = try await fetchPage(before)
            guard page.nextCursor != before,
                  page.notifications.allSatisfy({ seen.insert($0.id).inserted }) else {
                throw InAppNotificationsError.mismatchedResult
            }
            let retained = try page.notifications.prefix { try key($0.pageCursor) >= cutoff }
            notifications.append(contentsOf: retained)
            if retained.count < page.notifications.count {
                // The remainder is available via Load more using the last displayed row.
                cursor = notifications.last?.pageCursor
                break
            }
            cursor = page.nextCursor
        }
        try Task.checkCancellation()
        return InAppNotificationPage(notifications: notifications, nextCursor: cursor)
    }
}

struct CircleJoinDecisionNoticeRecord: Decodable {
    let notification_id: UUID
    let circle_id: UUID?
    let decision: CircleJoinDecisionNoticeTarget.Decision
    let decided_at: String
    let circle_name: String?
    let can_open_circle: Bool

    var decisionDate: Date? { DealPaymentTimestamp.date(from: decided_at) }

    static func resolve(
        _ rows: [Self], target: CircleJoinDecisionNoticeTarget
    ) throws -> Self? {
        guard let row = rows.first else { return nil }
        let nameIsValid = row.circle_name.map {
            (3...48).contains($0.unicodeScalars.count)
                && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
                && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        } ?? !row.can_open_circle
        guard rows.count == 1, row.notification_id == target.notificationID,
              (row.circle_id == nil) == (row.circle_name == nil),
              row.circle_id == nil || target.expectedCircleID == nil || row.circle_id == target.expectedCircleID,
              row.decision == target.decision, row.decisionDate != nil, nameIsValid else {
            throw InAppNotificationsError.mismatchedResult
        }
        return row
    }
}

struct CreatorCompletionApprovalNoticeRecord: Decodable {
    let notification_id: UUID
    let deal_id: UUID
    let completion_request_id: UUID
    let contract_version: Int
    let approved_at: String
    let payment_blocker: String?

    var approvedDate: Date? { InAppNotificationPagePolicy.timestamp(approved_at) }

    static func resolve(_ rows: [Self], target: CreatorCompletionApprovalNoticeTarget) throws -> Self? {
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.notification_id == target.notificationID,
              row.deal_id == target.dealID, row.completion_request_id == target.completionRequestID,
              row.contract_version > 0, row.approvedDate != nil,
              row.payment_blocker == nil || row.payment_blocker == "unsupported_contract_payment_terms" else {
            throw InAppNotificationsError.mismatchedResult
        }
        return row
    }
}

struct CreatorWalletNoticeRecord: Decodable {
    enum PayoutState: String, Decodable {
        case notStarted = "not_started"
        case processing, pending, paid, failed, cancelled

        var title: String {
            switch self {
            case .notStarted: "Requested"
            case .processing: "Processing"
            case .pending: "Pending"
            case .paid: "Paid"
            case .failed: "Needs attention"
            case .cancelled: "Cancelled"
            }
        }
    }

    let event_type: CosignNotificationEvent
    let currency_code: String
    let amount_minor: Int64
    let occurred_at: String
    let payout_state: PayoutState?
    let deal_id: UUID?

    var notificationDate: Date? { DealPaymentTimestamp.date(from: occurred_at) }

    static func resolve(
        _ rows: [Self], expectedEvent: CosignNotificationEvent
    ) throws -> Self? {
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.event_type == expectedEvent,
              (1...PaymentLifecycle.maximumSafeMinorUnits).contains(row.amount_minor),
              row.currency_code.utf8.count == 3,
              row.currency_code.utf8.allSatisfy({ (65...90).contains($0) }),
              row.notificationDate != nil else { throw InAppNotificationsError.mismatchedResult }
        switch row.event_type {
        case .paymentAvailable:
            guard row.payout_state == nil else { throw InAppNotificationsError.mismatchedResult }
        case .creatorPayoutPaid, .creatorPayoutFailed:
            guard row.payout_state != nil, row.deal_id == nil else {
                throw InAppNotificationsError.mismatchedResult
            }
        default:
            throw InAppNotificationsError.mismatchedResult
        }
        return row
    }
}

enum InAppNotificationsError: Error {
    case invalidPage
    case mismatchedResult
    case ownerChanged
}

enum InAppNotificationRequestPolicy {
    static func accepts(requestGeneration: Int, currentGeneration: Int) -> Bool {
        requestGeneration == currentGeneration
    }

    static func mayApplyReadFailure(
        notificationID: UUID, requestGeneration: Int, currentGeneration: Int,
        currentUnreadIDs: Set<UUID>
    ) -> Bool {
        accepts(requestGeneration: requestGeneration, currentGeneration: currentGeneration) &&
            currentUnreadIDs.contains(notificationID)
    }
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

private struct CreatorCompletionApprovalNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_deal_id: UUID
    let p_completion_request_id: UUID
}

private struct NotificationBatchReadParameters: Encodable {
    let p_role: CosignNotificationRole
    let p_notification_ids: [UUID]
}

struct InAppNotificationReadReceipt: Decodable {
    let notification_id: UUID
    let read_at: String

    static func verified(
        _ receipts: [Self], requestedIDs: Set<UUID>
    ) throws -> [UUID: String] {
        var confirmed: [UUID: String] = [:]
        for receipt in receipts {
            guard requestedIDs.contains(receipt.notification_id),
                  confirmed[receipt.notification_id] == nil,
                  InAppNotificationPagePolicy.timestamp(receipt.read_at) != nil else {
                throw InAppNotificationsError.mismatchedResult
            }
            confirmed[receipt.notification_id] = receipt.read_at
        }
        return confirmed
    }
}

private struct DealMessageNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_deal_id: UUID
    let p_campaign_id: UUID
    let p_message_id: UUID
    let p_role: CosignNotificationRole
    let p_workspace_id: UUID?
}

private struct BrandDeliverableNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_workspace_id: UUID
    let p_deal_id: UUID
    let p_deliverable_id: UUID
}

struct DealMessageNoticeRecord: Decodable {
    let message_id: UUID
    let body: String
    let sent_at: String
    let campaign_title: String?
}

private struct CampaignRoomMessageNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_campaign_id: UUID
    let p_message_id: UUID
    let p_channel: String
    let p_deal_id: UUID?
    let p_workspace_id: UUID?
}

struct CampaignRoomMessageNoticeRecord: Decodable {
    let message_id: UUID
    let channel: String
    let body: String
    let sent_at: String
    let sender_role: String
}

private struct FriendMessageNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_profile_id: UUID
    let p_message_id: UUID
}

struct FriendMessageNoticeRecord: Decodable {
    let message_id: UUID
    let profile_id: UUID
    let body: String
    let sent_at: String
    let sender_display_name: String
}

// Migrations thirty-one and thirty-two are hosted. The server rechecks
// the recipient's current deal party or active Brand membership on each read.
// The notification table intentionally has no authenticated SELECT grant.
// Realtime sends an empty owner-scoped Broadcast invalidation; clients refetch
// through these RPCs, which continue to enforce recipient and role access.
enum InAppNotificationsService {
    static let readBatchLimit = 100

    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let sessionID: UUID?
    }

    static func list(
        role: CosignNotificationRole, expectedOwnerID: UUID,
        before: InAppNotificationCursor? = nil, limit: Int = 20
    ) async throws -> InAppNotificationPage {
        guard (1...49).contains(limit),
              before.map({ validTimestamp($0.createdAt) }) ?? true else {
            throw InAppNotificationsError.invalidPage
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [InAppNotificationRow] = try await context.requestClient
            .rpc("list_my_in_app_notifications_for_role", params:
                NotificationListParameters(
                    p_role: role, p_before_at: before?.createdAt,
                    p_before_id: before?.notificationID, p_limit: limit + 1
                ))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        let keys = try rows.map { try InAppNotificationPagePolicy.key($0.pageCursor) }
        let boundary = try before.map { try InAppNotificationPagePolicy.key($0) }
        guard rows.count <= limit + 1,
              Set(rows.map(\.notification_id)).count == rows.count,
              zip(keys, keys.dropFirst()).allSatisfy({ $0.0 > $0.1 }),
              boundary.map({ boundary in keys.allSatisfy { $0 < boundary } }) ?? true,
              rows.allSatisfy({ row in
                  InAppNotificationCompatibilityPolicy.canDisplay(row, for: role) &&
                      (row.read_at.map(validTimestamp) ?? true)
              }) else { throw InAppNotificationsError.mismatchedResult }
        let notifications = Array(rows.prefix(limit))
        let next = rows.count > limit ? notifications.last?.pageCursor : nil
        return InAppNotificationPage(notifications: notifications, nextCursor: next)
    }

    static func unreadCount(
        role: CosignNotificationRole, expectedOwnerID: UUID
    ) async throws -> Int {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let count: Int = try await context.requestClient
            .rpc("count_my_unread_in_app_notifications_for_role", params:
                NotificationCountParameters(p_role: role))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard count >= 0 else { throw InAppNotificationsError.mismatchedResult }
        return count
    }

    /// Returns the authenticated owner's unread count across Creator and Brand
    /// feeds for the single iOS app icon badge. The role-specific bell continues
    /// to use `unreadCount(role:)` so each workspace stays correctly scoped.
    static func totalUnreadCount(expectedOwnerID: UUID) async throws -> Int {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let creatorCount: Int = try await context.requestClient
            .rpc("count_my_unread_in_app_notifications_for_role", params:
                NotificationCountParameters(p_role: .creator))
            .execute().value
        let brandCount: Int = try await context.requestClient
            .rpc("count_my_unread_in_app_notifications_for_role", params:
                NotificationCountParameters(p_role: .brand))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard creatorCount >= 0, brandCount >= 0 else {
            throw InAppNotificationsError.mismatchedResult
        }
        let (count, overflow) = creatorCount.addingReportingOverflow(brandCount)
        guard !overflow else { throw InAppNotificationsError.mismatchedResult }
        return count
    }

    static func markRead(id: UUID, expectedOwnerID: UUID) async throws -> String {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        return try await markRead(id: id, context: context)
    }

    static func markLoadedRead(
        ids: [UUID], role: CosignNotificationRole, expectedOwnerID: UUID
    ) async throws -> [UUID: String] {
        let requestedIDs = Set(ids)
        guard (1...readBatchLimit).contains(ids.count), requestedIDs.count == ids.count else {
            throw InAppNotificationsError.mismatchedResult
        }
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        do {
            let receipts: [InAppNotificationReadReceipt] = try await context.requestClient
                .rpc("mark_my_in_app_notifications_read", params: NotificationBatchReadParameters(
                    p_role: role, p_notification_ids: ids
                ))
                .execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return try InAppNotificationReadReceipt.verified(receipts, requestedIDs: requestedIDs)
        } catch let error as PostgrestError where error.code == "PGRST202" {
            // Older deployments still support the exact per-notification action.
            var confirmed: [UUID: String] = [:]
            for id in ids {
                try Task.checkCancellation()
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                do {
                    confirmed[id] = try await markRead(id: id, context: context)
                } catch {
                    try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                }
            }
            return confirmed
        }
    }

    private static func markRead(id: UUID, context: OwnerRequestContext) async throws -> String {
        let readAt: String = try await context.requestClient
            .rpc("mark_my_in_app_notification_read", params:
                NotificationReadParameters(p_notification_id: id))
            .execute().value
        try verifyOwner(context, expectedOwnerID: context.ownerID)
        guard validTimestamp(readAt) else {
            throw InAppNotificationsError.mismatchedResult
        }
        return readAt
    }

    static func circleJoinDecisionNoticeRecord(
        target: CircleJoinDecisionNoticeTarget, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CircleJoinDecisionNoticeRecord? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedSession.ownerID)
        try verifyNoticeSession(context, expectedSession: expectedSession)
        let rows: [CircleJoinDecisionNoticeRecord]
        do {
            rows = try await context.requestClient
                .rpc("get_my_creator_circle_join_decision_notice", params:
                    NotificationReadParameters(p_notification_id: target.notificationID))
                .execute().value
        } catch {
            try verifyNoticeSession(context, expectedSession: expectedSession)
            throw error
        }
        try verifyNoticeSession(context, expectedSession: expectedSession)
        return try CircleJoinDecisionNoticeRecord.resolve(rows, target: target)
    }

    static func walletNoticeRecord(
        notificationID: UUID, expectedEvent: CosignNotificationEvent, expectedOwnerID: UUID
    ) async throws -> CreatorWalletNoticeRecord? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorWalletNoticeRecord] = try await context.requestClient
            .rpc("get_my_creator_wallet_notice_record", params:
                NotificationReadParameters(p_notification_id: notificationID))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return try CreatorWalletNoticeRecord.resolve(rows, expectedEvent: expectedEvent)
    }

    static func creatorCompletionApprovalNoticeRecord(
        target: CreatorCompletionApprovalNoticeTarget, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorCompletionApprovalNoticeRecord? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedSession.ownerID)
        try verifyNoticeSession(context, expectedSession: expectedSession)
        let rows: [CreatorCompletionApprovalNoticeRecord] = try await context.requestClient
            .rpc("get_my_creator_completion_approval_notice_record", params: CreatorCompletionApprovalNoticeParameters(
                p_notification_id: target.notificationID, p_deal_id: target.dealID,
                p_completion_request_id: target.completionRequestID
            ))
            .execute().value
        try verifyNoticeSession(context, expectedSession: expectedSession)
        return try CreatorCompletionApprovalNoticeRecord.resolve(rows, target: target)
    }

    private static func verifyNoticeSession(
        _ context: OwnerRequestContext, expectedSession: EmailRecoverySessionPolicy.Identity
    ) throws {
        guard !Task.isCancelled, context.ownerID == expectedSession.ownerID,
              let sessionID = expectedSession.sessionID, context.sessionID == sessionID,
              context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession else {
            throw InAppNotificationsError.ownerChanged
        }
    }

    static func dealMessageNoticeRecord(
        target: DealMessageNoticeTarget, expectedOwnerID: UUID
    ) async throws -> DealMessageNoticeRecord? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [DealMessageNoticeRecord] = try await context.requestClient
            .rpc("get_my_deal_message_notice", params: DealMessageNoticeParameters(
                p_notification_id: target.notificationID, p_deal_id: target.dealID,
                p_campaign_id: target.campaignID, p_message_id: target.messageID,
                p_role: target.role, p_workspace_id: target.workspaceID
            ))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1 else { throw InAppNotificationsError.mismatchedResult }
        guard let record = rows.first else { return nil }
        guard record.message_id == target.messageID, validTimestamp(record.sent_at),
              (1...4000).contains(record.body.unicodeScalars.count) else {
            throw InAppNotificationsError.mismatchedResult
        }
        return record
    }

    static func canOpenBrandDeliverableNotice(
        target: BrandDeliverableNoticeTarget, expectedOwnerID: UUID
    ) async throws -> Bool {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let authorized: Bool = try await context.requestClient
            .rpc("can_open_my_brand_deliverable_notice", params: BrandDeliverableNoticeParameters(
                p_notification_id: target.notificationID, p_workspace_id: target.workspaceID,
                p_deal_id: target.dealID, p_deliverable_id: target.deliverableID
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return authorized
    }

    static func friendMessageNoticeRecord(
        profileID: UUID, notificationID: UUID, messageID: UUID, expectedOwnerID: UUID
    ) async throws -> FriendMessageNoticeRecord? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [FriendMessageNoticeRecord] = try await context.requestClient
            .rpc("get_my_creator_friend_message_notice", params: FriendMessageNoticeParameters(
                p_notification_id: notificationID, p_profile_id: profileID, p_message_id: messageID
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1 else { throw InAppNotificationsError.mismatchedResult }
        guard let record = rows.first else { return nil }
        guard record.profile_id == profileID, record.message_id == messageID,
              validTimestamp(record.sent_at), (1...4000).contains(record.body.unicodeScalars.count) else {
            throw InAppNotificationsError.mismatchedResult
        }
        return record
    }

    static func campaignRoomMessageNoticeRecord(
        target: CampaignRoomMessageNoticeTarget, expectedOwnerID: UUID
    ) async throws -> CampaignRoomMessageNoticeRecord? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CampaignRoomMessageNoticeRecord] = try await context.requestClient
            .rpc("get_my_campaign_room_message_notice", params: CampaignRoomMessageNoticeParameters(
                p_notification_id: target.notificationID,
                p_campaign_id: target.campaignID, p_message_id: target.messageID,
                p_channel: target.channel, p_deal_id: target.dealID, p_workspace_id: target.workspaceID
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1 else { throw InAppNotificationsError.mismatchedResult }
        guard let record = rows.first else { return nil }
        guard record.message_id == target.messageID, record.channel == target.channel,
              ["creator", "brand"].contains(record.sender_role),
              validTimestamp(record.sent_at), (1...4000).contains(record.body.unicodeScalars.count) else {
            throw InAppNotificationsError.mismatchedResult
        }
        return record
    }

    private static func validTimestamp(_ value: String) -> Bool {
        InAppNotificationPagePolicy.timestamp(value) != nil
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw InAppNotificationsError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = OwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id,
            sessionID: EmailAuthService.recoveryIdentity(session).sessionID
        )
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifyOwner(
        _ context: OwnerRequestContext, expectedOwnerID: UUID
    ) throws {
        let activeOwnerID = context.authClient.auth.currentSession?.user.id
        guard context.ownerID == expectedOwnerID && activeOwnerID == expectedOwnerID else {
            throw InAppNotificationsError.ownerChanged
        }
    }

}

/// Mirrors the server's all-role unread count into the iOS app icon badge.
/// Every update is tied to the owner that initiated it so an account switch or
/// a slow earlier response cannot publish another owner's count.
@MainActor
enum NativeApplicationBadgeCoordinator {
    private static var generation = 0

    static func refresh(expectedOwnerID: UUID) {
        generation += 1
        let requestGeneration = generation

        Task { @MainActor in
            guard isCurrentOwner(expectedOwnerID) else { return }
            do {
                let unreadCount = try await InAppNotificationsService.totalUnreadCount(
                    expectedOwnerID: expectedOwnerID)
                guard requestGeneration == generation,
                      isCurrentOwner(expectedOwnerID) else { return }

                let settings = await UNUserNotificationCenter.current().notificationSettings()
                guard requestGeneration == generation,
                      isCurrentOwner(expectedOwnerID),
                      let badgeCount = NativeApplicationBadgePolicy.displayedCount(
                          unreadCount: unreadCount,
                          badgePermissionEnabled: settings.badgeSetting == .enabled
                      ) else { return }
                try? await UNUserNotificationCenter.current().setBadgeCount(badgeCount)
            } catch {
                // Keep the last confirmed system badge during transient network
                // failures; the active notification feed retries on refresh.
            }
        }
    }

    static func clear() {
        generation += 1
        let requestGeneration = generation
        Task { @MainActor in
            guard requestGeneration == generation else { return }
            try? await UNUserNotificationCenter.current().setBadgeCount(0)
        }
    }

    private static func isCurrentOwner(_ expectedOwnerID: UUID) -> Bool {
        guard let client = try? CosignBackend.client else { return false }
        return client.auth.currentSession?.user.id == expectedOwnerID
    }
}
