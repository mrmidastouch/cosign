import Foundation

private struct PostgrestError: Error { let code: String? }

@MainActor
private enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity?
}

@MainActor
private enum CreatorCampaignCalendarService {
    static var requests: [EmailRecoverySessionPolicy.Identity] = []
    static var replies: [Result<CreatorDeadlineWidgetRecord?, PostgrestError>] = []
    static var beforeReply: (() async -> Void)?

    static func widgetDeadline(expectedSession: EmailRecoverySessionPolicy.Identity) async throws -> CreatorDeadlineWidgetRecord? {
        requests.append(expectedSession)
        precondition(!replies.isEmpty, "Unexpected widget deadline request")
        let reply = replies.removeFirst()
        let hook = beforeReply
        beforeReply = nil
        await Task.yield()
        await hook?()
        return try reply.get()
    }
}

@MainActor
private enum FixtureDeadlineStore {
    static let widgetKind = CosignCreatorDeadlineWidgetSnapshotStore.widgetKind
    static var store: CosignCreatorPrivateWidgetStore!

    static func load() -> CosignCreatorDeadlineWidgetSnapshot? { store.deadline() }

    static func save(_ snapshot: CosignCreatorDeadlineWidgetSnapshot, binding: CreatorWidgetBinding) -> Bool {
        store.saveDeadline(snapshot, binding: binding)
    }

    static func clear(binding: CreatorWidgetBinding) -> Bool { store.clearDeadline(binding: binding) }
}

@MainActor
private final class WidgetCenter {
    static let shared = WidgetCenter()
    private(set) var reloads = 0

    func reloadTimelines(ofKind kind: String) {
        precondition(kind == FixtureDeadlineStore.widgetKind)
        reloads += 1
    }
}

// Insert production deadline bridge and binding declarations.

@main
@MainActor
private enum CreatorDeadlineWidgetBridgeTests {
    private static let owner = UUID()
    private static let authSession = UUID()
    private static let identity = EmailRecoverySessionPolicy.Identity(ownerID: owner, sessionID: authSession)

    static func main() async {
        let suiteName = "cosign.creator-deadline-bridge-fixture.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        FixtureDeadlineStore.store = CosignCreatorPrivateWidgetStore(defaults: defaults)
        EmailAuthService.activeRecoveryIdentity = identity

        await requiresActiveBinding()
        await authoritativeReadAndEmptyResult()
        await compatibilityFallbackAndFailureRetention()
        await newerRefreshWins()
        await replacementBindingDiscardsLateReplies()
        precondition(CreatorCampaignCalendarService.replies.isEmpty)
        print("Creator deadline widget bridge passed authoritative empty, compatibility fallback, transient failure and request/binding fences.")
    }

    private static func requiresActiveBinding() async {
        await refresh()
        precondition(CreatorCampaignCalendarService.requests.isEmpty)
        precondition(FixtureDeadlineStore.store.activate(ownerID: owner, authSessionID: authSession))
        EmailAuthService.activeRecoveryIdentity = .init(ownerID: owner, sessionID: UUID())
        await refresh()
        precondition(CreatorCampaignCalendarService.requests.isEmpty,
                     "An old request cannot read with a newer Auth session for the same bound owner.")
        EmailAuthService.activeRecoveryIdentity = identity
    }

    private static func authoritativeReadAndEmptyResult() async {
        let authoritative = record(title: "  Confirmed deadline  ")
        let cached = deadline(title: "Cached deadline", dueOffset: 3600)
        CreatorCampaignCalendarService.replies = [.success(authoritative)]
        await refresh(fallback: [cached])
        precondition(CreatorCampaignCalendarService.requests == [identity])
        precondition(FixtureDeadlineStore.load()?.dealID == authoritative.deal_id.uuidString.lowercased())
        precondition(FixtureDeadlineStore.load()?.title == "Confirmed deadline")
        precondition(FixtureDeadlineStore.load()?.brandName == "Fixture Brand")

        let reloads = WidgetCenter.shared.reloads
        CreatorCampaignCalendarService.replies = [.success(authoritative)]
        await refresh(fallback: [cached])
        precondition(WidgetCenter.shared.reloads == reloads, "An equivalent deadline must not reload the timeline.")

        CreatorCampaignCalendarService.replies = [.success(nil)]
        await refresh(fallback: [cached])
        precondition(FixtureDeadlineStore.load() == nil && WidgetCenter.shared.reloads == reloads + 1,
                     "An authoritative empty response must remove the deadline, even with cached Calendar rows.")
    }

    private static func compatibilityFallbackAndFailureRetention() async {
        let far = deadline(title: "Later due", dueOffset: 7200)
        let soon = deadline(title: "Nearest due", dueOffset: 3600)
        let overdue = deadline(title: "Already due", dueOffset: -3600)
        CreatorCampaignCalendarService.replies = [.failure(.init(code: "PGRST202"))]
        await refresh(fallback: [far, overdue, soon])
        let confirmed = FixtureDeadlineStore.load()
        precondition(confirmed?.dealID == soon.deal_id.uuidString.lowercased())

        let reloads = WidgetCenter.shared.reloads
        CreatorCampaignCalendarService.replies = [.failure(.init(code: "PGRST202"))]
        await refresh()
        precondition(FixtureDeadlineStore.load() == confirmed && WidgetCenter.shared.reloads == reloads,
                     "An older backend without loaded Calendar rows must preserve the confirmed deadline.")

        CreatorCampaignCalendarService.replies = [.failure(.init(code: "08006"))]
        await refresh(fallback: [far])
        precondition(FixtureDeadlineStore.load() == confirmed && WidgetCenter.shared.reloads == reloads,
                     "A transient server error must preserve the last confirmed deadline.")

        CreatorCampaignCalendarService.replies = [.failure(.init(code: "42501"))]
        await refresh(fallback: [far])
        precondition(FixtureDeadlineStore.load() == nil, "An access denial must clear the bound deadline.")
    }

    private static func newerRefreshWins() async {
        let older = record(title: "Late old reply")
        let fallback = deadline(title: "Stale fallback", dueOffset: 3600)
        for staleReply in [Result<CreatorDeadlineWidgetRecord?, PostgrestError>.success(older), .success(nil),
                           .failure(.init(code: "PGRST202"))] {
            let current = record(title: "Latest confirmed deadline")
            CreatorCampaignCalendarService.replies = [staleReply, .success(current)]
            CreatorCampaignCalendarService.beforeReply = { await refresh() }
            let reloads = WidgetCenter.shared.reloads
            await refresh(fallback: [fallback])
            precondition(FixtureDeadlineStore.load()?.dealID == current.deal_id.uuidString.lowercased())
            precondition(WidgetCenter.shared.reloads == reloads + 1,
                         "Only the latest refresh may publish, clear or use the fallback.")
        }
    }

    private static func replacementBindingDiscardsLateReplies() async {
        for staleRecord in [record(title: "Pre-invalidation reply"), nil] {
            let earlierBinding = FixtureDeadlineStore.store.activeBinding!
            let retained = record(title: "Replacement binding deadline")
            CreatorCampaignCalendarService.replies = [.success(staleRecord)]
            CreatorCampaignCalendarService.beforeReply = {
                FixtureDeadlineStore.store.invalidate()
                precondition(FixtureDeadlineStore.store.activate(ownerID: owner, authSessionID: authSession))
                let currentBinding = FixtureDeadlineStore.store.activeBinding!
                precondition(currentBinding != earlierBinding && currentBinding.authSessionID == earlierBinding.authSessionID)
                let snapshot = CosignCreatorDeadlineWidgetSnapshot(
                    ownerID: owner.uuidString.lowercased(), dealID: retained.deal_id.uuidString.lowercased(),
                    title: retained.title!, brandName: "Fixture Brand", dueAt: retained.dueDate!, updatedAt: .now
                )
                precondition(FixtureDeadlineStore.save(snapshot, binding: currentBinding))
            }
            let reloads = WidgetCenter.shared.reloads
            await refresh()
            precondition(FixtureDeadlineStore.load()?.dealID == retained.deal_id.uuidString.lowercased())
            precondition(WidgetCenter.shared.reloads == reloads,
                         "A refresh that predates binding invalidation must not overwrite or clear the new binding.")
        }
    }

    private static func refresh(fallback: [CreatorCampaignDeadline]? = nil) async {
        await CreatorDeadlineWidgetTimelineBridge.refresh(expectedSession: identity, fallbackDeadlines: fallback)
    }

    private static func record(title: String) -> CreatorDeadlineWidgetRecord {
        .init(deal_id: UUID(), title: title, brand_display_name: "  Fixture Brand  ",
              due_at: Date.now.addingTimeInterval(3600).ISO8601Format())
    }

    private static func deadline(title: String, dueOffset: TimeInterval) -> CreatorCampaignDeadline {
        .init(deal_id: UUID(), campaign_id: UUID(), campaign_version: 1,
              due_at: Date.now.addingTimeInterval(dueOffset).ISO8601Format(), deal_stage: .inProgress,
              title: title, brand_profile_id: UUID(), brand_handle: "fixture-brand", brand_display_name: "Fixture Brand",
              post_tracking_eligible: nil, linked_post_count: 0, post_tracking_platform: nil)
    }
}
