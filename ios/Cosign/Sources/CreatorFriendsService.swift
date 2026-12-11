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

struct CreatorFriendNoticeRoute: Hashable {
    let eventID: UUID
    let connectionID: UUID
    let bucket: String

    func matches(connectionID: UUID, state: String, direction: String, version: Int) -> Bool {
        self.connectionID == connectionID && version > 0 && (bucket == "incoming" || bucket == "friends")
            && CreatorFriendListBucketPolicy.matchesConnectionState(bucket: bucket, state: state, direction: direction)
    }
}

private struct CreatorFriendNoticeParameters: Encodable {
    let p_event_id: UUID
    let p_connection_id: UUID
}

enum CreatorFriendListBucketPolicy {
    static func matchesConnectionState(bucket: String, state: String, direction: String) -> Bool {
        return switch bucket {
        case "incoming", "sent":
            state == "pending" && direction == bucket
        case "friends":
            state == "accepted" && direction == "friends"
        default:
            false
        }
    }

    static func canPresentRows(loadedBucket: String?, selectedBucket: String) -> Bool {
        loadedBucket == selectedBucket
    }

    static func canCommitPage(
        requestedBucket: String,
        selectedBucket: String,
        requestGeneration: Int,
        currentGeneration: Int
    ) -> Bool {
        requestedBucket == selectedBucket && requestGeneration == currentGeneration
    }
}

/// Validates the sparse search result separately from the profile RPC, which
/// also returns the relationship direction and version used by action buttons.
enum CreatorFriendProfileResultPolicy {
    static func acceptsSearchResult(
        friendshipState: String,
        hasConnectionID: Bool
    ) -> Bool {
        return switch friendshipState {
        case "none": !hasConnectionID
        case "friends", "incoming_pending", "outgoing_pending": hasConnectionID
        default: false
        }
    }

    static func acceptsProfileResult(
        expectedProfileID: UUID,
        returnedProfileID: UUID,
        friendshipState: String,
        hasConnectionID: Bool,
        connectionVersion: Int?,
        connectionDirection: String?
    ) -> Bool {
        guard expectedProfileID == returnedProfileID else { return false }
        return switch friendshipState {
        case "none":
            !hasConnectionID && connectionVersion == nil && connectionDirection == nil
        case "friends":
            hasConnectionID && (connectionVersion ?? 0) > 0 && connectionDirection == "friends"
        case "incoming_pending":
            hasConnectionID && (connectionVersion ?? 0) > 0 && connectionDirection == "incoming"
        case "outgoing_pending":
            hasConnectionID && (connectionVersion ?? 0) > 0 && connectionDirection == "sent"
        default:
            false
        }
    }
}

/// Keeps account-scoped friend reads from committing after the active Creator
/// changes while an RPC is in flight.
enum CreatorFriendListOwnerPolicy {
    static func accepts(
        expectedOwnerID: UUID,
        displayedOwnerID: UUID?,
        authenticatedOwnerID: UUID?
    ) -> Bool {
        displayedOwnerID == expectedOwnerID && authenticatedOwnerID == expectedOwnerID
    }
}

/// Prevents a search response containing account-specific friendship state
/// from being presented after the active Creator changes during the request.
enum CreatorFriendSearchRequestContext {
    static func accepts(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?,
        authenticatedOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration
            && currentOwnerID == requestOwnerID
            && authenticatedOwnerID == requestOwnerID
    }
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

struct CreatorFriendMessageCursor: Hashable {
    let sentAt: String
    let messageID: UUID
}

struct CreatorFriendMessagePage {
    let messages: [CreatorFriendMessage]
    let nextCursor: CreatorFriendMessageCursor?

    func merging(with loaded: Self) -> Self {
        let page = ConversationHistoryRefresh.merging(
            (messages, nextCursor), with: (loaded.messages, loaded.nextCursor)
        )
        return Self(messages: page.messages, nextCursor: page.nextCursor)
    }
}

struct CreatorFriendMessageAttempt: Codable, Equatable {
    let profileID: UUID
    let threadID: UUID
    let messageID: UUID
    let body: String

    func hasSameBody(as value: String) -> Bool {
        body.utf8.elementsEqual(value.utf8)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.profileID == rhs.profileID && lhs.threadID == rhs.threadID
            && lhs.messageID == rhs.messageID && lhs.hasSameBody(as: rhs.body)
    }

    func belongs(to profileID: UUID, threadID: UUID) -> Bool {
        self.profileID == profileID && self.threadID == threadID
    }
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

/// Prevents consent changes from crossing either a Creator profile or an
/// authenticated account transition while an async request is in flight.
enum CreatorFriendAnalyticsShareRequestPolicy {
    static func accepts(
        attemptProfileID: UUID,
        profileID: UUID,
        authenticatedOwnerID: UUID?,
        activeOwnerID: UUID?,
        suppliedOwnerID: UUID?,
        requestGeneration: Int,
        activeGeneration: Int
    ) -> Bool {
        attemptProfileID == profileID
            && authenticatedOwnerID != nil
            && authenticatedOwnerID == activeOwnerID
            && (suppliedOwnerID == nil || suppliedOwnerID == authenticatedOwnerID)
            && requestGeneration == activeGeneration
    }
}

/// Prevents a delayed action from a loaded friend profile from being sent
/// under a different signed-in Creator or after the profile request is stale.
enum CreatorFriendActionRequestPolicy {
    static func accepts(
        attemptProfileID: UUID,
        expectedProfileID: UUID,
        authenticatedOwnerID: UUID?,
        expectedOwnerID: UUID?,
        activeOwnerID: UUID?,
        requestGeneration: Int,
        activeGeneration: Int
    ) -> Bool {
        attemptProfileID == expectedProfileID
            && expectedOwnerID != nil
            && authenticatedOwnerID == expectedOwnerID
            && activeOwnerID == expectedOwnerID
            && requestGeneration == activeGeneration
    }
}

/// Keeps relationship and safety mutations bound to the Creator who initiated
/// them, even if the shared Supabase client changes accounts before dispatch.
enum CreatorFriendMutationOwnerPolicy {
    static func mayDispatch(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        expectedOwnerID == activeOwnerID
    }
}

/// Rejects a thread result if the private RPC returns a different Creator than
/// the profile whose conversation the caller opened.
enum CreatorFriendThreadResultPolicy {
    static func accepts(
        requestedProfileID: UUID,
        returnedProfileID: UUID,
        connectionVersion: Int
    ) -> Bool {
        requestedProfileID == returnedProfileID && connectionVersion > 0
    }
}

/// Identifies the server's explicit access-revocation response without
/// mistaking transient or unrelated authorization failures for a lost friend
/// relationship.
enum CreatorFriendConversationAccessPolicy {
    static func shouldClearPrivateHistory(errorCode: String?, errorMessage: String) -> Bool {
        guard errorCode == "42501" else { return false }
        let message = errorMessage.lowercased()
        return message.contains("creator_friend_thread_unavailable")
            || message == "creator_account_unavailable"
    }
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
private struct FriendMessageReceiptParameters: Encodable {
    let p_profile_id: UUID
    let p_thread_id: UUID
    let p_message_id: UUID
    let p_body: String
}
private struct CreatorFriendOwnerRequestContext {
    let authClient: SupabaseClient
    let requestClient: SupabaseClient
    let ownerID: UUID
    let sessionIdentity: EmailRecoverySessionPolicy.Identity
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
    case ownerChanged
}

enum CreatorFriendListRefreshPolicy {
    static let fallbackRefreshIntervalNanoseconds: UInt64 = 15_000_000_000

    static func shouldRefresh(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }
}

// The same role-checked migration RPCs power web and iOS. These methods never
// read relationship or message tables directly from the client.
enum CreatorFriendsService {
    /// Returns the owner already present in Supabase's active local session.
    /// Callers use this for UI fencing; owner-pinned requests still obtain a
    /// refreshed session and validate the same owner before and after each RPC.
    static func currentOwnerID() throws -> UUID {
        let authClient = try CosignBackend.client
        guard let ownerID = authClient.auth.currentSession?.user.id else {
            throw CreatorFriendsError.ownerChanged
        }
        return ownerID
    }

    static func search(
        _ value: String, expectedOwnerID: UUID
    ) async throws -> [CreatorFriendProfile] {
        let handle = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !handle.isEmpty, handle.unicodeScalars.count <= 80,
              !handle.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw CreatorFriendsError.invalidHandle
        }
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorFriendProfile] = try await context.requestClient
            .rpc("search_creators_for_friends", params: SearchParameters(p_handle: handle))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1, rows.allSatisfy({ profile in
            CreatorFriendProfileResultPolicy.acceptsSearchResult(
                friendshipState: profile.friendship_state,
                hasConnectionID: profile.connection_id != nil
            )
        }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows
    }

    static func profile(
        _ profileID: UUID, expectedOwnerID: UUID
    ) async throws -> CreatorFriendProfile? {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorFriendProfile] = try await context.requestClient
            .rpc("get_creator_friend_profile", params: ProfileParameters(p_profile_id: profileID))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1,
              rows.allSatisfy({ validProfile($0, expectedProfileID: profileID) }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows.first
    }

    static func analyticsSharing(
        profileID: UUID, expectedOwnerID: UUID
    ) async throws -> CreatorFriendAnalyticsSharing? {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorFriendAnalyticsSharing] = try await context.requestClient
            .rpc("get_creator_friend_analytics_sharing",
                 params: AnalyticsShareProfileParameters(p_profile_id: profileID))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1, rows.allSatisfy({ state in
            state.my_version >= 0 && state.their_version >= 0 &&
                (state.my_version > 0 || !state.shared_by_me) &&
                (state.their_version > 0 || !state.shared_with_me)
        }) else { throw CreatorFriendsError.mismatchedResult }
        return rows.first
    }

    static func setAnalyticsSharing(
        _ attempt: CreatorFriendAnalyticsShareAttempt, expectedOwnerID: UUID
    ) async throws -> CreatorFriendAnalyticsShareResult {
        guard attempt.expectedVersion >= 0 else { throw CreatorFriendsError.invalidPage }
        let rows: [CreatorFriendAnalyticsShareResult] = try await mutate(
            "set_creator_friend_analytics_sharing", params: SetAnalyticsShareParameters(
                p_profile_id: attempt.profileID,
                p_shared: attempt.shared,
                p_expected_version: attempt.expectedVersion,
                p_request_id: attempt.requestID
            ), expectedOwnerID: expectedOwnerID
        )
        guard rows.count == 1, let result = rows.first,
              result.version >= 0, result.version > 0 || !result.shared else {
            throw CreatorFriendsError.mismatchedResult
        }
        return result
    }

    static func page(
        bucket: String, expectedOwnerID: UUID,
        before: CreatorFriendCursor? = nil, limit: Int = 20
    ) async throws -> CreatorFriendPage {
        guard ["incoming", "sent", "friends"].contains(bucket),
              (1...49).contains(limit), before.map({ validTimestamp($0.updatedAt) }) ?? true else {
            throw CreatorFriendsError.invalidPage
        }
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorFriendConnection] = try await context.requestClient
            .rpc("list_my_creator_friend_connections", params: ListFriendsParameters(
                p_bucket: bucket, p_before_at: before?.updatedAt,
                p_before_id: before?.connectionID, p_limit: limit + 1
            )).execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= limit + 1, rows.allSatisfy({
            CreatorFriendListBucketPolicy.matchesConnectionState(
                bucket: bucket, state: $0.state, direction: $0.direction
            ) && $0.version > 0 && validTimestamp($0.updated_at)
        }) else { throw CreatorFriendsError.mismatchedResult }
        let items = Array(rows.prefix(limit))
        let next = rows.count > limit ? items.last.map {
            CreatorFriendCursor(updatedAt: $0.updated_at, connectionID: $0.connection_id)
        } : nil
        return CreatorFriendPage(connections: items, nextCursor: next)
    }

    static func notifiedConnection(
        _ route: CreatorFriendNoticeRoute, expectedOwnerID: UUID
    ) async throws -> CreatorFriendConnection? {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorFriendConnection]
        do {
            rows = try await context.requestClient
                .rpc("get_my_creator_friend_notice_connection", params: CreatorFriendNoticeParameters(
                    p_event_id: route.eventID, p_connection_id: route.connectionID
                )).execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" || error.code == "42501" {
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return nil
        }
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1, rows.allSatisfy({ connection in
            route.matches(connectionID: connection.connection_id, state: connection.state,
                          direction: connection.direction, version: connection.version)
                && validTimestamp(connection.updated_at)
        }) else { throw CreatorFriendsError.mismatchedResult }
        return rows.first
    }

    static func blocked(
        expectedOwnerID: UUID, limit: Int = 500
    ) async throws -> [CreatorBlockedProfile] {
        guard (1...500).contains(limit) else { throw CreatorFriendsError.invalidPage }
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorBlockedProfile] = try await context.requestClient
            .rpc("list_my_blocked_creators", params: BlockedParameters(p_limit: limit))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= limit, rows.allSatisfy({ validTimestamp($0.created_at) }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows
    }

    static func sendRequest(
        profileID: UUID, expectedOwnerID: UUID, requestID: UUID = UUID()
    ) async throws {
        let result: [FriendConnectionResult] = try await mutate(
            "send_creator_friend_request", params: SendRequestParameters(
                p_target_profile_id: profileID, p_request_id: requestID
            ), expectedOwnerID: expectedOwnerID
        )
        guard result.count == 1, result[0].state == "pending", result[0].version > 0 else {
            throw CreatorFriendsError.mismatchedResult
        }
    }

    static func transition(
        connectionID: UUID, action: String, version: Int,
        expectedOwnerID: UUID, requestID: UUID = UUID()
    ) async throws {
        guard ["accept", "decline", "cancel", "remove"].contains(action), version > 0 else {
            throw CreatorFriendsError.invalidPage
        }
        let result: [FriendConnectionResult] = try await mutate(
            "transition_creator_friend_connection", params: TransitionParameters(
                p_connection_id: connectionID, p_action: action,
                p_expected_version: version, p_request_id: requestID
            ), expectedOwnerID: expectedOwnerID
        )
        guard result.count == 1, result[0].version > 0 else {
            throw CreatorFriendsError.mismatchedResult
        }
    }

    static func block(
        profileID: UUID, expectedOwnerID: UUID, requestID: UUID = UUID()
    ) async throws {
        let result: Bool = try await mutate(
            "block_creator", params: SafetyParameters(
                p_target_profile_id: profileID, p_request_id: requestID
            ), expectedOwnerID: expectedOwnerID
        )
        guard result else { throw CreatorFriendsError.mismatchedResult }
    }

    static func unblock(
        profileID: UUID, expectedOwnerID: UUID, requestID: UUID = UUID()
    ) async throws {
        let result: Bool = try await mutate(
            "unblock_creator", params: SafetyParameters(
                p_target_profile_id: profileID, p_request_id: requestID
            ), expectedOwnerID: expectedOwnerID
        )
        guard result else { throw CreatorFriendsError.mismatchedResult }
    }

    static func report(
        profileID: UUID, category: String, details: String,
        expectedOwnerID: UUID, requestID: UUID = UUID()
    ) async throws -> UUID {
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["harassment", "spam", "impersonation", "unsafe_content", "other"]
            .contains(category), details == trimmed, details.unicodeScalars.count <= 2000 else {
            throw CreatorFriendsError.invalidMessage
        }
        return try await mutate(
            "report_creator", params: ReportParameters(
                p_target_profile_id: profileID, p_category: category,
                p_details: details, p_request_id: requestID
            ), expectedOwnerID: expectedOwnerID
        )
    }

    static func thread(
        profileID: UUID, expectedOwnerID: UUID
    ) async throws -> CreatorFriendThread? {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorFriendThread] = try await context.requestClient
            .rpc("get_creator_friend_thread", params: ThreadParameters(p_profile_id: profileID))
            .execute().value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count <= 1, rows.allSatisfy({
            CreatorFriendThreadResultPolicy.accepts(
                requestedProfileID: profileID,
                returnedProfileID: $0.profile_id,
                connectionVersion: $0.connection_version
            )
        }) else {
            throw CreatorFriendsError.mismatchedResult
        }
        return rows.first
    }

    static func messages(
        threadID: UUID, expectedOwnerID: UUID,
        before: CreatorFriendMessageCursor? = nil, limit: Int = 30
    ) async throws -> CreatorFriendMessagePage {
        guard (1...49).contains(limit), before.map({ validTimestamp($0.sentAt) }) ?? true else {
            throw CreatorFriendsError.invalidPage
        }
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        return try await messagePage(threadID: threadID, context: context, before: before, limit: limit)
    }

    @MainActor static func latestPages(
        threadID: UUID, expectedOwnerID: UUID, overlapping loadedIDs: Set<UUID>
    ) async throws -> CreatorFriendMessagePage {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let history = try await ConversationHistoryRefresh.latestPages(
            overlapping: loadedIDs, invalidPage: CreatorFriendsError.mismatchedResult
        ) { before in
            let page = try await messagePage(threadID: threadID, context: context, before: before, limit: 30)
            return (page.messages, page.nextCursor)
        }
        return CreatorFriendMessagePage(messages: history.messages, nextCursor: history.nextCursor)
    }

    private static func messagePage(
        threadID: UUID, context: CreatorFriendOwnerRequestContext,
        before: CreatorFriendMessageCursor?, limit: Int
    ) async throws -> CreatorFriendMessagePage {
        try verifyMessageSession(context)
        let rows: [CreatorFriendMessage]
        do {
            rows = try await context.requestClient
                .rpc("list_creator_friend_messages", params: FriendMessagePageParameters(
                    p_thread_id: threadID, p_before_at: before?.sentAt,
                    p_before_id: before?.messageID, p_limit: limit + 1
                )).execute().value
        } catch {
            try verifyMessageSession(context)
            throw error
        }
        try verifyMessageSession(context)
        guard rows.count <= limit + 1, rows.allSatisfy({
            !$0.body.isEmpty && $0.body == $0.body.trimmingCharacters(in: .whitespacesAndNewlines)
                && $0.body.unicodeScalars.count <= 4000 && validTimestamp($0.sent_at)
        }), Set(rows.map(\.id)).count == rows.count else { throw CreatorFriendsError.mismatchedResult }
        let items = Array(rows.prefix(limit))
        let next = rows.count > limit ? items.last.map {
            CreatorFriendMessageCursor(sentAt: $0.sent_at, messageID: $0.message_id)
        } : nil
        return CreatorFriendMessagePage(messages: items, nextCursor: next)
    }

    private static func verifyMessageSession(_ context: CreatorFriendOwnerRequestContext) throws {
        let current = context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity)
        guard current == context.sessionIdentity else { throw CreatorFriendsError.ownerChanged }
    }

    static func send(
        _ attempt: CreatorFriendMessageAttempt, expectedOwnerID: UUID
    ) async throws -> UUID {
        let trimmed = attempt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == attempt.body,
              attempt.body.unicodeScalars.count <= 4000 else {
            throw CreatorFriendsError.invalidMessage
        }
        let result: UUID = try await mutate(
            "send_creator_friend_message", params: SendFriendMessageParameters(
                p_thread_id: attempt.threadID, p_message_id: attempt.messageID,
                p_body: attempt.body
            ), expectedOwnerID: expectedOwnerID
        )
        guard result == attempt.messageID else { throw CreatorFriendsError.mismatchedResult }
        return result
    }

    static func hasMessageReceipt(
        _ attempt: CreatorFriendMessageAttempt, expectedOwnerID: UUID
    ) async throws -> Bool {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        do {
            let confirmed: Bool = try await context.requestClient
                .rpc("get_my_creator_friend_message_receipt", params: FriendMessageReceiptParameters(
                    p_profile_id: attempt.profileID, p_thread_id: attempt.threadID,
                    p_message_id: attempt.messageID, p_body: attempt.body
                )).execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return confirmed
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return false
        }
    }

    private static func validProfile(
        _ profile: CreatorFriendProfile, expectedProfileID: UUID
    ) -> Bool {
        CreatorFriendProfileResultPolicy.acceptsProfileResult(
            expectedProfileID: expectedProfileID,
            returnedProfileID: profile.profile_id,
            friendshipState: profile.friendship_state,
            hasConnectionID: profile.connection_id != nil,
            connectionVersion: profile.connection_version,
            connectionDirection: profile.connection_direction
        )
    }

    private static func ownerPinnedRequestContext(
        expectedOwnerID: UUID
    ) async throws -> CreatorFriendOwnerRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id
        ) else {
            throw CreatorFriendsError.ownerChanged
        }

        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let context = CreatorFriendOwnerRequestContext(
            authClient: authClient, requestClient: requestClient, ownerID: session.user.id,
            sessionIdentity: EmailAuthService.recoveryIdentity(session)
        )
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return context
    }

    private static func verifyOwner(
        _ context: CreatorFriendOwnerRequestContext, expectedOwnerID: UUID
    ) throws {
        let activeOwnerID = context.authClient.auth.currentSession?.user.id
        guard context.ownerID == expectedOwnerID && activeOwnerID == expectedOwnerID else {
            throw CreatorFriendsError.ownerChanged
        }
    }

    private static func mutate<Parameters: Encodable, Result: Decodable>(
        _ function: String,
        params: Parameters,
        expectedOwnerID: UUID
    ) async throws -> Result {
        let context = try await ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)
        let result: Result = try await context.requestClient
            .rpc(function, params: params)
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return result
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}
