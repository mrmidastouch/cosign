import Foundation

@main
private struct CreatorPerformanceRefreshFailurePolicyTests {
    static func main() {
        precondition(snapshot().isEmpty,
                     "An account row without any snapshot values is a valid empty report.")
        let partialSnapshots = [
            snapshot(contentID: "42"),
            snapshot(contentURL: "https://www.tiktok.com/@creator/video/42"),
            snapshot(contentCreatedAt: "2026-11-22T12:00:00Z"),
            snapshot(reportingPeriod: "lifetime_snapshot"),
            snapshot(periodStartAt: "2026-11-22T12:00:00Z"),
            snapshot(periodEndAt: "2026-11-22T12:01:00Z"),
            snapshot(viewCount: 10),
            snapshot(likeCount: 2),
            snapshot(commentCount: 1),
            snapshot(shareCount: 0),
            snapshot(retrievedAt: "2026-11-22T12:01:00Z"),
            snapshot(verified: true),
        ]
        precondition(partialSnapshots.allSatisfy { !$0.isEmpty },
                     "Any partial snapshot metadata or metric must enter full-row validation.")

        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "provider_not_configured"
        ) == .providerUnavailable)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "permission_required"
        ) == .permissionRequired)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "reconnect_required"
        ) == .reconnectRequired)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "rate_limited"
        ) == .retrySoon)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "sync_in_progress"
        ) == .retrySoon)
        for code in ["permission_required", "reconnect_required"] {
            precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(for: code).confirmsAuthorizationLoss)
        }
        for code in [
            "sync_in_progress", "rate_limited", "campaign_post_tracking_unavailable", "connection_unavailable",
            "performance_refresh_failed", "provider_not_configured", "auth_required", "unexpected"
        ] {
            precondition(!CreatorPerformanceRefreshFailurePolicy.serviceError(for: code).confirmsAuthorizationLoss)
        }
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "connection_unavailable"
        ) == .connectionUnavailable)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "campaign_post_tracking_unavailable"
        ) == .campaignSelectionUnavailable)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "performance_refresh_failed"
        ) == .providerSyncFailed)
        precondition(CreatorPerformanceRefreshFailurePolicy.serviceError(
            for: "unexpected"
        ) == .invalidResponse)

        precondition(
            CreatorPerformanceServiceError.permissionRequired.recoveryMessage(context: .performance)
                == "TikTok needs its approved read-only video access to refresh performance data."
        )
        precondition(
            CreatorPerformanceServiceError.permissionRequired.recoveryMessage(context: .campaignPosts)
                == "TikTok needs its approved read-only video access to refresh campaign posts."
        )
        precondition(
            CreatorPerformanceServiceError.providerUnavailable.recoveryMessage(context: .campaignPosts)
                .contains("No posts or links were changed.")
        )

        print("TikTok performance and campaign-post error policy checks passed.")
    }

    private static func snapshot(
        contentID: String? = nil,
        contentURL: String? = nil,
        contentCreatedAt: String? = nil,
        reportingPeriod: String? = nil,
        periodStartAt: String? = nil,
        periodEndAt: String? = nil,
        viewCount: Int64? = nil,
        likeCount: Int64? = nil,
        commentCount: Int64? = nil,
        shareCount: Int64? = nil,
        retrievedAt: String? = nil,
        verified: Bool? = nil
    ) -> CreatorPerformanceSnapshotPayload {
        CreatorPerformanceSnapshotPayload(
            contentID: contentID,
            contentURL: contentURL,
            contentCreatedAt: contentCreatedAt,
            reportingPeriod: reportingPeriod,
            periodStartAt: periodStartAt,
            periodEndAt: periodEndAt,
            viewCount: viewCount,
            likeCount: likeCount,
            commentCount: commentCount,
            shareCount: shareCount,
            retrievedAt: retrievedAt,
            verified: verified
        )
    }
}
