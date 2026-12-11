import Foundation
import Supabase

private struct CreatorPerformanceRow: Decodable {
    let connection_id: UUID
    let platform: String
    let provider_display_name: String?
    let connection_state: String
    let has_video_list_scope: Bool
    let last_success_at: String?
    let sync_state: String
    let failure_code: String?
    let content_id: String?
    let content_url: String?
    let content_created_at: String?
    let reporting_period: String?
    let period_start_at: String?
    let period_end_at: String?
    let view_count: Int64?
    let like_count: Int64?
    let comment_count: Int64?
    let share_count: Int64?
    let retrieved_at: String?
    let verified: Bool?

    var snapshotPayload: CreatorPerformanceSnapshotPayload {
        CreatorPerformanceSnapshotPayload(
            contentID: content_id,
            contentURL: content_url,
            contentCreatedAt: content_created_at,
            reportingPeriod: reporting_period,
            periodStartAt: period_start_at,
            periodEndAt: period_end_at,
            viewCount: view_count,
            likeCount: like_count,
            commentCount: comment_count,
            shareCount: share_count,
            retrievedAt: retrieved_at,
            verified: verified
        )
    }
}

struct CreatorPerformanceSnapshotPayload: Equatable {
    let contentID: String?
    let contentURL: String?
    let contentCreatedAt: String?
    let reportingPeriod: String?
    let periodStartAt: String?
    let periodEndAt: String?
    let viewCount: Int64?
    let likeCount: Int64?
    let commentCount: Int64?
    let shareCount: Int64?
    let retrievedAt: String?
    let verified: Bool?

    var isEmpty: Bool {
        contentID == nil
            && contentURL == nil
            && contentCreatedAt == nil
            && reportingPeriod == nil
            && periodStartAt == nil
            && periodEndAt == nil
            && viewCount == nil
            && likeCount == nil
            && commentCount == nil
            && shareCount == nil
            && retrievedAt == nil
            && verified == nil
    }
}

private struct CreatorPerformanceRefreshParameters: Encodable {
    let action: String
    let connection_id: UUID
    let deal_id: UUID?

    init(connectionID: UUID, campaignDealID: UUID?) {
        action = campaignDealID == nil ? "refresh" : "refresh_campaign_posts"
        connection_id = connectionID
        deal_id = campaignDealID
    }
}

private struct CreatorPerformanceRefreshReceipt: Decodable {
    let ok: Bool
    let platform: String
    let video_count: Int
    let reporting_period: String
    let refreshed_at: String
    let deal_id: UUID?
    let connection_id: UUID?
}

struct CreatorPerformanceVideo: Identifiable, Equatable {
    let id: String
    let url: URL
    let createdAt: Date
    let retrievedAt: Date
    let views: Int64
    let likes: Int64
    let comments: Int64
    let shares: Int64
}

struct CreatorPerformanceAccount: Identifiable, Equatable {
    let id: UUID
    let displayName: String
    let hasVideoListScope: Bool
    let lastSuccessAt: Date?
    let syncState: String
    let videos: [CreatorPerformanceVideo]

    var views: Int64 { videos.reduce(0) { $0 + $1.views } }
    var likes: Int64 { videos.reduce(0) { $0 + $1.likes } }
    var comments: Int64 { videos.reduce(0) { $0 + $1.comments } }
    var shares: Int64 { videos.reduce(0) { $0 + $1.shares } }
}

enum CreatorPerformanceRefreshContext: Equatable {
    case performance
    case campaignPosts
}

enum CreatorPerformanceServiceError: Error, Equatable {
    case accountChanged
    case invalidResponse
    case providerUnavailable
    case permissionRequired
    case reconnectRequired
    case retrySoon
    case providerSyncFailed
    case connectionUnavailable
    case campaignSelectionUnavailable

    var confirmsAuthorizationLoss: Bool {
        self == .permissionRequired || self == .reconnectRequired
    }

    func recoveryMessage(context: CreatorPerformanceRefreshContext) -> String {
        switch self {
        case .providerUnavailable:
            return context == .performance
                ? "TikTok performance sync is unavailable in this environment. No metrics were changed."
                : "TikTok campaign-post sync is unavailable in this environment. No posts or links were changed."
        case .permissionRequired:
            return context == .performance
                ? "TikTok needs its approved read-only video access to refresh performance data."
                : "TikTok needs its approved read-only video access to refresh campaign posts."
        case .reconnectRequired:
            return "Reconnect TikTok to restore access to this account’s public videos."
        case .retrySoon:
            return "TikTok is already refreshing. Try again shortly."
        case .providerSyncFailed:
            return context == .performance
                ? "TikTok performance data couldn’t refresh. Try again shortly."
                : "TikTok campaign posts couldn’t refresh. Try again shortly."
        case .connectionUnavailable:
            return "This TikTok connection is no longer available. Reconnect the account to continue."
        case .campaignSelectionUnavailable:
            return "This TikTok account is no longer selected for an eligible deal."
        case .accountChanged, .invalidResponse:
            return context == .performance
                ? "TikTok performance data couldn’t refresh. Check account access and try again."
                : "TikTok campaign posts couldn’t refresh. Check account access and try again."
        }
    }
}

enum CreatorPerformanceRefreshFailurePolicy {
    static func serviceError(for code: String) -> CreatorPerformanceServiceError {
        switch code {
        case "auth_required": .accountChanged
        case "provider_not_configured": .providerUnavailable
        case "permission_required": .permissionRequired
        case "reconnect_required": .reconnectRequired
        case "rate_limited", "sync_in_progress": .retrySoon
        case "connection_unavailable": .connectionUnavailable
        case "campaign_post_tracking_unavailable": .campaignSelectionUnavailable
        case "performance_unavailable", "performance_refresh_failed": .providerSyncFailed
        default: .invalidResponse
        }
    }
}

private struct CreatorPerformanceRefreshFunctionError: Decodable {
    let error: String
}

enum CreatorPerformanceCachedAccountsRefreshPolicy {
    static func shouldPreserve(
        hasCachedAccounts: Bool,
        expectedOwnerID: UUID?,
        cachedOwnerID: UUID?,
        activeOwnerID: UUID?,
        isAccountChange: Bool
    ) -> Bool {
        guard hasCachedAccounts,
              !isAccountChange,
              let expectedOwnerID,
              cachedOwnerID == expectedOwnerID,
              activeOwnerID == expectedOwnerID else {
            return false
        }
        return true
    }
}

enum CreatorPerformanceService {
    static func load(expectedOwnerID: UUID) async throws -> [CreatorPerformanceAccount] {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorPerformanceServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorPerformanceRow] = try await requestClient
            .rpc("get_my_creator_performance")
            .execute().value
        let activeSession = try await authClient.auth.session
        guard activeSession.user.id == expectedOwnerID else {
            throw CreatorPerformanceServiceError.accountChanged
        }
        return try parse(rows)
    }

    static func refresh(
        connectionID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity,
        campaignDealID: UUID? = nil
    ) async throws -> Int {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard EmailAuthService.recoveryIdentity(session) == expectedSession,
              EmailAuthService.activeRecoveryIdentity == expectedSession else {
            throw CreatorPerformanceServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let receipt: CreatorPerformanceRefreshReceipt
        do {
            receipt = try await requestClient.functions.invoke(
                "creator-performance",
                options: .init(body: CreatorPerformanceRefreshParameters(
                    connectionID: connectionID, campaignDealID: campaignDealID
                ))
            )
        } catch let FunctionsError.httpError(_, data) {
            guard EmailAuthService.activeRecoveryIdentity == expectedSession else {
                throw CreatorPerformanceServiceError.accountChanged
            }
            let failure = try? JSONDecoder().decode(CreatorPerformanceRefreshFunctionError.self, from: data)
            throw CreatorPerformanceRefreshFailurePolicy.serviceError(for: failure?.error ?? "")
        }
        let activeSession = try await authClient.auth.session
        guard EmailAuthService.recoveryIdentity(activeSession) == expectedSession else {
            throw CreatorPerformanceServiceError.accountChanged
        }
        guard receipt.ok, receipt.platform == "tiktok",
              receipt.reporting_period == "lifetime_snapshot",
              receipt.video_count >= 0,
              let refreshedAt = parseDate(receipt.refreshed_at), refreshedAt <= Date(),
              campaignDealID == nil || (receipt.deal_id == campaignDealID && receipt.connection_id == connectionID)
        else {
            throw CreatorPerformanceServiceError.invalidResponse
        }
        return receipt.video_count
    }

    private static func parse(_ rows: [CreatorPerformanceRow]) throws -> [CreatorPerformanceAccount] {
        var accounts: [UUID: CreatorPerformanceAccount] = [:]
        let now = Date()
        for row in rows {
            guard row.platform == "tiktok",
                  ["connected", "healthy", "permission_limited"].contains(row.connection_state),
                  ["never_synced", "syncing", "ready", "partial", "unavailable"].contains(row.sync_state) else {
                throw CreatorPerformanceServiceError.invalidResponse
            }
            let displayName = row.provider_display_name ?? "Connected TikTok account"
            let lastSuccessAt = row.last_success_at.flatMap(parseDate)
            guard (row.last_success_at == nil || lastSuccessAt.map { $0 <= now } == true),
                  row.sync_state != "ready" || lastSuccessAt != nil else {
                throw CreatorPerformanceServiceError.invalidResponse
            }
            var account = accounts[row.connection_id] ?? CreatorPerformanceAccount(
                id: row.connection_id,
                displayName: displayName,
                hasVideoListScope: row.has_video_list_scope,
                lastSuccessAt: lastSuccessAt,
                syncState: row.sync_state,
                videos: []
            )
            guard account.displayName == displayName,
                  account.hasVideoListScope == row.has_video_list_scope,
                  account.lastSuccessAt == lastSuccessAt,
                  account.syncState == row.sync_state else {
                throw CreatorPerformanceServiceError.invalidResponse
            }
            if row.snapshotPayload.isEmpty {
                accounts[row.connection_id] = account
                continue
            }
            guard row.has_video_list_scope,
                  let contentID = row.content_id, contentID.range(of: #"^[0-9]{1,32}$"#, options: .regularExpression) != nil,
                  let rawURL = row.content_url, let url = URL(string: rawURL),
                  url.scheme == "https", url.host == "www.tiktok.com",
                  row.reporting_period == "lifetime_snapshot",
                  let createdAtValue = row.content_created_at,
                  row.period_start_at == createdAtValue,
                  row.period_end_at == row.retrieved_at,
                  let createdAt = parseDate(createdAtValue),
                  createdAt <= now,
                  let retrievedAtValue = row.retrieved_at,
                  let retrievedAt = parseDate(retrievedAtValue), retrievedAt <= now,
                  row.verified == true,
                  let views = row.view_count, views >= 0,
                  let likes = row.like_count, likes >= 0,
                  let comments = row.comment_count, comments >= 0,
                  let shares = row.share_count, shares >= 0,
                  !account.videos.contains(where: { $0.id == contentID }) else {
                throw CreatorPerformanceServiceError.invalidResponse
            }
            var videos = account.videos
            videos.append(CreatorPerformanceVideo(
                id: contentID,
                url: url,
                createdAt: createdAt,
                retrievedAt: retrievedAt,
                views: views,
                likes: likes,
                comments: comments,
                shares: shares
            ))
            account = CreatorPerformanceAccount(
                id: account.id,
                displayName: account.displayName,
                hasVideoListScope: account.hasVideoListScope,
                lastSuccessAt: account.lastSuccessAt,
                syncState: account.syncState,
                videos: videos
            )
            accounts[row.connection_id] = account
        }
        return accounts.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            .map { account in
                CreatorPerformanceAccount(
                    id: account.id,
                    displayName: account.displayName,
                    hasVideoListScope: account.hasVideoListScope,
                    lastSuccessAt: account.lastSuccessAt,
                    syncState: account.syncState,
                    videos: account.videos.sorted { $0.createdAt > $1.createdAt }
                )
            }
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }
}

private struct CreatorYouTubePerformanceRow: Decodable {
    let connection_id: UUID
    let platform: String
    let display_handle: String?
    let connection_state: String
    let last_synced_at: String?
    let sync_state: String
    let failure_code: String?
    let last_success_at: String?
    let video_id: String?
    let video_url: String?
    let reporting_period: String?
    let period_start: String?
    let period_end: String?
    let view_count: Int64?
    let like_count: Int64?
    let comment_count: Int64?
    let share_count: Int64?
    let estimated_minutes_watched: Int64?
    let retrieved_at: String?
    let verified: Bool?
}

private struct CreatorYouTubePerformanceRefreshParameters: Encodable {
    let action = "refresh"
    let connection_id: UUID
}

private struct CreatorYouTubePerformanceRefreshReceipt: Decodable {
    let ok: Bool
    let platform: String
    let video_count: Int
    let reporting_period: String
    let period_start: String
    let period_end: String
    let refreshed_at: String
}

struct CreatorYouTubePerformanceVideo: Identifiable, Equatable {
    let id: String
    let url: URL
    let views: Int64
    let likes: Int64
    let comments: Int64
    let shares: Int64
    let estimatedMinutesWatched: Int64
    let retrievedAt: Date
}

struct CreatorYouTubePerformanceAccount: Identifiable, Equatable {
    let id: UUID
    let displayName: String
    let syncState: String
    let failureCode: String?
    let lastSuccessAt: Date?
    let periodStart: Date?
    let periodEnd: Date?
    let videos: [CreatorYouTubePerformanceVideo]
}

enum CreatorYouTubeConnectionStatusPolicy {
    private static let activeStates: Set<String> = [
        "connected", "sync_pending", "healthy", "permission_limited",
    ]

    static func isConnected(platform: String, state: String) -> Bool {
        platform == "youtube" && activeStates.contains(state)
    }
}

enum CreatorYouTubePerformanceServiceError: Error, Equatable {
    case accountChanged
    case invalidResponse
    case permissionRequired
    case reconnectRequired
    case syncInProgress
    case connectionUnavailable

    static func refreshFailure(for code: String) -> Self? {
        switch code {
        case "permission_required": .permissionRequired
        case "reconnect_required": .reconnectRequired
        case "sync_in_progress": .syncInProgress
        case "connection_unavailable": .connectionUnavailable
        default: nil
        }
    }

    var clearsCachedReport: Bool {
        self == .permissionRequired || self == .reconnectRequired
    }

    var refreshMessage: String {
        switch self {
        case .permissionRequired:
            "Reconnect this channel in Social accounts to restore YouTube analytics access."
        case .reconnectRequired:
            "Your YouTube access expired. Reconnect this channel in Social accounts."
        case .syncInProgress:
            "YouTube is already refreshing this channel. Try again in a moment."
        case .connectionUnavailable:
            "This YouTube connection changed or is unavailable. Refresh and try again."
        case .accountChanged, .invalidResponse:
            "YouTube analytics couldn’t refresh. Check access and try again."
        }
    }
}

enum CreatorYouTubePerformanceRefreshPolicy {
    static let staleAfter: TimeInterval = 6 * 60 * 60

    static func shouldRefreshAutomatically(
        syncState: String,
        lastSuccessAt: Date?,
        now: Date = .now
    ) -> Bool {
        guard syncState != "syncing", syncState != "unavailable" else { return false }
        guard let lastSuccessAt else { return syncState == "never_synced" }
        return now.timeIntervalSince(lastSuccessAt) >= staleAfter
    }
}

enum CreatorYouTubePerformanceReceiptPolicy {
    private static let reportingWindowLength = 28

    static func accepts(periodStart: String, periodEnd: String, refreshedAt: String) -> Bool {
        guard let start = parseDay(periodStart),
              let end = parseDay(periodEnd),
              let refreshedAt = parseTimestamp(refreshedAt),
              refreshedAt <= Date(),
              end.timeIntervalSince(start) == TimeInterval((reportingWindowLength - 1) * 86_400),
              let latestAllowedEnd = utcCalendar.date(
                byAdding: .day,
                value: -3,
                to: utcCalendar.startOfDay(for: refreshedAt)
              ) else {
            return false
        }
        return end <= latestAllowedEnd
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func parseDay(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = utcCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else {
            return nil
        }
        return date
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }
}

enum CreatorYouTubePerformanceService {
    static func load(expectedOwnerID: UUID) async throws -> [CreatorYouTubePerformanceAccount] {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorYouTubePerformanceServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorYouTubePerformanceRow] = try await requestClient
            .rpc("get_my_youtube_performance")
            .execute().value
        let activeSession = try await authClient.auth.session
        guard activeSession.user.id == expectedOwnerID else {
            throw CreatorYouTubePerformanceServiceError.accountChanged
        }
        return try parse(rows)
    }

    static func refresh(connectionID: UUID, expectedOwnerID: UUID) async throws -> Int {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorYouTubePerformanceServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let receipt: CreatorYouTubePerformanceRefreshReceipt
        do {
            receipt = try await requestClient.functions.invoke(
                "youtube-performance",
                options: .init(body: CreatorYouTubePerformanceRefreshParameters(connection_id: connectionID))
            )
        } catch let failure as FunctionsError {
            guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
                throw CreatorYouTubePerformanceServiceError.accountChanged
            }
            if case let .httpError(_, data) = failure,
               let response = try? JSONDecoder().decode(CreatorPerformanceRefreshFunctionError.self, from: data),
               let refreshFailure = CreatorYouTubePerformanceServiceError.refreshFailure(for: response.error) {
                throw refreshFailure
            }
            throw failure
        }
        let activeSession = try await authClient.auth.session
        guard activeSession.user.id == expectedOwnerID else {
            throw CreatorYouTubePerformanceServiceError.accountChanged
        }
        guard receipt.ok, receipt.platform == "youtube", receipt.reporting_period == "28d",
              (0...200).contains(receipt.video_count),
              CreatorYouTubePerformanceReceiptPolicy.accepts(
                periodStart: receipt.period_start,
                periodEnd: receipt.period_end,
                refreshedAt: receipt.refreshed_at
              ) else {
            throw CreatorYouTubePerformanceServiceError.invalidResponse
        }
        return receipt.video_count
    }

    private static func parse(
        _ rows: [CreatorYouTubePerformanceRow]
    ) throws -> [CreatorYouTubePerformanceAccount] {
        var accounts: [UUID: CreatorYouTubePerformanceAccount] = [:]
        let now = Date()
        for row in rows {
            guard row.platform == "youtube",
                  ["connected", "healthy", "permission_limited"].contains(row.connection_state),
                  ["never_synced", "syncing", "ready", "unavailable"].contains(row.sync_state) else {
                throw CreatorYouTubePerformanceServiceError.invalidResponse
            }
            let lastSuccessAt = row.last_success_at.flatMap(parseDate)
            let periodStart = row.period_start.flatMap(parseDay)
            let periodEnd = row.period_end.flatMap(parseDay)
            guard (row.last_success_at == nil || lastSuccessAt != nil),
                  (lastSuccessAt == nil || lastSuccessAt.map { $0 <= now } == true),
                  row.sync_state != "ready" || lastSuccessAt != nil else {
                throw CreatorYouTubePerformanceServiceError.invalidResponse
            }
            if let periodStart, let periodEnd {
                guard periodEnd >= periodStart else {
                    throw CreatorYouTubePerformanceServiceError.invalidResponse
                }
            } else if periodStart != nil || periodEnd != nil {
                throw CreatorYouTubePerformanceServiceError.invalidResponse
            }
            var account = accounts[row.connection_id] ?? CreatorYouTubePerformanceAccount(
                id: row.connection_id,
                displayName: row.display_handle ?? "Connected YouTube channel",
                syncState: row.sync_state,
                failureCode: row.failure_code,
                lastSuccessAt: lastSuccessAt,
                periodStart: periodStart,
                periodEnd: periodEnd,
                videos: []
            )
            guard account.displayName == (row.display_handle ?? "Connected YouTube channel"),
                  account.syncState == row.sync_state,
                  account.failureCode == row.failure_code,
                  account.lastSuccessAt == lastSuccessAt,
                  account.periodStart == periodStart, account.periodEnd == periodEnd else {
                throw CreatorYouTubePerformanceServiceError.invalidResponse
            }
            if row.video_id == nil, row.video_url == nil, row.retrieved_at == nil {
                guard row.reporting_period == nil,
                      row.period_start == nil, row.period_end == nil,
                      row.view_count == nil, row.like_count == nil,
                      row.comment_count == nil, row.share_count == nil,
                      row.estimated_minutes_watched == nil, row.verified == nil,
                      row.sync_state != "never_synced" || account.lastSuccessAt == nil else {
                    throw CreatorYouTubePerformanceServiceError.invalidResponse
                }
                accounts[row.connection_id] = account
                continue
            }
            guard row.sync_state != "never_synced",
                  let lastSuccessAt = account.lastSuccessAt,
                  row.reporting_period == "28d",
                  let videoID = row.video_id,
                  videoID.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
                  let rawURL = row.video_url, let url = URL(string: rawURL),
                  url.scheme == "https", url.host == "www.youtube.com", url.path == "/watch",
                  URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value == videoID,
                  let start = periodStart,
                  let end = periodEnd, end >= start,
                  account.periodStart == start, account.periodEnd == end,
                  let retrievedAtValue = row.retrieved_at, let retrievedAt = parseDate(retrievedAtValue),
                  retrievedAt <= now,
                  retrievedAt <= lastSuccessAt,
                  row.verified == true,
                  let views = row.view_count, views >= 0,
                  let likes = row.like_count,
                  let comments = row.comment_count, comments >= 0,
                  let shares = row.share_count, shares >= 0,
                  let watchMinutes = row.estimated_minutes_watched, watchMinutes >= 0,
                  !account.videos.contains(where: { $0.id == videoID }) else {
                throw CreatorYouTubePerformanceServiceError.invalidResponse
            }
            var videos = account.videos
            videos.append(CreatorYouTubePerformanceVideo(
                id: videoID, url: url, views: views, likes: likes,
                comments: comments, shares: shares,
                estimatedMinutesWatched: watchMinutes, retrievedAt: retrievedAt
            ))
            account = CreatorYouTubePerformanceAccount(
                id: account.id, displayName: account.displayName,
                syncState: account.syncState, failureCode: account.failureCode,
                lastSuccessAt: account.lastSuccessAt,
                periodStart: account.periodStart, periodEnd: account.periodEnd,
                videos: videos
            )
            accounts[row.connection_id] = account
        }
        return accounts.values.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }.map { account in
            CreatorYouTubePerformanceAccount(
                id: account.id, displayName: account.displayName,
                syncState: account.syncState, failureCode: account.failureCode,
                lastSuccessAt: account.lastSuccessAt,
                periodStart: account.periodStart, periodEnd: account.periodEnd,
                videos: account.videos.sorted { $0.views > $1.views }
            )
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }

    private static func parseDay(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else {
            return nil
        }
        return date
    }
}

private struct CreatorInstagramPerformanceRow: Decodable {
    let connection_id: UUID
    let display_handle: String?
    let connection_state: String
    let sync_state: String
    let failure_code: String?
    let last_success_at: String?
    let follower_count: Int64?
    let media_count: Int64?
    let retrieved_at: String?
    let verified: Bool?
}

private struct CreatorInstagramPerformanceRefreshParameters: Encodable {
    let action = "refresh"
    let connection_id: UUID
}

private struct CreatorInstagramPerformanceRefreshReceipt: Decodable {
    let ok: Bool
    let platform: String
    let reporting_period: String
    let follower_count: Int64
    let media_count: Int64
    let retrieved_at: String
}

struct CreatorInstagramPerformanceAccount: Identifiable, Equatable {
    let id: UUID
    let displayHandle: String
    let syncState: String
    let failureCode: String?
    let lastSuccessAt: Date?
    let followerCount: Int64?
    let mediaCount: Int64?
    let retrievedAt: Date?
    let hasVerifiedSnapshot: Bool

    var requiresReconnect: Bool {
        failureCode == "token_expired" || failureCode == "permission_revoked"
    }
}

enum CreatorInstagramPerformanceServiceError: Error, Equatable {
    case accountChanged
    case invalidResponse
    case reconnectRequired
    case retrySoon
    case connectionUnavailable

    static func refreshFailure(for code: String) -> Self? {
        switch code {
        case "reconnect_instagram", "permission_unavailable": .reconnectRequired
        case "try_again_shortly", "sync_in_progress": .retrySoon
        case "connection_unavailable": .connectionUnavailable
        default: nil
        }
    }

    var refreshMessage: String {
        switch self {
        case .reconnectRequired:
            "Reconnect Instagram in Profile → Social accounts to restore access."
        case .retrySoon:
            "Instagram profile counts can refresh again shortly."
        case .connectionUnavailable:
            "This Instagram connection changed or is unavailable. Refresh and try again."
        case .accountChanged, .invalidResponse:
            "Instagram metrics couldn’t refresh. Try again shortly."
        }
    }
}

enum CreatorInstagramPerformanceService {
    static func load(expectedOwnerID: UUID) async throws -> [CreatorInstagramPerformanceAccount] {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorInstagramPerformanceServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorInstagramPerformanceRow] = try await requestClient
            .rpc("get_my_instagram_performance")
            .execute().value
        let activeSession = try await authClient.auth.session
        guard activeSession.user.id == expectedOwnerID else {
            throw CreatorInstagramPerformanceServiceError.accountChanged
        }
        return try parse(rows)
    }

    static func refresh(connectionID: UUID, expectedOwnerID: UUID) async throws {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorInstagramPerformanceServiceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let receipt: CreatorInstagramPerformanceRefreshReceipt
        do {
            receipt = try await requestClient.functions.invoke(
                "instagram-performance",
                options: .init(body: CreatorInstagramPerformanceRefreshParameters(connection_id: connectionID))
            )
        } catch let failure as FunctionsError {
            guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
                throw CreatorInstagramPerformanceServiceError.accountChanged
            }
            if case let .httpError(_, data) = failure,
               let response = try? JSONDecoder().decode(CreatorPerformanceRefreshFunctionError.self, from: data),
               let refreshFailure = CreatorInstagramPerformanceServiceError.refreshFailure(for: response.error) {
                throw refreshFailure
            }
            throw failure
        }
        let activeSession = try await authClient.auth.session
        guard activeSession.user.id == expectedOwnerID else {
            throw CreatorInstagramPerformanceServiceError.accountChanged
        }
        guard receipt.ok, receipt.platform == "instagram",
              receipt.reporting_period == "current_profile_snapshot",
              receipt.follower_count >= 0, receipt.media_count >= 0,
              let retrievedAt = parseDate(receipt.retrieved_at), retrievedAt <= Date() else {
            throw CreatorInstagramPerformanceServiceError.invalidResponse
        }
    }

    private static func parse(
        _ rows: [CreatorInstagramPerformanceRow]
    ) throws -> [CreatorInstagramPerformanceAccount] {
        let now = Date()
        let accounts = try rows.map { row in
            guard ["connected", "healthy", "permission_limited"].contains(row.connection_state),
                  ["never_synced", "syncing", "ready", "unavailable"].contains(row.sync_state) else {
                throw CreatorInstagramPerformanceServiceError.invalidResponse
            }
            let lastSuccessAt = row.last_success_at.flatMap(parseDate)
            guard (row.last_success_at == nil || lastSuccessAt.map { $0 <= now } == true),
                  row.sync_state != "ready" || lastSuccessAt != nil else {
                throw CreatorInstagramPerformanceServiceError.invalidResponse
            }
            let snapshotIsAbsent = row.follower_count == nil && row.media_count == nil
                && row.retrieved_at == nil && row.verified == nil
            let snapshot: (followers: Int64, media: Int64, retrievedAt: Date)?
            if snapshotIsAbsent {
                snapshot = nil
            } else {
                guard let followers = row.follower_count, followers >= 0,
                      let media = row.media_count, media >= 0,
                      let retrievedAtValue = row.retrieved_at,
                      let retrievedAt = parseDate(retrievedAtValue),
                      retrievedAt <= now,
                      row.verified == true else {
                    throw CreatorInstagramPerformanceServiceError.invalidResponse
                }
                snapshot = (followers, media, retrievedAt)
            }
            return CreatorInstagramPerformanceAccount(
                id: row.connection_id,
                displayHandle: row.display_handle ?? "Connected Instagram account",
                syncState: row.sync_state,
                failureCode: row.failure_code,
                lastSuccessAt: lastSuccessAt,
                followerCount: snapshot?.followers,
                mediaCount: snapshot?.media,
                retrievedAt: snapshot?.retrievedAt,
                hasVerifiedSnapshot: snapshot != nil
            )
        }
        return accounts.sorted {
            $0.displayHandle.localizedCaseInsensitiveCompare($1.displayHandle) == .orderedAscending
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        return standard.date(from: value)
    }
}
