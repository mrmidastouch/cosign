import Foundation
import Security
import Supabase

enum CreatorCircleFocus: String, CaseIterable, Decodable, Encodable, Identifiable, Hashable {
    case shop
    case ugc
    case meta
    case all
    case other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .shop: "Shop"
        case .ugc: "UGC"
        case .meta: "Meta"
        case .all: "All creator work"
        case .other: "Other"
        }
    }
}

enum CreatorCircleVisibility: String, Decodable, Encodable, Hashable {
    case `public`
    case `private`
}

enum CreatorCircleRole: String, Decodable, Encodable, Hashable {
    case owner
    case moderator
    case member
}

struct CreatorCircleAccess: Decodable {
    let milestones_completed: Int
    let milestones_total: Int
    let join_unlocked: Bool
    let create_unlocked: Bool
    let configuration_available: Bool

    var isValid: Bool {
        milestones_completed >= 0 && milestones_total >= milestones_completed
            && configuration_available == (milestones_total > 0)
    }
}

struct CreatorCircle: Decodable, Identifiable {
    let circle_id: UUID
    let name: String
    let focus: CreatorCircleFocus
    let other_focus: String?
    let purpose: String
    let visibility: CreatorCircleVisibility
    let invite_policy: String
    let member_count: Int
    let my_state: String?
    let my_role: CreatorCircleRole?
    let can_join: Bool

    var id: UUID { circle_id }
    var isValid: Bool {
        (3...48).contains(name.count) && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(name) && (1...240).contains(purpose.count)
            && purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(purpose) && member_count >= 1
            && member_count <= 500
            && ["managers_only", "members"].contains(invite_policy)
            && (my_state == nil || ["member", "invited"].contains(my_state!))
            && (visibility != .private || !can_join)
            && ((focus == .other && other_focus == other_focus?.trimmingCharacters(in: .whitespacesAndNewlines)
                    && (2...60).contains((other_focus ?? "").count) && !hasControls(other_focus ?? ""))
                || (focus != .other && other_focus == nil))
    }
}

private func hasControls(_ value: String) -> Bool {
    value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
}

struct CreatorCircleInvitation: Decodable, Identifiable {
    let invitation_id: UUID
    let circle_id: UUID
    let circle_name: String
    let focus: CreatorCircleFocus
    let purpose: String
    let inviter_handle: String
    let created_at: String

    var id: UUID { invitation_id }
}

struct CreatorCircleRoom: Decodable {
    let circle_id: UUID
    let name: String
    let focus: CreatorCircleFocus
    let other_focus: String?
    let purpose: String
    let visibility: CreatorCircleVisibility
    let invite_policy: String
    let state: String
    let owner_profile_id: UUID
    let owner_handle: String
    let owner_display_name: String
    let member_count: Int

    var isValid: Bool {
        (3...48).contains(name.count) && ["active", "closed"].contains(state)
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines) && !hasControls(name)
            && (1...240).contains(purpose.count)
            && purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines) && !hasControls(purpose)
            && !owner_handle.isEmpty && !owner_display_name.isEmpty
            && ["managers_only", "members"].contains(invite_policy) && member_count >= 1
            && member_count <= 500
            && ((focus == .other && other_focus == other_focus?.trimmingCharacters(in: .whitespacesAndNewlines)
                    && (2...60).contains((other_focus ?? "").count) && !hasControls(other_focus ?? ""))
                || (focus != .other && other_focus == nil))
    }
}

struct CreatorCircleMember: Decodable, Identifiable {
    let profile_id: UUID
    let handle: String
    let display_name: String
    let avatar_path: String?
    let role: CreatorCircleRole
    let joined_at: String?

    var id: UUID { profile_id }
    var isValid: Bool {
        !handle.isEmpty && handle == handle.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(handle) && !display_name.isEmpty && !hasControls(display_name)
    }
}

struct CreatorCircleChannel: Decodable, Identifiable {
    let channel_id: UUID
    let name: String
    let kind: String
    let state: String

    var id: UUID { channel_id }
    var isValid: Bool {
        (2...32).contains(name.count)
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(name) && ["main", "announcements", "custom"].contains(kind)
            && ["active", "archived"].contains(state)
            && ((kind == "main" && name == "Main chat")
                || (kind == "announcements" && name == "Announcements")
                || (kind == "custom" && name != "Main chat" && name != "Announcements"))
    }
    var title: String { kind == "main" ? "Main chat" : kind == "announcements" ? "Announcements" : name }
}

struct CreatorCircleMessage: Decodable, Identifiable {
    let message_id: UUID
    let profile_id: UUID
    let handle: String
    let display_name: String
    let avatar_path: String?
    let body: String
    let sent_at: String
    let version: Int
    let is_redacted: Bool

    var id: UUID { message_id }
    var isValid: Bool {
        !body.isEmpty && body.count <= 1200 && version > 0 && !hasControls(body)
            && (!is_redacted || body == "[Message removed]")
            && CreatorCircleDate.isValid(sent_at)
    }
}

struct CreatorCircleMessageCursor {
    let sentAt: String
    let messageID: UUID
}

struct CreatorCircleMessagePage {
    let messages: [CreatorCircleMessage]
    let nextCursor: CreatorCircleMessageCursor?
}

enum CreatorCircleOperation: String, Codable, Hashable {
    case create
    case join
    case invite
    case respondInvitation = "respond_invite"
    case leave
    case transferOwner = "transfer_owner"
    case moderator
    case removeMember = "remove_member"
    case close
    case createChannel = "create_channel"
    case archiveChannel = "archive_channel"
    case sendMessage = "send_message"
    case redactMessage = "redact_message"
    case report
}

private enum CreatorCircleDate {
    static func isValid(_ value: String) -> Bool {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if formatter.date(from: value) != nil { return true }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) != nil
    }
}

struct CreatorCircleActionAttempt: Codable, Equatable {
    let operation: CreatorCircleOperation
    let requestID: UUID
    let circleID: UUID?
    let profileID: UUID?
    let invitationID: UUID?
    let response: String?
    let name: String?
    let focus: String?
    let otherFocus: String?
    let purpose: String?
    let visibility: String?
    let invitePolicy: String?
    let makeModerator: Bool?
    let channelID: UUID?
    let messageID: UUID?
    let body: String?
    let reason: String?
    let category: String?
    let details: String?

    static func create(
        name: String, focus: CreatorCircleFocus, otherFocus: String?, purpose: String,
        visibility: CreatorCircleVisibility, invitePolicy: String
    ) -> Self {
        Self(operation: .create, requestID: UUID(), circleID: nil, profileID: nil,
             invitationID: nil, response: nil, name: name, focus: focus.rawValue,
             otherFocus: otherFocus, purpose: purpose, visibility: visibility.rawValue,
             invitePolicy: invitePolicy, makeModerator: nil, channelID: nil,
             messageID: nil, body: nil, reason: nil, category: nil, details: nil)
    }

    static func circle(_ operation: CreatorCircleOperation, circleID: UUID) -> Self {
        Self(operation: operation, requestID: UUID(), circleID: circleID, profileID: nil,
             invitationID: nil, response: nil, name: nil, focus: nil, otherFocus: nil,
             purpose: nil, visibility: nil, invitePolicy: nil, makeModerator: nil,
             channelID: nil, messageID: nil, body: nil, reason: nil, category: nil, details: nil)
    }

    static func relation(
        _ operation: CreatorCircleOperation, circleID: UUID, profileID: UUID
    ) -> Self {
        Self(operation: operation, requestID: UUID(), circleID: circleID, profileID: profileID,
             invitationID: nil, response: nil, name: nil, focus: nil, otherFocus: nil,
             purpose: nil, visibility: nil, invitePolicy: nil, makeModerator: nil,
             channelID: nil, messageID: nil, body: nil, reason: nil, category: nil, details: nil)
    }

    static func inviteResponse(invitationID: UUID, action: String) -> Self {
        Self(operation: .respondInvitation, requestID: UUID(), circleID: nil, profileID: nil,
             invitationID: invitationID, response: action, name: nil, focus: nil,
             otherFocus: nil, purpose: nil, visibility: nil, invitePolicy: nil,
             makeModerator: nil, channelID: nil, messageID: nil, body: nil,
             reason: nil, category: nil, details: nil)
    }

    static func moderator(circleID: UUID, profileID: UUID, makeModerator: Bool) -> Self {
        Self(operation: .moderator, requestID: UUID(), circleID: circleID,
             profileID: profileID, invitationID: nil, response: nil, name: nil,
             focus: nil, otherFocus: nil, purpose: nil, visibility: nil,
             invitePolicy: nil, makeModerator: makeModerator, channelID: nil,
             messageID: nil, body: nil, reason: nil, category: nil, details: nil)
    }

    static func message(circleID: UUID, channelID: UUID, body: String) -> Self {
        Self(operation: .sendMessage, requestID: UUID(), circleID: circleID,
             profileID: nil, invitationID: nil, response: nil, name: nil,
             focus: nil, otherFocus: nil, purpose: nil, visibility: nil,
             invitePolicy: nil, makeModerator: nil, channelID: channelID,
             messageID: nil, body: body, reason: nil, category: nil, details: nil)
    }

    static func channel(circleID: UUID, name: String) -> Self {
        Self(operation: .createChannel, requestID: UUID(), circleID: circleID,
             profileID: nil, invitationID: nil, response: nil, name: name,
             focus: nil, otherFocus: nil, purpose: nil, visibility: nil,
             invitePolicy: nil, makeModerator: nil, channelID: nil,
             messageID: nil, body: nil, reason: nil, category: nil, details: nil)
    }

    static func action(
        _ operation: CreatorCircleOperation,
        circleID: UUID? = nil,
        profileID: UUID? = nil,
        invitationID: UUID? = nil,
        response: String? = nil,
        name: String? = nil,
        focus: CreatorCircleFocus? = nil,
        otherFocus: String? = nil,
        purpose: String? = nil,
        visibility: CreatorCircleVisibility? = nil,
        invitePolicy: String? = nil,
        makeModerator: Bool? = nil,
        channelID: UUID? = nil,
        messageID: UUID? = nil,
        body: String? = nil,
        reason: String? = nil,
        category: String? = nil,
        details: String? = nil
    ) -> Self {
        Self(operation: operation, requestID: UUID(), circleID: circleID,
             profileID: profileID, invitationID: invitationID, response: response,
             name: name, focus: focus?.rawValue, otherFocus: otherFocus,
             purpose: purpose, visibility: visibility?.rawValue,
             invitePolicy: invitePolicy, makeModerator: makeModerator,
             channelID: channelID, messageID: messageID, body: body,
             reason: reason, category: category, details: details)
    }
}

struct CreatorCircleActionResult {
    let circleID: UUID?
    let resourceID: UUID?
    let version: Int?
}

enum CreatorCircleServiceError: Error {
    case invalidCommand
    case invalidResult
}

private struct EmptyCircleParameters: Encodable {}
private struct CircleListParameters: Encodable { let p_limit: Int }
private struct CircleIDParameters: Encodable { let p_circle_id: UUID }
private struct CirclePageParameters: Encodable {
    let p_circle_id: UUID
    let p_limit: Int
}
private struct CircleMessagePageParameters: Encodable {
    let p_circle_id: UUID
    let p_channel_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}
private struct CreateCircleParameters: Encodable {
    let p_name: String
    let p_focus: String
    let p_other_focus: String?
    let p_purpose: String
    let p_visibility: String
    let p_invite_policy: String
    let p_request_id: UUID
}
private struct CircleRequestParameters: Encodable {
    let p_circle_id: UUID
    let p_request_id: UUID
}
private struct CircleProfileRequestParameters: Encodable {
    let p_circle_id: UUID
    let p_target_profile_id: UUID
    let p_request_id: UUID
}
private struct CircleInvitationRequestParameters: Encodable {
    let p_invitation_id: UUID
    let p_action: String
    let p_request_id: UUID
}
private struct CircleModeratorParameters: Encodable {
    let p_circle_id: UUID
    let p_target_profile_id: UUID
    let p_make_moderator: Bool
    let p_request_id: UUID
}
private struct CircleChannelNameParameters: Encodable {
    let p_circle_id: UUID
    let p_name: String
    let p_request_id: UUID
}
private struct CircleArchiveParameters: Encodable {
    let p_circle_id: UUID
    let p_channel_id: UUID
    let p_request_id: UUID
}
private struct CircleMessageParameters: Encodable {
    let p_circle_id: UUID
    let p_channel_id: UUID
    let p_body: String
    let p_request_id: UUID
}
private struct CircleRedactParameters: Encodable {
    let p_circle_id: UUID
    let p_message_id: UUID
    let p_reason: String
    let p_request_id: UUID
}
private struct CircleReportParameters: Encodable {
    let p_circle_id: UUID
    let p_target_profile_id: UUID?
    let p_message_id: UUID?
    let p_category: String
    let p_details: String
    let p_request_id: UUID
}
private struct CircleMembershipResult: Decodable {
    let circle_id: UUID
    let membership_state: String
    let membership_version: Int
}
private struct CircleMessageResult: Decodable {
    let message_id: UUID
    let sent_at: String
}

enum CreatorCirclesService {
    static func access() async throws -> CreatorCircleAccess {
        let rows: [CreatorCircleAccess] = try await CosignBackend.client
            .rpc("get_my_creator_circle_access", params: EmptyCircleParameters())
            .execute().value
        guard rows.count == 1, rows[0].isValid else { throw CreatorCircleServiceError.invalidResult }
        return rows[0]
    }

    static func directory() async throws -> [CreatorCircle] {
        let rows: [CreatorCircle] = try await CosignBackend.client
            .rpc("list_my_creator_circles", params: CircleListParameters(p_limit: 100))
            .execute().value
        guard rows.count <= 100, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func invitations() async throws -> [CreatorCircleInvitation] {
        let rows: [CreatorCircleInvitation] = try await CosignBackend.client
            .rpc("list_my_creator_circle_invitations", params: EmptyCircleParameters())
            .execute().value
        guard rows.count <= 50, rows.allSatisfy({
            CreatorCircleDate.isValid($0.created_at) && (3...48).contains($0.circle_name.count)
                && !$0.inviter_handle.isEmpty && (1...240).contains($0.purpose.count)
        }) else { throw CreatorCircleServiceError.invalidResult }
        return rows
    }

    static func room(_ circleID: UUID) async throws -> CreatorCircleRoom {
        let rows: [CreatorCircleRoom] = try await CosignBackend.client
            .rpc("get_creator_circle_room", params: CircleIDParameters(p_circle_id: circleID))
            .execute().value
        guard rows.count == 1, rows[0].circle_id == circleID, rows[0].isValid else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows[0]
    }

    static func members(_ circleID: UUID) async throws -> [CreatorCircleMember] {
        let rows: [CreatorCircleMember] = try await CosignBackend.client
            .rpc("list_creator_circle_members", params: CirclePageParameters(
                p_circle_id: circleID, p_limit: 500
            )).execute().value
        guard rows.count <= 500, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func channels(_ circleID: UUID) async throws -> [CreatorCircleChannel] {
        let rows: [CreatorCircleChannel] = try await CosignBackend.client
            .rpc("list_creator_circle_channels", params: CircleIDParameters(p_circle_id: circleID))
            .execute().value
        guard rows.count <= 20, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func messages(
        circleID: UUID, channelID: UUID, before: CreatorCircleMessageCursor? = nil
    ) async throws -> CreatorCircleMessagePage {
        let rows: [CreatorCircleMessage] = try await CosignBackend.client
            .rpc("list_creator_circle_messages", params: CircleMessagePageParameters(
                p_circle_id: circleID, p_channel_id: channelID,
                p_before_at: before?.sentAt, p_before_id: before?.messageID, p_limit: 50
            )).execute().value
        guard rows.count <= 50, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        let next = rows.count == 50 ? rows.last.map {
            CreatorCircleMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CreatorCircleMessagePage(messages: rows, nextCursor: next)
    }

    static func perform(_ attempt: CreatorCircleActionAttempt) async throws -> CreatorCircleActionResult {
        let client = try CosignBackend.client
        let requestID = attempt.requestID
        switch attempt.operation {
        case .create:
            guard let name = attempt.name, let focus = attempt.focus,
                  let purpose = attempt.purpose, let visibility = attempt.visibility,
                  let invitePolicy = attempt.invitePolicy,
                  (3...48).contains(name.count), (1...240).contains(purpose.count),
                  CreatorCircleFocus(rawValue: focus) != nil,
                  CreatorCircleVisibility(rawValue: visibility) != nil,
                  ["managers_only", "members"].contains(invitePolicy),
                  name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  !hasControls(name),
                  purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines),
                  !hasControls(purpose),
                  (focus == "other"
                    ? ((2...60).contains((attempt.otherFocus ?? "").count)
                        && attempt.otherFocus == attempt.otherFocus?.trimmingCharacters(in: .whitespacesAndNewlines)
                        && !hasControls(attempt.otherFocus ?? ""))
                    : attempt.otherFocus == nil) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let id: UUID = try await client.rpc("create_creator_circle", params: CreateCircleParameters(
                p_name: name, p_focus: focus, p_other_focus: attempt.otherFocus,
                p_purpose: purpose, p_visibility: visibility,
                p_invite_policy: invitePolicy, p_request_id: requestID
            )).execute().value
            return CreatorCircleActionResult(circleID: id, resourceID: id, version: nil)
        case .join:
            guard let circleID = attempt.circleID else { throw CreatorCircleServiceError.invalidCommand }
            let rows: [CircleMembershipResult] = try await client.rpc("join_creator_circle", params:
                CircleRequestParameters(p_circle_id: circleID, p_request_id: requestID)
            ).execute().value
            guard rows.count == 1, rows[0].circle_id == circleID,
                  rows[0].membership_state == "member", rows[0].membership_version > 0 else {
                throw CreatorCircleServiceError.invalidResult
            }
            return CreatorCircleActionResult(circleID: circleID, resourceID: nil, version: rows[0].membership_version)
        case .invite:
            guard let circleID = attempt.circleID, let profileID = attempt.profileID else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let id: UUID = try await client.rpc("invite_creator_to_circle", params:
                CircleProfileRequestParameters(p_circle_id: circleID,
                    p_target_profile_id: profileID, p_request_id: requestID)
            ).execute().value
            return CreatorCircleActionResult(circleID: circleID, resourceID: id, version: nil)
        case .respondInvitation:
            guard let invitationID = attempt.invitationID,
                  let action = attempt.response, ["accept", "decline"].contains(action) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let rows: [CircleMembershipResult] = try await client.rpc(
                "respond_to_creator_circle_invitation", params: CircleInvitationRequestParameters(
                    p_invitation_id: invitationID, p_action: action, p_request_id: requestID
                )).execute().value
            guard rows.count == 1, rows[0].membership_version > 0,
                  ["member", "left"].contains(rows[0].membership_state) else {
                throw CreatorCircleServiceError.invalidResult
            }
            return CreatorCircleActionResult(circleID: rows[0].circle_id,
                resourceID: nil, version: rows[0].membership_version)
        case .leave, .close, .transferOwner, .removeMember, .moderator:
            guard let circleID = attempt.circleID else { throw CreatorCircleServiceError.invalidCommand }
            let version: Int
            switch attempt.operation {
            case .leave:
                version = try await client.rpc("leave_creator_circle", params:
                    CircleRequestParameters(p_circle_id: circleID, p_request_id: requestID)
                ).execute().value
            case .close:
                version = try await client.rpc("close_creator_circle", params:
                    CircleRequestParameters(p_circle_id: circleID, p_request_id: requestID)
                ).execute().value
            case .transferOwner, .removeMember:
                guard let profileID = attempt.profileID else { throw CreatorCircleServiceError.invalidCommand }
                let params = CircleProfileRequestParameters(p_circle_id: circleID,
                    p_target_profile_id: profileID, p_request_id: requestID)
                version = try await client.rpc(attempt.operation == .transferOwner
                    ? "transfer_creator_circle_ownership" : "remove_creator_circle_member",
                    params: params).execute().value
            case .moderator:
                guard let profileID = attempt.profileID, let makeModerator = attempt.makeModerator else {
                    throw CreatorCircleServiceError.invalidCommand
                }
                version = try await client.rpc("set_creator_circle_moderator", params:
                    CircleModeratorParameters(p_circle_id: circleID, p_target_profile_id: profileID,
                        p_make_moderator: makeModerator, p_request_id: requestID)
                ).execute().value
            default: throw CreatorCircleServiceError.invalidCommand
            }
            guard version > 0 else { throw CreatorCircleServiceError.invalidResult }
            return CreatorCircleActionResult(circleID: circleID, resourceID: nil, version: version)
        case .createChannel:
            guard let circleID = attempt.circleID, let name = attempt.name,
                  (2...32).contains(name.count),
                  name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  !hasControls(name), name != "Main chat", name != "Announcements" else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let id: UUID = try await client.rpc("create_creator_circle_channel", params:
                CircleChannelNameParameters(p_circle_id: circleID, p_name: name, p_request_id: requestID)
            ).execute().value
            return CreatorCircleActionResult(circleID: circleID, resourceID: id, version: nil)
        case .archiveChannel:
            guard let circleID = attempt.circleID, let channelID = attempt.channelID else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let archived: Bool = try await client.rpc("archive_creator_circle_channel", params:
                CircleArchiveParameters(p_circle_id: circleID, p_channel_id: channelID,
                    p_request_id: requestID)
            ).execute().value
            guard archived else { throw CreatorCircleServiceError.invalidResult }
            return CreatorCircleActionResult(circleID: circleID, resourceID: nil, version: nil)
        case .sendMessage:
            guard let circleID = attempt.circleID, let channelID = attempt.channelID,
                  let body = attempt.body, !body.isEmpty, body == body.trimmingCharacters(in: .whitespacesAndNewlines),
                  body.count <= 1200,
                  !hasControls(body) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let rows: [CircleMessageResult] = try await client.rpc("send_creator_circle_message", params:
                CircleMessageParameters(p_circle_id: circleID, p_channel_id: channelID,
                    p_body: body, p_request_id: requestID)
            ).execute().value
            guard rows.count == 1, CreatorCircleDate.isValid(rows[0].sent_at) else {
                throw CreatorCircleServiceError.invalidResult
            }
            return CreatorCircleActionResult(circleID: circleID, resourceID: rows[0].message_id, version: nil)
        case .redactMessage:
            guard let circleID = attempt.circleID, let messageID = attempt.messageID,
                  let reason = attempt.reason, !reason.isEmpty, reason.count <= 120,
                  !hasControls(reason) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let version: Int = try await client.rpc("redact_creator_circle_message", params:
                CircleRedactParameters(p_circle_id: circleID, p_message_id: messageID,
                    p_reason: reason, p_request_id: requestID)
            ).execute().value
            guard version > 0 else { throw CreatorCircleServiceError.invalidResult }
            return CreatorCircleActionResult(circleID: circleID, resourceID: messageID, version: version)
        case .report:
            guard let circleID = attempt.circleID, let category = attempt.category,
                  let details = attempt.details, details == details.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...1200).contains(details.count),
                  !hasControls(details),
                  ["harassment", "spam", "impersonation", "unsafe_content", "other"].contains(category),
                  !(attempt.profileID != nil && attempt.messageID != nil) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let id: UUID = try await client.rpc("report_creator_circle", params:
                CircleReportParameters(p_circle_id: circleID, p_target_profile_id: attempt.profileID,
                    p_message_id: attempt.messageID, p_category: category,
                    p_details: details, p_request_id: requestID)
            ).execute().value
            return CreatorCircleActionResult(circleID: circleID, resourceID: id, version: nil)
        }
    }
}

enum CreatorCircleActionAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

enum CreatorCircleActionAttemptStore {
    private static let service = "com.cosign.creator-circle-action"

    private static func query(userID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: userID.uuidString.lowercased()]
    }

    static func load(userID: UUID) throws -> CreatorCircleActionAttempt? {
        var request = query(userID: userID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CreatorCircleActionAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(CreatorCircleActionAttempt.self, from: data) else {
            throw CreatorCircleActionAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: CreatorCircleActionAttempt, userID: UUID) throws {
        if let saved = try load(userID: userID), saved != attempt {
            throw CreatorCircleActionAttemptStoreError.invalidSavedAttempt
        }
        let data = try JSONEncoder().encode(attempt)
        let base = query(userID: userID)
        let updateStatus = SecItemUpdate(base as CFDictionary,
            [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CreatorCircleActionAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CreatorCircleActionAttemptStoreError.unavailable(addStatus)
        }
    }

    static func clear(userID: UUID) throws {
        let status = SecItemDelete(query(userID: userID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CreatorCircleActionAttemptStoreError.unavailable(status)
        }
    }
}
