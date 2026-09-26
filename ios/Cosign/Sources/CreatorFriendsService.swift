import Foundation
import Supabase

struct CreatorFriendProfile: Decodable, Identifiable {
    let profile_id: UUID
    let handle: String
    let display_name: String
    let avatar_path: String?
    let bio: String?
    let friendship_state: String
    let connection_id: UUID?
    let connection_version: Int?
    let connection_direction: String?

    var id: UUID { profile_id }
}

struct CreatorFriendConnection: Decodable, Identifiable {
    let connection_id: UUID
    let state: String
    let direction: String
    let version: Int
    let profile_id: UUID
    let handle: String
    let display_name: String
    let avatar_path: String?
    let updated_at: String

    var id: UUID { connection_id }
}

struct CreatorFriendCursor {
    let updatedAt: String
    let connectionID: UUID
}

struct CreatorFriendPage {
    let connections: [CreatorFriendConnection]
    let nextCursor: CreatorFriendCursor?
}

struct CreatorBlockedProfile: Decodable, Identifiable {
    let profile_id: UUID
    let handle: String
    let display_name: String
    let created_at: String

    var id: UUID { profile_id }
}

struct CreatorFriendThread: Decodable {
    let thread_id: UUID
    let connection_id: UUID
    let connection_version: Int
    let profile_id: UUID
    let handle: String
    let display_name: String
    let avatar_path: String?
}

struct CreatorFriendMessage: Decodable, Identifiable {
    let message_id: UUID
    let body: String
    let sent_at: String
    let sent_by_me: Bool

    var id: UUID { message_id }
}

struct CreatorFriendMessageCursor {
    let sentAt: String
    let messageID: UUID
}

struct CreatorFriendMessagePage {
    let messages: [CreatorFriendMessage]
    let nextCursor: CreatorFriendMessageCursor?
}

struct CreatorFriendMessageAttempt: Codable, Equatable {
    let profileID: UUID
    let threadID: UUID
    let messageID: UUID
    let body: String
}

struct CreatorFriendAnalyticsSharing: Decodable, Equatable {
    let shared_by_me: Bool
    let shared_with_me: Bool
    let my_version: Int
    let their_version: Int
}

struct CreatorFriendAnalyticsShareResult: Decodable, Equatable {
    let shared: Bool
    let version: Int
}

struct CreatorFriendAnalyticsShareAttempt: Codable, Equatable {
    let profileID: UUID
    let requestID: UUID
    let expectedVersion: Int
    let shared: Bool
}

private struct SearchParameters: Encodable { let p_handle: String }
private struct ProfileParameters: Encodable { let p_profile_id: UUID }
private struct ListFriendsParameters: Encodable {
    let p_bucket: String
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}
private struct BlockedParameters: Encodable { let p_limit: Int }
private struct SendRequestParameters: Encodable {
    let p_target_profile_id: UUID
    let p_request_id: UUID
}
private struct TransitionParameters: Encodable {
    let p_connection_id: UUID
    let p_action: String
    let p_expected_version: Int
    let p_request_id: UUID
}
private struct SafetyParameters: Encodable {
    let p_target_profile_id: UUID
    let p_request_id: UUID
}
private struct ReportParameters: Encodable {
    let p_target_profile_id: UUID
    let p_category: String
    let p_details: String
    let p_request_id: UUID
}
private struct AnalyticsShareProfileParameters: Encodable { let p_profile_id: UUID }
private struct SetAnalyticsShareParameters: Encodable {
    let p_profile_id: UUID
    let p_shared: Bool
    let p_expected_version: Int
    let p_request_id: UUID
}
private struct ThreadParameters: Encodable { let p_profile_id: UUID }
private struct FriendMessagePageParameters: Encodable {
    let p_thread_id: UUID
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}
private struct SendFriendMessageParameters: Encodable {
    let p_thread_id: UUID
    let p_message_id: UUID
    let p_body: String
}
private struct FriendConnectionResult: Decodable {
    let connection_id: UUID
    let state: String
    let version: Int
}

enum CreatorFriendsError: Error {
    case invalidHandle
    case invalidPage
    case invalidMessage
    case mismatchedResult
}

// The same role-checked migration RPCs power web and iOS. These methods never
// read relationship or message tables directly from the client.
enum CreatorFriendsService {
    static func search(_ value: String) async throws -> [CreatorFriendProfile] {
        let handle = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !handle.isEmpty, handle.unicodeScalars.count <= 80,
              !handle.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw CreatorFriendsError.invalidHandle
        }
        let rows: [CreatorFriendProfile] = try await CosignBackend.client
            .rpc("search_creators_for_friends", params: SearchParameters(p_handle: handle))
            .execute().value
        guard rows.count <= 1, rows.allSatisfy({ validProfile($0) }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows
    }

    static func profile(_ profileID: UUID) async throws -> CreatorFriendProfile? {
        let rows: [CreatorFriendProfile] = try await CosignBackend.client
            .rpc("get_creator_friend_profile", params: ProfileParameters(p_profile_id: profileID))
            .execute().value
        guard rows.count <= 1, rows.allSatisfy({ validProfile($0) }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows.first
    }

    static func analyticsSharing(
        profileID: UUID
    ) async throws -> CreatorFriendAnalyticsSharing? {
        let rows: [CreatorFriendAnalyticsSharing] = try await CosignBackend.client
            .rpc("get_creator_friend_analytics_sharing",
                 params: AnalyticsShareProfileParameters(p_profile_id: profileID))
            .execute().value
        guard rows.count <= 1, rows.allSatisfy({ state in
            state.my_version >= 0 && state.their_version >= 0 &&
                (state.my_version > 0 || !state.shared_by_me) &&
                (state.their_version > 0 || !state.shared_with_me)
        }) else { throw CreatorFriendsError.mismatchedResult }
        return rows.first
    }

    static func setAnalyticsSharing(
        _ attempt: CreatorFriendAnalyticsShareAttempt
    ) async throws -> CreatorFriendAnalyticsShareResult {
        guard attempt.expectedVersion >= 0 else { throw CreatorFriendsError.invalidPage }
        let rows: [CreatorFriendAnalyticsShareResult] = try await CosignBackend.client
            .rpc("set_creator_friend_analytics_sharing", params: SetAnalyticsShareParameters(
                p_profile_id: attempt.profileID,
                p_shared: attempt.shared,
                p_expected_version: attempt.expectedVersion,
                p_request_id: attempt.requestID
            ))
            .execute().value
        guard rows.count == 1, let result = rows.first,
              result.version >= 0, result.version > 0 || !result.shared else {
            throw CreatorFriendsError.mismatchedResult
        }
        return result
    }

    static func page(
        bucket: String, before: CreatorFriendCursor? = nil, limit: Int = 20
    ) async throws -> CreatorFriendPage {
        guard ["incoming", "sent", "friends"].contains(bucket),
              (1...49).contains(limit), before.map({ validTimestamp($0.updatedAt) }) ?? true else {
            throw CreatorFriendsError.invalidPage
        }
        let rows: [CreatorFriendConnection] = try await CosignBackend.client
            .rpc("list_my_creator_friend_connections", params: ListFriendsParameters(
                p_bucket: bucket, p_before_at: before?.updatedAt,
                p_before_id: before?.connectionID, p_limit: limit + 1
            )).execute().value
        guard rows.count <= limit + 1, rows.allSatisfy({
            ["pending", "accepted"].contains($0.state) &&
            ["incoming", "sent", "friends"].contains($0.direction) &&
            $0.version > 0 && validTimestamp($0.updated_at)
        }) else { throw CreatorFriendsError.mismatchedResult }
        let items = Array(rows.prefix(limit))
        let next = rows.count > limit ? items.last.map {
            CreatorFriendCursor(updatedAt: $0.updated_at, connectionID: $0.connection_id)
        } : nil
        return CreatorFriendPage(connections: items, nextCursor: next)
    }

    static func blocked(limit: Int = 500) async throws -> [CreatorBlockedProfile] {
        guard (1...500).contains(limit) else { throw CreatorFriendsError.invalidPage }
        let rows: [CreatorBlockedProfile] = try await CosignBackend.client
            .rpc("list_my_blocked_creators", params: BlockedParameters(p_limit: limit))
            .execute().value
        guard rows.count <= limit, rows.allSatisfy({ validTimestamp($0.created_at) }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows
    }

    static func sendRequest(profileID: UUID, requestID: UUID = UUID()) async throws {
        let result: [FriendConnectionResult] = try await CosignBackend.client
            .rpc("send_creator_friend_request", params: SendRequestParameters(
                p_target_profile_id: profileID, p_request_id: requestID
            )).execute().value
        guard result.count == 1, result[0].state == "pending", result[0].version > 0 else {
            throw CreatorFriendsError.mismatchedResult
        }
    }

    static func transition(
        connectionID: UUID, action: String, version: Int,
        requestID: UUID = UUID()
    ) async throws {
        guard ["accept", "decline", "cancel", "remove"].contains(action), version > 0 else {
            throw CreatorFriendsError.invalidPage
        }
        let result: [FriendConnectionResult] = try await CosignBackend.client
            .rpc("transition_creator_friend_connection", params: TransitionParameters(
                p_connection_id: connectionID, p_action: action,
                p_expected_version: version, p_request_id: requestID
            )).execute().value
        guard result.count == 1, result[0].version > 0 else {
            throw CreatorFriendsError.mismatchedResult
        }
    }

    static func block(profileID: UUID, requestID: UUID = UUID()) async throws {
        let result: Bool = try await CosignBackend.client
            .rpc("block_creator", params: SafetyParameters(
                p_target_profile_id: profileID, p_request_id: requestID
            )).execute().value
        guard result else { throw CreatorFriendsError.mismatchedResult }
    }

    static func unblock(profileID: UUID, requestID: UUID = UUID()) async throws {
        let result: Bool = try await CosignBackend.client
            .rpc("unblock_creator", params: SafetyParameters(
                p_target_profile_id: profileID, p_request_id: requestID
            )).execute().value
        guard result else { throw CreatorFriendsError.mismatchedResult }
    }

    static func report(
        profileID: UUID, category: String, details: String,
        requestID: UUID = UUID()
    ) async throws -> UUID {
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["harassment", "spam", "impersonation", "unsafe_content", "other"]
            .contains(category), details == trimmed, details.unicodeScalars.count <= 2000 else {
            throw CreatorFriendsError.invalidMessage
        }
        return try await CosignBackend.client
            .rpc("report_creator", params: ReportParameters(
                p_target_profile_id: profileID, p_category: category,
                p_details: details, p_request_id: requestID
            )).execute().value
    }

    static func thread(profileID: UUID) async throws -> CreatorFriendThread? {
        let rows: [CreatorFriendThread] = try await CosignBackend.client
            .rpc("get_creator_friend_thread", params: ThreadParameters(p_profile_id: profileID))
            .execute().value
        guard rows.count <= 1, rows.allSatisfy({ $0.connection_version > 0 }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows.first
    }

    static func messages(
        threadID: UUID, before: CreatorFriendMessageCursor? = nil, limit: Int = 30
    ) async throws -> CreatorFriendMessagePage {
        guard (1...49).contains(limit), before.map({ validTimestamp($0.sentAt) }) ?? true else {
            throw CreatorFriendsError.invalidPage
        }
        let rows: [CreatorFriendMessage] = try await CosignBackend.client
            .rpc("list_creator_friend_messages", params: FriendMessagePageParameters(
                p_thread_id: threadID, p_before_at: before?.sentAt,
                p_before_id: before?.messageID, p_limit: limit + 1
            )).execute().value
        guard rows.count <= limit + 1, rows.allSatisfy({
            !$0.body.isEmpty && $0.body == $0.body.trimmingCharacters(in: .whitespacesAndNewlines)
                && $0.body.unicodeScalars.count <= 4000 && validTimestamp($0.sent_at)
        }) else { throw CreatorFriendsError.mismatchedResult }
        let items = Array(rows.prefix(limit))
        let next = rows.count > limit ? items.last.map {
            CreatorFriendMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CreatorFriendMessagePage(messages: items, nextCursor: next)
    }

    static func send(_ attempt: CreatorFriendMessageAttempt) async throws -> UUID {
        let trimmed = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == attempt.body,
              attempt.body.unicodeScalars.count <= 4000 else {
            throw CreatorFriendsError.invalidMessage
        }
        let result: UUID = try await CosignBackend.client
            .rpc("send_creator_friend_message", params: SendFriendMessageParameters(
                p_thread_id: attempt.threadID, p_message_id: attempt.messageID,
                p_body: attempt.body
            )).execute().value
        guard result == attempt.messageID else { throw CreatorFriendsError.mismatchedResult }
        return result
    }

    private static func validProfile(_ profile: CreatorFriendProfile) -> Bool {
        ["none", "friends", "incoming_pending", "outgoing_pending"]
            .contains(profile.friendship_state) &&
            ((profile.connection_id == nil && profile.connection_version == nil) ||
                (profile.connection_id != nil && (profile.connection_version ?? 0) > 0))
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
