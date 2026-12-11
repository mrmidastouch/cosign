import Foundation
import Supabase

struct CreatorLoginStreakSnapshot: Decodable, Sendable {
    let local_date: String
    let time_zone: String
    let streak_days: Int
    let longest_streak_days: Int
    let checkins_this_week: Int
    let daily_credits_awarded: Int
    let weekly_bonus_credits_awarded: Int

    var creditsAwardedToday: Int {
        daily_credits_awarded + weekly_bonus_credits_awarded
    }

    var isValid: Bool {
        guard Self.isValidLocalDate(local_date),
              TimeZone.knownTimeZoneIdentifiers.contains(time_zone),
              streak_days >= 1,
              longest_streak_days >= streak_days,
              (1...7).contains(checkins_this_week),
              (0...10_000).contains(daily_credits_awarded),
              (0...10_000).contains(weekly_bonus_credits_awarded),
              weekly_bonus_credits_awarded == 0 || streak_days.isMultiple(of: 7) else {
            return false
        }
        let (_, overflow) = daily_credits_awarded.addingReportingOverflow(weekly_bonus_credits_awarded)
        return !overflow
    }

    private static func isValidLocalDate(_ value: String) -> Bool {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              value == String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2]) else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = calendar.date(from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2]
        )) else { return false }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return components.year == parts[0] && components.month == parts[1] && components.day == parts[2]
    }
}

struct CreatorLoginStreakCheckInCacheEntry {
    let ownerID: UUID
    let snapshot: CreatorLoginStreakSnapshot
}

struct CreatorLoginStreakCheckInRequestKey: Equatable {
    let ownerID: UUID
    let localDate: String
    let timeZoneIdentifier: String
}

enum CreatorLoginStreakCheckInCachePolicy {
    static func canDispatch(expectedOwnerID: UUID, authenticatedOwnerID: UUID?) -> Bool {
        authenticatedOwnerID == expectedOwnerID
    }

    static func canReuse(
        _ entry: CreatorLoginStreakCheckInCacheEntry,
        for ownerID: UUID,
        localDate: String,
        timeZoneIdentifier: String
    ) -> Bool {
        entry.ownerID == ownerID && entry.snapshot.isValid &&
            entry.snapshot.local_date == localDate &&
            entry.snapshot.time_zone == timeZoneIdentifier
    }

    static func canShareInFlight(
        _ inFlight: CreatorLoginStreakCheckInRequestKey,
        with request: CreatorLoginStreakCheckInRequestKey
    ) -> Bool {
        inFlight == request
    }

    static func localDate(at date: Date, timeZoneIdentifier: String) -> String? {
        guard let timeZone = TimeZone(identifier: timeZoneIdentifier) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month,
              let day = components.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

struct CreatorProgressionSnapshot: Decodable {
    let credits_balance: Int
    let rank_configured: Bool
    let current_rank_key: String?
    let current_rank_name: String?
    let current_rank_credits: Int?
    let next_rank_key: String?
    let next_rank_name: String?
    let next_rank_credits: Int?
    let credits_to_next_rank: Int?
    let milestones_completed: Int
    let milestones_total: Int
    let private_campaign_access: Bool

    var isValid: Bool {
        guard credits_balance >= 0,
              milestones_completed >= 0,
              milestones_total >= milestones_completed else { return false }

        let currentRankEmpty = current_rank_key == nil && current_rank_name == nil
            && current_rank_credits == nil
        let currentRankComplete = current_rank_key != nil && current_rank_name != nil
            && current_rank_credits != nil
        let nextRankEmpty = next_rank_key == nil && next_rank_name == nil
            && next_rank_credits == nil
        let nextRankComplete = next_rank_key != nil && next_rank_name != nil
            && next_rank_credits != nil

        guard (currentRankEmpty || currentRankComplete),
              (nextRankEmpty || nextRankComplete) else { return false }

        if let current_rank_key, current_rank_key.range(of: "^[a-z][a-z0-9_]{0,39}$", options: .regularExpression) == nil {
            return false
        }
        if let current_rank_name, current_rank_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if let next_rank_key, next_rank_key.range(of: "^[a-z][a-z0-9_]{0,39}$", options: .regularExpression) == nil {
            return false
        }
        if let next_rank_name, next_rank_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if let current_rank_credits, current_rank_credits < 0 { return false }
        if let next_rank_credits, next_rank_credits < 0 { return false }

        if !rank_configured {
            return milestones_total == 0 && milestones_completed == 0
                && currentRankEmpty && nextRankEmpty
                && credits_to_next_rank == nil && !private_campaign_access
        }

        guard !(currentRankEmpty && nextRankEmpty),
              milestones_total > 0 || (current_rank_credits == 0 && nextRankEmpty),
              !private_campaign_access || !currentRankEmpty else { return false }
        if let current_rank_credits, current_rank_credits > credits_balance {
            return false
        }
        if let next_rank_credits {
            guard next_rank_credits > credits_balance,
                  credits_to_next_rank == next_rank_credits - credits_balance else {
                return false
            }
            if let current_rank_credits, next_rank_credits <= current_rank_credits {
                return false
            }
        } else if credits_to_next_rank != nil {
            return false
        }
        return true
    }
}

struct CreatorTimeZonePreferenceSnapshot: Decodable {
    let time_zone: String
    let is_initialized: Bool

    var isValid: Bool {
        is_initialized && TimeZone.knownTimeZoneIdentifiers.contains(time_zone)
    }
}

enum CreatorTimeZoneSavePolicy {
    static func canDispatch(expectedOwnerID: UUID, authenticatedOwnerID: UUID?) -> Bool {
        authenticatedOwnerID == expectedOwnerID
    }
}

private struct EmptyCreatorProgressionParameters: Encodable {}

private struct CreatorTimeZoneParameters: Encodable {
    let p_initial_time_zone: String
}

private struct SetCreatorTimeZoneParameters: Encodable {
    let p_time_zone: String
}

enum CreatorProgressionServiceError: LocalizedError {
    case mismatchedResult
    case mismatchedLoginStreakResult
    case mismatchedTimeZoneResult
    case accountChanged

    var errorDescription: String? {
        switch self {
        case .mismatchedResult:
            return "Creator progression returned an unexpected result."
        case .mismatchedLoginStreakResult:
            return "Creator login streak returned an unexpected result."
        case .mismatchedTimeZoneResult:
            return "Creator time zone returned an unexpected result."
        case .accountChanged:
            return "The signed-in account changed. Reload Creator progress before continuing."
        }
    }
}

enum CreatorProgressionService {
    static var allowsLoginCheckIn: Bool {
        Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN") as? String == "YES"
    }

    private struct InFlightCheckIn {
        let requestID: UUID
        let key: CreatorLoginStreakCheckInRequestKey
        let task: Task<CreatorLoginStreakSnapshot, Error>
    }

    @MainActor private static var cachedCheckIn: CreatorLoginStreakCheckInCacheEntry?
    @MainActor private static var inFlightCheckIns: [UUID: InFlightCheckIn] = [:]

    /// Reads the owner already held by the active local session for view-state
    /// fencing. Data operations still request a current session and validate
    /// the owner against the request token before and after their RPCs.
    static func currentOwnerID() throws -> UUID {
        let client = try CosignBackend.client
        guard let ownerID = client.auth.currentSession?.user.id else {
            throw CreatorProgressionServiceError.accountChanged
        }
        return ownerID
    }

    static func timeZoneSaveFailureMessage(for error: Error) -> String {
        if let error = error as? CreatorProgressionServiceError,
           case .accountChanged = error {
            return "Your signed-in account changed. Refresh progress before saving."
        }
        guard let error = error as? PostgrestError else {
            return "Time zone couldn’t be saved. Try again."
        }
        switch error.message {
        case "creator_time_zone_change_wait":
            return "You can change time zones 24 hours after your last check-in."
        case "creator_time_zone_change_date_wait":
            return "Wait until the selected time zone is past your last check-in date."
        default:
            return "Time zone couldn’t be saved. Try again."
        }
    }

    /// Initializes an unset profile preference once, then always checks in using
    /// the saved value. Existing preferences are never replaced by device changes.
    @MainActor
    static func checkIn(
        timeZoneIdentifier: String, expectedOwnerID: UUID
    ) async throws -> CreatorLoginStreakSnapshot? {
        guard allowsLoginCheckIn else { return nil }
        let client = try CosignBackend.client
        let session = try await client.auth.session
        let ownerID = session.user.id
        guard ownerID == expectedOwnerID else {
            cachedCheckIn = nil
            throw CreatorProgressionServiceError.accountChanged
        }
        let preference = try await resolveTimeZone(
            initialTimeZoneIdentifier: timeZoneIdentifier,
            expectedOwnerID: ownerID
        )
        guard CreatorLoginStreakCheckInCachePolicy.canDispatch(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: client.auth.currentSession?.user.id
        ) else {
            cachedCheckIn = nil
            throw CreatorProgressionServiceError.accountChanged
        }
        let today = CreatorLoginStreakCheckInCachePolicy.localDate(
            at: Date(), timeZoneIdentifier: preference.time_zone
        )
        let requestKey = today.map {
            CreatorLoginStreakCheckInRequestKey(
                ownerID: ownerID,
                localDate: $0,
                timeZoneIdentifier: preference.time_zone
            )
        }

        if let cachedCheckIn,
           CreatorLoginStreakCheckInCachePolicy.canReuse(
            cachedCheckIn,
            for: ownerID,
            localDate: today ?? "",
            timeZoneIdentifier: preference.time_zone
           ) {
            guard client.auth.currentSession?.user.id == ownerID else {
                self.cachedCheckIn = nil
                throw CreatorProgressionServiceError.accountChanged
            }
            return cachedCheckIn.snapshot
        }

        if let requestKey,
           let active = inFlightCheckIns[ownerID],
           CreatorLoginStreakCheckInCachePolicy.canShareInFlight(
            active.key,
            with: requestKey
           ) {
            let snapshot = try await active.task.value
            guard client.auth.currentSession?.user.id == ownerID else {
                cachedCheckIn = nil
                throw CreatorProgressionServiceError.accountChanged
            }
            return snapshot
        }

        // Check once more directly before queuing the side effect. The RPC
        // itself then uses the captured session token so an account switch
        // cannot redirect the request to the newly signed-in Creator.
        guard CreatorLoginStreakCheckInCachePolicy.canDispatch(
            expectedOwnerID: ownerID,
            authenticatedOwnerID: client.auth.currentSession?.user.id
        ) else {
            cachedCheckIn = nil
            throw CreatorProgressionServiceError.accountChanged
        }

        if cachedCheckIn?.ownerID != ownerID {
            cachedCheckIn = nil
            inFlightCheckIns = inFlightCheckIns.filter { $0.key == ownerID }
        }
        let requestID = UUID()
        let accessToken = session.accessToken
        let task = Task { try await checkIn(accessToken: accessToken) }
        if let requestKey {
            inFlightCheckIns[ownerID] = InFlightCheckIn(
                requestID: requestID,
                key: requestKey,
                task: task
            )
        }
        let snapshot: CreatorLoginStreakSnapshot
        do {
            snapshot = try await task.value
        } catch {
            if inFlightCheckIns[ownerID]?.requestID == requestID {
                inFlightCheckIns.removeValue(forKey: ownerID)
            }
            throw error
        }
        let ownsInFlightSlot = inFlightCheckIns[ownerID]?.requestID == requestID
        if ownsInFlightSlot {
            inFlightCheckIns.removeValue(forKey: ownerID)
        }
        guard client.auth.currentSession?.user.id == ownerID else {
            cachedCheckIn = nil
            throw CreatorProgressionServiceError.accountChanged
        }
        if ownsInFlightSlot, let today, snapshot.local_date == today,
           snapshot.time_zone == preference.time_zone {
            cachedCheckIn = CreatorLoginStreakCheckInCacheEntry(
                ownerID: ownerID,
                snapshot: snapshot
            )
        } else {
            cachedCheckIn = nil
        }
        return snapshot
    }

    private static func checkIn(accessToken: String) async throws -> CreatorLoginStreakSnapshot {
        let sessionClient = try CosignBackend.client(accessToken: accessToken)
        let rows: [CreatorLoginStreakSnapshot] = try await sessionClient
            .rpc("check_in_creator_streak", params: EmptyCreatorProgressionParameters())
            .execute()
            .value
        guard rows.count == 1, let snapshot = rows.first, snapshot.isValid else {
            throw CreatorProgressionServiceError.mismatchedLoginStreakResult
        }
        return snapshot
    }

    static func resolveTimeZone(
        initialTimeZoneIdentifier: String, expectedOwnerID: UUID
    ) async throws -> CreatorTimeZonePreferenceSnapshot {
        guard TimeZone.knownTimeZoneIdentifiers.contains(initialTimeZoneIdentifier) else {
            throw CreatorProgressionServiceError.mismatchedTimeZoneResult
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        let parameters = CreatorTimeZoneParameters(p_initial_time_zone: initialTimeZoneIdentifier)
        let rows: [CreatorTimeZonePreferenceSnapshot] = try await requestClient
            .rpc("resolve_my_creator_time_zone", params: parameters)
            .execute()
            .value
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        guard rows.count == 1, let preference = rows.first, preference.isValid else {
            throw CreatorProgressionServiceError.mismatchedTimeZoneResult
        }
        return preference
    }

    static func saveTimeZone(
        _ identifier: String, expectedOwnerID: UUID
    ) async throws -> CreatorTimeZonePreferenceSnapshot {
        guard TimeZone.knownTimeZoneIdentifiers.contains(identifier) else {
            throw CreatorProgressionServiceError.mismatchedTimeZoneResult
        }
        let currentClient = try CosignBackend.client
        let session = try await currentClient.auth.session
        guard CreatorTimeZoneSavePolicy.canDispatch(
            expectedOwnerID: expectedOwnerID,
            authenticatedOwnerID: session.user.id
        ), CreatorTimeZoneSavePolicy.canDispatch(
            expectedOwnerID: expectedOwnerID,
            authenticatedOwnerID: currentClient.auth.currentSession?.user.id
        ) else {
            throw CreatorProgressionServiceError.accountChanged
        }
        let parameters = SetCreatorTimeZoneParameters(p_time_zone: identifier)
        let ownerClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorTimeZonePreferenceSnapshot] = try await ownerClient
            .rpc("set_my_creator_time_zone", params: parameters)
            .execute()
            .value
        guard currentClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        guard rows.count == 1, let preference = rows.first, preference.isValid else {
            throw CreatorProgressionServiceError.mismatchedTimeZoneResult
        }
        return preference
    }

    static func load(expectedOwnerID: UUID) async throws -> CreatorProgressionSnapshot? {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        let rows: [CreatorProgressionSnapshot] = try await requestClient
            .rpc("get_my_creator_progression", params: EmptyCreatorProgressionParameters())
            .execute()
            .value
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorProgressionServiceError.accountChanged
        }
        guard rows.count <= 1 else {
            throw CreatorProgressionServiceError.mismatchedResult
        }
        guard let snapshot = rows.first else { return nil }
        guard snapshot.isValid else {
            throw CreatorProgressionServiceError.mismatchedResult
        }
        return snapshot
    }
}
