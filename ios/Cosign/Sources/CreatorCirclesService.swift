import Foundation
import Security
import Supabase

enum CreatorCircleTextLimit {
    /// Matches PostgreSQL `char_length` so client validation agrees with RPCs.
    static func count(_ value: String) -> Int { value.unicodeScalars.count }
}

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

enum CreatorCircleCreateFormPolicy {
    static func sanitizePurposeInput(_ value: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            result.append(CharacterSet.controlCharacters.contains(scalar) ? " " : scalar)
        }
        return String(result)
    }

    static func isValid(
        name: String,
        focus: String,
        otherFocus: String?,
        purpose: String,
        visibility: String,
        invitePolicy: String
    ) -> Bool {
        (3...48).contains(CreatorCircleTextLimit.count(name))
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControlCharacters(name)
            && ["shop", "ugc", "meta", "all", "other"].contains(focus)
            && ["public", "private"].contains(visibility)
            && ["managers_only", "members"].contains(invitePolicy)
            && (1...240).contains(CreatorCircleTextLimit.count(purpose))
            && purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControlCharacters(purpose)
            && (focus == "other"
                ? ((2...60).contains(CreatorCircleTextLimit.count(otherFocus ?? ""))
                    && otherFocus == otherFocus?.trimmingCharacters(in: .whitespacesAndNewlines)
                    && !hasControlCharacters(otherFocus ?? ""))
                : otherFocus == nil)
    }

    private static func hasControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

enum CreatorCircleInvitePolicyUpdatePolicy {
    static func isValid(expected: String, updated: String) -> Bool {
        ["managers_only", "members"].contains(expected)
            && ["managers_only", "members"].contains(updated)
            && expected != updated
    }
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
    let private_create_unlocked: Bool
    let configuration_available: Bool

    var isValid: Bool {
        milestones_completed >= 0 && milestones_total >= milestones_completed
            && configuration_available == (milestones_total > 0)
            && (!private_create_unlocked || create_unlocked)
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
    let state: String?
    let joined_at: String?

    var id: UUID { circle_id }
    var isValid: Bool {
        (3...48).contains(CreatorCircleTextLimit.count(name)) && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(name) && (1...240).contains(CreatorCircleTextLimit.count(purpose))
            && purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(purpose) && member_count >= 1
            && member_count <= 500
            && ["managers_only", "members"].contains(invite_policy)
            && (my_state == nil || ["member", "invited", "requested"].contains(my_state!))
            && ((my_state == "member" && my_role != nil && !can_join)
                || (["invited", "requested"].contains(my_state ?? "") && my_role == nil && !can_join)
                || (my_state == nil && my_role == nil))
            && (visibility != .private || !can_join)
            && ((focus == .other && other_focus == other_focus?.trimmingCharacters(in: .whitespacesAndNewlines)
                    && (2...60).contains(CreatorCircleTextLimit.count(other_focus ?? "")) && !hasControls(other_focus ?? ""))
                || (focus != .other && other_focus == nil))
    }
}

struct CreatorJoinedCircleCursor: Equatable {
    // Keep PostgreSQL's timestamp precision when sending the cursor back.
    let joinedAt: String
    let circleID: UUID
}

struct CreatorJoinedCirclePage {
    static let size = 20
    let circles: [CreatorCircle]
    let nextCursor: CreatorJoinedCircleCursor?

    init(rows: [CreatorCircle], before: CreatorJoinedCircleCursor?) throws {
        guard rows.count <= Self.size + 1,
              Set(rows.map(\.circle_id)).count == rows.count,
              rows.allSatisfy({ row in
                  row.isValid && row.my_state == "member"
                      && (row.state == "active" || row.state == "closed")
                      && row.joined_at.map(CreatorCircleDate.isValid) == true
                      && row.circle_id != before?.circleID
              }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        circles = Array(rows.prefix(Self.size))
        if rows.count > Self.size, let last = circles.last, let joinedAt = last.joined_at {
            nextCursor = CreatorJoinedCircleCursor(joinedAt: joinedAt, circleID: last.circle_id)
        } else {
            nextCursor = nil
        }
    }
}

struct CreatorCircleDirectorySnapshot {
    let circles: [CreatorCircle]
    let searchResults: [CreatorCircle]?
    let joinedCircles: [CreatorCircle]?
    let joinedCursor: CreatorJoinedCircleCursor?
}

private func hasControls(_ value: String) -> Bool {
    value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
}

struct CreatorCircleInvitation: Decodable, Identifiable {
    let invitation_id: UUID
    let circle_id: UUID
    let circle_name: String
    let focus: CreatorCircleFocus
    let other_focus: String?
    let purpose: String
    let inviter_handle: String
    let created_at: String

    var id: UUID { invitation_id }
    var isValid: Bool {
        CreatorCircleInvitationPolicy.isValid(
            circleName: circle_name,
            focus: focus.rawValue,
            otherFocus: other_focus,
            purpose: purpose,
            inviterHandle: inviter_handle,
            createdAt: created_at
        )
    }
}

enum CreatorCircleInvitationPolicy {
    static func isValid(
        circleName: String,
        focus: String,
        otherFocus: String?,
        purpose: String,
        inviterHandle: String,
        createdAt: String
    ) -> Bool {
        (3...48).contains(CreatorCircleTextLimit.count(circleName))
            && circleName == circleName.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(circleName)
            && ["shop", "ugc", "meta", "all", "other"].contains(focus)
            && (focus == "other"
                ? ((2...60).contains(CreatorCircleTextLimit.count(otherFocus ?? ""))
                    && otherFocus == otherFocus?.trimmingCharacters(in: .whitespacesAndNewlines)
                    && !hasControls(otherFocus ?? ""))
                : otherFocus == nil)
            && (1...240).contains(CreatorCircleTextLimit.count(purpose))
            && purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(purpose)
            && (1...80).contains(CreatorCircleTextLimit.count(inviterHandle))
            && inviterHandle == inviterHandle.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(inviterHandle)
            && CreatorCircleDate.isValid(createdAt)
    }

    private static func hasControls(_ value: String) -> Bool {
        value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

struct CreatorCircleRoom: Decodable {
    let visibility_revision: UUID?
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
        (3...48).contains(CreatorCircleTextLimit.count(name)) && ["active", "closed"].contains(state)
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines) && !hasControls(name)
            && (1...240).contains(CreatorCircleTextLimit.count(purpose))
            && purpose == purpose.trimmingCharacters(in: .whitespacesAndNewlines) && !hasControls(purpose)
            && !owner_handle.isEmpty && !owner_display_name.isEmpty
            && ["managers_only", "members"].contains(invite_policy) && member_count >= 1
            && member_count <= 500
            && ((focus == .other && other_focus == other_focus?.trimmingCharacters(in: .whitespacesAndNewlines)
                    && (2...60).contains(CreatorCircleTextLimit.count(other_focus ?? "")) && !hasControls(other_focus ?? ""))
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
        guard let joined_at, CreatorCircleDate.isValid(joined_at) else { return false }
        return (1...80).contains(CreatorCircleTextLimit.count(handle))
            && handle == handle.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(handle)
            && (1...120).contains(CreatorCircleTextLimit.count(display_name))
            && display_name == display_name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(display_name)
    }
}

struct CreatorCircleJoinRequest: Decodable, Identifiable {
    let profile_id: UUID
    let handle: String
    let display_name: String
    let avatar_path: String?
    let rank_name: String
    let mutual_friend_count: Int
    let requested_at: String
    var membership_version: Int? = nil

    var id: UUID { profile_id }
    var isValid: Bool {
        isValidCircleApplicantIdentity(handle: handle, displayName: display_name)
            && (1...40).contains(CreatorCircleTextLimit.count(rank_name))
            && rank_name == rank_name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(rank_name)
            && mutual_friend_count >= 0 && CreatorCircleDate.isValid(requested_at)
            && (membership_version.map { $0 > 0 } ?? true)
    }
}

struct CreatorCircleNotifiedJoinRequest: Decodable {
    let profile_id: UUID
    let display_name: String
    let handle: String
    let membership_version: Int

    var isValid: Bool {
        membership_version > 0 && isValidCircleApplicantIdentity(handle: handle, displayName: display_name)
    }
}

private func isValidCircleApplicantIdentity(handle: String, displayName: String) -> Bool {
    (1...80).contains(CreatorCircleTextLimit.count(handle))
        && handle == handle.trimmingCharacters(in: .whitespacesAndNewlines)
        && !hasControls(handle)
        && (1...120).contains(CreatorCircleTextLimit.count(displayName))
        && displayName == displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        && !hasControls(displayName)
}

struct CreatorCircleJoinRequestCursor: Equatable {
    let requestedAt: String
    let profileID: UUID
}

struct CreatorCircleJoinRequestPage {
    static let size = 20
    let requests: [CreatorCircleJoinRequest]
    let nextCursor: CreatorCircleJoinRequestCursor?

    init(rows: [CreatorCircleJoinRequest], after: CreatorCircleJoinRequestCursor?, legacy: Bool = false) throws {
        let limit = legacy ? 100 : Self.size
        guard rows.count <= limit + (legacy ? 0 : 1),
              Set(rows.map(\.profile_id)).count == rows.count,
              rows.allSatisfy({
                  $0.isValid
                      && (legacy || $0.membership_version != nil)
              }) else { throw CreatorCircleServiceError.invalidResult }
        if !legacy {
            let keys = rows.compactMap { row in
                CreatorCircleDate.orderingDate(row.requested_at).map { ($0, row.profile_id.uuidString) }
            }
            guard keys.count == rows.count,
                  zip(keys, keys.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else {
                throw CreatorCircleServiceError.invalidResult
            }
            if let after {
                guard let boundary = CreatorCircleDate.orderingDate(after.requestedAt),
                      keys.allSatisfy({ $0 > (boundary, after.profileID.uuidString) }) else {
                    throw CreatorCircleServiceError.invalidResult
                }
            }
        }
        requests = Array(rows.prefix(limit))
        if rows.count > limit, let last = requests.last {
            nextCursor = CreatorCircleJoinRequestCursor(
                requestedAt: last.requested_at, profileID: last.profile_id
            )
        } else {
            nextCursor = nil
        }
    }
}

struct CreatorCircleChannel: Decodable, Identifiable {
    let channel_id: UUID
    let name: String
    let kind: String
    let state: String

    var id: UUID { channel_id }
    var isValid: Bool {
        (2...32).contains(CreatorCircleTextLimit.count(name))
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !hasControls(name) && ["main", "announcements", "custom"].contains(kind)
            && ["active", "archived"].contains(state)
            && ((kind == "main" && name == "Main chat")
                || (kind == "announcements" && name == "Announcements")
                || (kind == "custom" && name != "Main chat" && name != "Announcements"))
    }
    var title: String { kind == "main" ? "Main chat" : kind == "announcements" ? "Announcements" : name }
}

struct CreatorCircleRoomAccess: Decodable {
    let room: CreatorCircleRoom
    let viewer_role: CreatorCircleRole
    let channels: [CreatorCircleChannel]

    func isValid(for circleID: UUID) -> Bool {
        room.circle_id == circleID && room.isValid && channels.count <= 20
            && channels.allSatisfy { $0.isValid && (viewer_role != .member || $0.state == "active") }
            && Set(channels.map(\.channel_id)).count == channels.count
    }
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
        !body.isEmpty && CreatorCircleTextLimit.count(body) <= 1200 && version > 0 && !hasControls(body)
            && (!is_redacted || body == "[Message removed]")
            && CreatorCircleDate.isValid(sent_at)
    }
}

struct CreatorCircleMessageCursor {
    let sentAt: String
    let messageID: UUID
}

struct CreatorCircleMentionMessage: Decodable {
    let message_id: UUID
    let display_name: String
    let body: String
    let sent_at: String

    func isValid(for messageID: UUID) -> Bool {
        message_id == messageID && !body.isEmpty && CreatorCircleTextLimit.count(body) <= 1200
            && !hasControls(body) && CreatorCircleDate.isValid(sent_at)
    }
}

struct CreatorCircleMessagePage {
    let messages: [CreatorCircleMessage]
    let nextCursor: CreatorCircleMessageCursor?
}

enum CreatorCircleOperation: String, Codable, Hashable {
    case create
    case join
    case respondJoinRequest = "respond_join_request"
    case invite
    case respondInvitation = "respond_invite"
    case leave
    case transferOwner = "transfer_owner"
    case moderator
    case updateInvitePolicy = "update_invite_policy"
    case removeMember = "remove_member"
    case close
    case createChannel = "create_channel"
    case archiveChannel = "archive_channel"
    case sendMessage = "send_message"
    case redactMessage = "redact_message"
    case blockCreator = "block_creator"
    case report
}

private enum CreatorCircleDate {
    static func orderingDate(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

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
    var expectedInvitePolicy: String? = nil
    var expectedMembershipVersion: Int? = nil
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

    static func joinRequestResponse(
        circleID: UUID, profileID: UUID, action: String, expectedVersion: Int?
    ) -> Self {
        Self(operation: .respondJoinRequest, requestID: UUID(), circleID: circleID,
             profileID: profileID, invitationID: nil, response: action, name: nil,
             focus: nil, otherFocus: nil, purpose: nil, visibility: nil,
             invitePolicy: nil, expectedMembershipVersion: expectedVersion, makeModerator: nil, channelID: nil,
             messageID: nil, body: nil, reason: nil, category: nil, details: nil)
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

    static func invitePolicy(circleID: UUID, expected: String, updated: String) -> Self {
        action(.updateInvitePolicy, circleID: circleID,
            invitePolicy: updated, expectedInvitePolicy: expected)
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
        expectedInvitePolicy: String? = nil,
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
             invitePolicy: invitePolicy, expectedInvitePolicy: expectedInvitePolicy,
             makeModerator: makeModerator,
             channelID: channelID, messageID: messageID, body: body,
             reason: reason, category: category, details: details)
    }
}

struct CreatorCircleActionResult {
    let circleID: UUID?
    let resourceID: UUID?
    let version: Int?
    let membershipState: String?

    init(
        circleID: UUID?, resourceID: UUID?, version: Int?, membershipState: String? = nil
    ) {
        self.circleID = circleID
        self.resourceID = resourceID
        self.version = version
        self.membershipState = membershipState
    }
}

enum CreatorCircleServiceError: Error {
    case invalidCommand
    case invalidResult
    case ownerChanged
}

enum CreatorCircleActionOwnerPolicy {
    static func mayDispatch(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        expectedOwnerID == activeOwnerID
    }
}

private struct EmptyCircleParameters: Encodable {}
private struct CircleListParameters: Encodable { let p_limit: Int }
private struct JoinedCirclePageParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}
private struct CircleCreatorIdentity: Decodable {
    let profile_id: UUID
}
private struct CircleSearchParameters: Encodable {
    let p_query: String
    let p_limit: Int
}
private struct CircleIDParameters: Encodable { let p_circle_id: UUID }
private struct CirclePageParameters: Encodable {
    let p_circle_id: UUID
    let p_limit: Int
}
private struct CircleJoinRequestPageParameters: Encodable {
    let p_circle_id: UUID
    let p_before_at: String?
    let p_before_profile_id: UUID?
    let p_limit: Int
}
private struct CircleJoinRequestNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_circle_id: UUID
}
private struct CircleMessagePageParameters: Encodable {
    let p_circle_id: UUID
    let p_channel_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}
private struct CircleMessageContextParameters: Encodable {
    let p_circle_id: UUID
    let p_channel_id: UUID
    let p_message_id: UUID
}
private struct CircleMentionMessageParameters: Encodable {
    let p_notification_id: UUID
    let p_circle_id: UUID
    let p_channel_id: UUID
    let p_message_id: UUID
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
private struct CircleBlockCreatorParameters: Encodable {
    let p_target_profile_id: UUID
    let p_request_id: UUID
}
private struct CircleJoinRequestResponseParameters: Encodable {
    let p_circle_id: UUID
    let p_profile_id: UUID
    let p_expected_version: Int?
    let p_action: String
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
private struct CircleInvitePolicyUpdateParameters: Encodable {
    let p_circle_id: UUID
    let p_expected_invite_policy: String
    let p_invite_policy: String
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
    let profile_id: UUID?
    let membership_state: String
    let membership_version: Int
}
private struct CircleMessageResult: Decodable {
    let message_id: UUID
    let sent_at: String
}

enum CreatorCirclesService {
    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let expectedSession: EmailRecoverySessionPolicy.Identity?
    }

    static func access(expectedOwnerID: UUID) async throws -> CreatorCircleAccess {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorCircleAccess] = try await context.requestClient
            .rpc("get_my_creator_circle_access", params: EmptyCircleParameters())
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, rows[0].isValid else { throw CreatorCircleServiceError.invalidResult }
        return rows[0]
    }

    static func directory(expectedOwnerID: UUID) async throws -> [CreatorCircle] {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        return try await directory(context)
    }

    private static func directory(_ context: OwnerRequestContext) async throws -> [CreatorCircle] {
        let rows: [CreatorCircle] = try await context.requestClient
            .rpc("list_my_creator_circles", params: CircleListParameters(p_limit: 100))
            .execute().value
        try verifyOwner(context, expectedOwnerID: context.ownerID)
        guard rows.count <= 100, rows.allSatisfy({ $0.isValid }),
              Set(rows.map(\.circle_id)).count == rows.count else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func joinedCircles(
        before: CreatorJoinedCircleCursor?, expectedOwnerID: UUID
    ) async throws -> CreatorJoinedCirclePage {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        return try await joinedCircles(before: before, context: context)
    }

    private static func joinedCircles(
        before: CreatorJoinedCircleCursor?, context: OwnerRequestContext
    ) async throws -> CreatorJoinedCirclePage {
        let rows: [CreatorCircle] = try await context.requestClient
            .rpc("list_my_joined_creator_circle_page", params: JoinedCirclePageParameters(
                p_before_at: before?.joinedAt,
                p_before_id: before?.circleID,
                p_limit: CreatorJoinedCirclePage.size + 1
            )).execute().value
        try verifyOwner(context, expectedOwnerID: context.ownerID)
        return try CreatorJoinedCirclePage(rows: rows, before: before)
    }

    static func searchPublic(
        _ rawQuery: String, expectedOwnerID: UUID
    ) async throws -> [CreatorCircle] {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        return try await searchPublic(rawQuery, context: context)
    }

    private static func searchPublic(
        _ rawQuery: String, context: OwnerRequestContext
    ) async throws -> [CreatorCircle] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...48).contains(CreatorCircleTextLimit.count(query)),
              !query.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw CreatorCircleServiceError.invalidCommand
        }
        let rows: [CreatorCircle] = try await context.requestClient
            .rpc("search_creator_circles", params: CircleSearchParameters(
                p_query: query, p_limit: 50
            )).execute().value
        try verifyOwner(context, expectedOwnerID: context.ownerID)
        guard rows.count <= 50,
              rows.allSatisfy({ $0.isValid && $0.visibility == .public }),
              Set(rows.map(\.circle_id)).count == rows.count else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func refreshDirectory(
        pendingCircleIDs: Set<UUID>, searchQuery: String?, joinedPageCount: Int,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorCircleDirectorySnapshot? {
        guard !pendingCircleIDs.isEmpty else { return nil }
        try Task.checkCancellation()
        let context = try await ownerRequestContext(
            expectedOwnerID: expectedSession.ownerID, expectedSession: expectedSession
        )
        let circles = try await directory(context)
        var searchResults: [CreatorCircle]?
        if let searchQuery {
            try Task.checkCancellation()
            searchResults = try await searchPublic(searchQuery, context: context)
        }
        let visibleCircles = searchResults ?? circles
        let stillPending = Set(visibleCircles.filter { $0.my_state == "requested" }.map(\.circle_id))
        guard !pendingCircleIDs.isSubset(of: stillPending) else { return nil }

        // Read the joined list after detecting a change. Keep the page depth
        // the Creator has loaded so a newly joined Circle can enter the list.
        var joined: [CreatorCircle] = []
        var seenIDs = Set<UUID>()
        var cursor: CreatorJoinedCircleCursor?
        do {
            for _ in 0..<max(1, joinedPageCount) {
                try Task.checkCancellation()
                let page = try await joinedCircles(before: cursor, context: context)
                for circle in page.circles {
                    guard seenIDs.insert(circle.circle_id).inserted else {
                        throw CreatorCircleServiceError.invalidResult
                    }
                }
                joined.append(contentsOf: page.circles)
                cursor = page.nextCursor
                if cursor == nil { break }
            }
        } catch let error as PostgrestError where error.code == "PGRST202" && joinedPageCount == 0 {
            try verifyOwner(context, expectedOwnerID: expectedSession.ownerID)
            return CreatorCircleDirectorySnapshot(
                circles: circles, searchResults: searchResults, joinedCircles: nil, joinedCursor: nil
            )
        }
        return CreatorCircleDirectorySnapshot(
            circles: circles, searchResults: searchResults, joinedCircles: joined, joinedCursor: cursor
        )
    }

    static func invitations(expectedOwnerID: UUID) async throws -> [CreatorCircleInvitation] {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorCircleInvitation] = try await context.requestClient
            .rpc("list_my_creator_circle_invitations", params: EmptyCircleParameters())
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 50,
              rows.allSatisfy({ $0.isValid }),
              Set(rows.map(\.invitation_id)).count == rows.count,
              Set(rows.map(\.circle_id)).count == rows.count else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func room(
        _ circleID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> CreatorCircleRoom {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        let rows: [CreatorCircleRoom] = try await context.requestClient
            .rpc("get_creator_circle_room", params: CircleIDParameters(p_circle_id: circleID))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, rows[0].circle_id == circleID, rows[0].isValid else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows[0]
    }

    static func members(
        _ circleID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [CreatorCircleMember] {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        let rows: [CreatorCircleMember] = try await context.requestClient
            .rpc("list_creator_circle_members", params: CirclePageParameters(
                p_circle_id: circleID, p_limit: 500
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 500,
              rows.allSatisfy({ $0.isValid }),
              Set(rows.map(\.profile_id)).count == rows.count else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func creatorProfileID(
        expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> UUID {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        let creator: CircleCreatorIdentity = try await context.requestClient
            .from("creator_accounts")
            .select("profile_id")
            .eq("user_id", value: expectedOwnerID.uuidString)
            .single()
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return creator.profile_id
    }

    static func joinRequests(
        _ circleID: UUID, after: CreatorCircleJoinRequestCursor?, expectedOwnerID: UUID
    ) async throws -> CreatorCircleJoinRequestPage {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CreatorCircleJoinRequest] = try await context.requestClient
                .rpc("list_creator_circle_join_request_page", params: CircleJoinRequestPageParameters(
                    p_circle_id: circleID, p_before_at: after?.requestedAt,
                    p_before_profile_id: after?.profileID, p_limit: CreatorCircleJoinRequestPage.size + 1
                )).execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return try CreatorCircleJoinRequestPage(rows: rows, after: after)
        } catch let error as PostgrestError where error.code == "PGRST202" && after == nil {
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            let rows: [CreatorCircleJoinRequest] = try await context.requestClient
                .rpc("list_creator_circle_join_requests", params: CirclePageParameters(
                    p_circle_id: circleID, p_limit: 100
                )).execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return try CreatorCircleJoinRequestPage(rows: rows, after: nil, legacy: true)
        }
    }

    static func notifiedJoinRequest(
        _ notificationID: UUID, circleID: UUID, expectedOwnerID: UUID
    ) async throws -> CreatorCircleNotifiedJoinRequest? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorCircleNotifiedJoinRequest] = try await context.requestClient
            .rpc("get_my_creator_circle_join_request_notice", params: CircleJoinRequestNoticeParameters(
                p_notification_id: notificationID, p_circle_id: circleID
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1, rows.allSatisfy(\.isValid) else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows.first
    }

    static func channels(
        _ circleID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> [CreatorCircleChannel] {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        let rows: [CreatorCircleChannel] = try await context.requestClient
            .rpc("list_creator_circle_channels", params: CircleIDParameters(p_circle_id: circleID))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 20, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        return rows
    }

    static func roomAccess(
        _ circleID: UUID, expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> CreatorCircleRoomAccess? {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)
        do {
            let rows: [CreatorCircleRoomAccess] = try await context.requestClient
                .rpc("get_my_creator_circle_room_access", params: CircleIDParameters(p_circle_id: circleID))
                .execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, rows[0].isValid(for: circleID) else {
                throw CreatorCircleServiceError.invalidResult
            }
            return rows[0]
        } catch let error as PostgrestError where error.code == "PGRST202" {
            // The existing room and message readers still work during rollout.
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return nil
        }
    }

    static func messages(
        circleID: UUID, channelID: UUID, expectedOwnerID: UUID,
        before: CreatorCircleMessageCursor? = nil
    ) async throws -> CreatorCircleMessagePage {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorCircleMessage] = try await context.requestClient
            .rpc("list_creator_circle_messages", params: CircleMessagePageParameters(
                p_circle_id: circleID, p_channel_id: channelID,
                p_before_at: before?.sentAt, p_before_id: before?.messageID, p_limit: 50
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 50, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        let next = rows.count == 50 ? rows.last.map {
            CreatorCircleMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CreatorCircleMessagePage(messages: rows, nextCursor: next)
    }

    static func messages(
        circleID: UUID, channelID: UUID, aroundMessageID messageID: UUID,
        expectedOwnerID: UUID
    ) async throws -> CreatorCircleMessagePage {
        let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorCircleMessage] = try await context.requestClient
            .rpc("list_creator_circle_messages_around", params: CircleMessageContextParameters(
                p_circle_id: circleID, p_channel_id: channelID, p_message_id: messageID
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 50, rows.allSatisfy({ $0.isValid }) else {
            throw CreatorCircleServiceError.invalidResult
        }
        let next = rows.count == 50 ? rows.last.map {
            CreatorCircleMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CreatorCircleMessagePage(messages: rows, nextCursor: next)
    }

    static func mentionedMessage(
        notificationID: UUID?, circleID: UUID, channelID: UUID, messageID: UUID,
        expectedOwnerID: UUID
    ) async throws -> CreatorCircleMentionMessage? {
        if let notificationID {
            let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)
            do {
                let rows: [CreatorCircleMentionMessage] = try await context.requestClient
                    .rpc("get_my_creator_circle_mention", params: CircleMentionMessageParameters(
                        p_notification_id: notificationID, p_circle_id: circleID,
                        p_channel_id: channelID, p_message_id: messageID
                    )).execute().value
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
                guard rows.count <= 1, rows.allSatisfy({ $0.isValid(for: messageID) }) else {
                    throw CreatorCircleServiceError.invalidResult
                }
                return rows.first
            } catch let error as PostgrestError where error.code == "PGRST202" {
                // Older builds of the backend still authorize the exact channel and message.
                try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            }
        }
        let contextPage = try await messages(circleID: circleID, channelID: channelID,
            aroundMessageID: messageID, expectedOwnerID: expectedOwnerID)
        return contextPage.messages.first(where: { $0.message_id == messageID && !$0.is_redacted }).map {
            CreatorCircleMentionMessage(message_id: $0.message_id, display_name: $0.display_name,
                                       body: $0.body, sent_at: $0.sent_at)
        }
    }

    private static func ownerRequestContext(
        expectedOwnerID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> OwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id
        ) else { throw CreatorCircleServiceError.ownerChanged }
        if let expectedSession {
            guard expectedSession.sessionID != nil,
                  EmailAuthService.recoveryIdentity(session) == expectedSession else {
                throw CreatorCircleServiceError.ownerChanged
            }
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = OwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id,
            expectedSession: expectedSession
        )
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifyOwner(
        _ context: OwnerRequestContext, expectedOwnerID: UUID
    ) throws {
        let activeSession = context.authClient.auth.currentSession
        guard CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID,
            activeOwnerID: activeSession?.user.id
        ), context.ownerID == expectedOwnerID else {
            throw CreatorCircleServiceError.ownerChanged
        }
        if let expectedSession = context.expectedSession,
           activeSession.map(EmailAuthService.recoveryIdentity) != expectedSession {
            throw CreatorCircleServiceError.ownerChanged
        }
    }

    static func perform(
        _ attempt: CreatorCircleActionAttempt, expectedOwnerID: UUID
    ) async throws -> CreatorCircleActionResult {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id
        ) else { throw CreatorCircleServiceError.ownerChanged }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID,
            activeOwnerID: authClient.auth.currentSession?.user.id
        ) else { throw CreatorCircleServiceError.ownerChanged }
        let result = try await perform(attempt, client: requestClient)
        guard CreatorCircleActionOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID,
            activeOwnerID: authClient.auth.currentSession?.user.id
        ) else { throw CreatorCircleServiceError.ownerChanged }
        return result
    }

    private static func perform(
        _ attempt: CreatorCircleActionAttempt, client: SupabaseClient
    ) async throws -> CreatorCircleActionResult {
        let requestID = attempt.requestID
        switch attempt.operation {
        case .create:
            guard let name = attempt.name, let focus = attempt.focus,
                  let purpose = attempt.purpose, let visibility = attempt.visibility,
                  let invitePolicy = attempt.invitePolicy,
                  CreatorCircleCreateFormPolicy.isValid(
                    name: name, focus: focus, otherFocus: attempt.otherFocus,
                    purpose: purpose, visibility: visibility, invitePolicy: invitePolicy
                  ) else {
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
                  ["requested", "member"].contains(rows[0].membership_state),
                  rows[0].membership_version > 0 else {
                throw CreatorCircleServiceError.invalidResult
            }
            return CreatorCircleActionResult(circleID: circleID, resourceID: nil,
                version: rows[0].membership_version, membershipState: rows[0].membership_state)
        case .respondJoinRequest:
            guard let circleID = attempt.circleID, let profileID = attempt.profileID,
                  let action = attempt.response, ["approve", "decline"].contains(action),
                  (attempt.expectedMembershipVersion.map { $0 > 0 } ?? true) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let expectedVersion = attempt.expectedMembershipVersion
            let rows: [CircleMembershipResult] = try await client.rpc(
                expectedVersion == nil
                    ? "respond_to_creator_circle_join_request"
                    : "respond_to_creator_circle_join_request_version",
                params: CircleJoinRequestResponseParameters(
                    p_circle_id: circleID, p_profile_id: profileID,
                    p_expected_version: expectedVersion, p_action: action, p_request_id: requestID
                )).execute().value
            guard rows.count == 1, rows[0].circle_id == circleID, rows[0].profile_id == profileID,
                  rows[0].membership_version > (expectedVersion ?? 0),
                  (action == "approve" ? rows[0].membership_state == "member"
                    : rows[0].membership_state == "left") else {
                throw CreatorCircleServiceError.invalidResult
            }
            return CreatorCircleActionResult(circleID: circleID, resourceID: profileID,
                version: rows[0].membership_version, membershipState: rows[0].membership_state)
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
        case .leave, .close, .transferOwner, .removeMember, .moderator, .updateInvitePolicy:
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
            case .updateInvitePolicy:
                guard let expectedPolicy = attempt.expectedInvitePolicy,
                      let updatedPolicy = attempt.invitePolicy,
                      CreatorCircleInvitePolicyUpdatePolicy.isValid(
                        expected: expectedPolicy, updated: updatedPolicy
                      ) else { throw CreatorCircleServiceError.invalidCommand }
                version = try await client.rpc("update_creator_circle_invite_policy", params:
                    CircleInvitePolicyUpdateParameters(
                        p_circle_id: circleID,
                        p_expected_invite_policy: expectedPolicy,
                        p_invite_policy: updatedPolicy,
                        p_request_id: requestID
                    )).execute().value
            default: throw CreatorCircleServiceError.invalidCommand
            }
            guard version > 0 else { throw CreatorCircleServiceError.invalidResult }
            return CreatorCircleActionResult(circleID: circleID, resourceID: nil, version: version)
        case .createChannel:
            guard let circleID = attempt.circleID, let name = attempt.name,
                  (2...32).contains(CreatorCircleTextLimit.count(name)),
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
                  CreatorCircleTextLimit.count(body) <= 1200,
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
                  let reason = attempt.reason, !reason.isEmpty,
                  CreatorCircleTextLimit.count(reason) <= 120,
                  !hasControls(reason) else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let version: Int = try await client.rpc("redact_creator_circle_message", params:
                CircleRedactParameters(p_circle_id: circleID, p_message_id: messageID,
                    p_reason: reason, p_request_id: requestID)
            ).execute().value
            guard version > 0 else { throw CreatorCircleServiceError.invalidResult }
            return CreatorCircleActionResult(circleID: circleID, resourceID: messageID, version: version)
        case .blockCreator:
            guard let circleID = attempt.circleID, let profileID = attempt.profileID else {
                throw CreatorCircleServiceError.invalidCommand
            }
            let blocked: Bool = try await client.rpc("block_creator", params:
                CircleBlockCreatorParameters(p_target_profile_id: profileID, p_request_id: requestID)
            ).execute().value
            guard blocked else { throw CreatorCircleServiceError.invalidResult }
            return CreatorCircleActionResult(circleID: circleID, resourceID: profileID, version: nil)
        case .report:
            guard let circleID = attempt.circleID, let category = attempt.category,
                  let details = attempt.details, details == details.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...1200).contains(CreatorCircleTextLimit.count(details)),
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
