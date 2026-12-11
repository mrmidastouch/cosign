import Foundation

@main
enum CreatorYouTubePerformanceReceiptPolicyTests {
    static func main() {
        let permission = CreatorYouTubePerformanceServiceError.refreshFailure(for: "permission_required")
        precondition(permission == .permissionRequired && permission?.clearsCachedReport == true)
        let expired = CreatorYouTubePerformanceServiceError.refreshFailure(for: "reconnect_required")
        precondition(expired == .reconnectRequired && expired?.clearsCachedReport == true)
        let inProgress = CreatorYouTubePerformanceServiceError.refreshFailure(for: "sync_in_progress")
        precondition(inProgress == .syncInProgress && inProgress?.clearsCachedReport == false)
        let unavailable = CreatorYouTubePerformanceServiceError.refreshFailure(for: "connection_unavailable")
        precondition(unavailable == .connectionUnavailable && unavailable?.clearsCachedReport == false)
        precondition(CreatorYouTubePerformanceServiceError.refreshFailure(for: "performance_refresh_failed") == nil)

        precondition(CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-01",
            periodEnd: "2026-10-28",
            refreshedAt: "2026-10-31T12:00:00.000Z"
        ))
        precondition(CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-01",
            periodEnd: "2026-10-28",
            refreshedAt: "2026-11-01T01:00:00Z"
        ))
        precondition(!CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-02",
            periodEnd: "2026-10-28",
            refreshedAt: "2026-10-31T12:00:00Z"
        ))
        precondition(!CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-09-30",
            periodEnd: "2026-10-28",
            refreshedAt: "2026-10-31T12:00:00Z"
        ))
        precondition(!CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-29",
            periodEnd: "2026-10-28",
            refreshedAt: "2026-10-31T12:00:00Z"
        ))
        precondition(!CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-02",
            periodEnd: "2026-10-29",
            refreshedAt: "2026-10-31T12:00:00Z"
        ))
        precondition(!CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-01",
            periodEnd: "2026-10-28",
            refreshedAt: "not-a-timestamp"
        ))
        precondition(!CreatorYouTubePerformanceReceiptPolicy.accepts(
            periodStart: "2026-10-01",
            periodEnd: "2026/10/28",
            refreshedAt: "2026-10-31T12:00:00Z"
        ))

        print("Creator YouTube performance receipt policy tests passed.")
    }
}
