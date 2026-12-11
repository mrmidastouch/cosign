import Foundation

struct CosignCreatorWidgetSnapshot: Codable, Equatable, Sendable {
    let ownerID: String
    let creditsBalance: Int
    let currentRankName: String?
    let currentRankCredits: Int
    let nextRankName: String?
    let nextRankCredits: Int?
    let updatedAt: Date

    var creditsToNextRank: Int? {
        nextRankCredits.map { max(0, $0 - creditsBalance) }
    }

    var progressFraction: Double {
        guard let nextRankCredits else { return 1 }
        let span = nextRankCredits - currentRankCredits
        guard span > 0 else { return 0 }
        return min(1, max(0, Double(creditsBalance - currentRankCredits) / Double(span)))
    }

    var isValid: Bool {
        guard UUID(uuidString: ownerID) != nil,
              creditsBalance >= 0,
              currentRankCredits >= 0,
              currentRankCredits <= creditsBalance else { return false }
        if let currentRankName,
           currentRankName.isEmpty || currentRankName != currentRankName.trimmingCharacters(in: .whitespacesAndNewlines) {
            return false
        }
        if let nextRankName,
           nextRankName.isEmpty || nextRankName != nextRankName.trimmingCharacters(in: .whitespacesAndNewlines) {
            return false
        }
        if let nextRankCredits {
            guard nextRankCredits > creditsBalance,
                  nextRankName != nil else { return false }
        } else if nextRankName != nil {
            return false
        }
        return true
    }
}

enum CosignCreatorWidgetSnapshotStore {
    static let appGroupIdentifier = "group.com.join-cosign.shared"
    static let widgetKind = "CosignCreatorProgressWidget"
    static let creatorProgressRouteKey = "creator-progress"
    static let pendingRouteDefaultsKey = "cosign.pending-widget-route.v1"
    static let creatorProgressURL = URL(string: "com.join-cosign.ios://creator-progress")

    static func isCreatorProgressURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        return components.scheme?.lowercased() == "com.join-cosign.ios"
            && components.host?.lowercased() == creatorProgressRouteKey
            && components.path.isEmpty
            && components.query == nil
            && components.fragment == nil
    }

    @discardableResult
    static func save(
        _ snapshot: CosignCreatorWidgetSnapshot, binding: CosignCreatorPrivateWidgetStore.Binding
    ) -> Bool {
        CosignCreatorPrivateWidgetStore.shared?.saveProgress(snapshot, binding: binding) ?? false
    }

    static func load() -> CosignCreatorWidgetSnapshot? {
        CosignCreatorPrivateWidgetStore.shared?.progress()
    }
}

/// A compact, public campaign card used by the Creator Board Home Screen widget.
/// It contains only data already visible on the public campaign Board.
struct CosignCreatorCampaignWidgetSnapshot: Codable, Equatable, Sendable {
    let campaignID: String
    let title: String
    let brandName: String
    let campaignType: String
    let compensation: String?
    let applicationsCloseAt: Date?
    let updatedAt: Date

    func acceptsApplications(at date: Date) -> Bool {
        applicationsCloseAt.map { $0 > date } ?? true
    }

    func nextApplicationsCloseEntry(after date: Date) -> Date? {
        guard let applicationsCloseAt, applicationsCloseAt > date else { return nil }
        return applicationsCloseAt
    }

    var isValid: Bool {
        guard UUID(uuidString: campaignID) != nil,
              Self.validText(title, maximumLength: 120),
              Self.validText(brandName, maximumLength: 80),
              ["TikTok Shop", "UGC", "Meta Ads"].contains(campaignType) else { return false }
        if let compensation, !Self.validText(compensation, maximumLength: 32) { return false }
        return true
    }

    private static func validText(_ value: String, maximumLength: Int) -> Bool {
        !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.count <= maximumLength
            && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
}

enum CosignCreatorCampaignWidgetSnapshotStore {
    static let appGroupIdentifier = CosignCreatorWidgetSnapshotStore.appGroupIdentifier
    static let storageKey = "cosign.creator-campaign-widget.v1"
    static let widgetKind = "CosignCreatorCampaignWidget"
    static let boardRouteKey = "creator-board"
    static let boardURL = URL(string: "com.join-cosign.ios://creator-board")

    static func boardURL(for campaignID: UUID) -> URL? {
        var components = URLComponents()
        components.scheme = "com.join-cosign.ios"
        components.host = boardRouteKey
        components.queryItems = [
            URLQueryItem(name: "campaign", value: campaignID.uuidString.lowercased())
        ]
        return components.url
    }

    static func campaignID(from url: URL) -> UUID? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.caseInsensitiveCompare("com.join-cosign.ios") == .orderedSame,
              components.host?.caseInsensitiveCompare(boardRouteKey) == .orderedSame,
              components.path.isEmpty, components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil,
              let queryItems = components.queryItems, queryItems.count == 1,
              queryItems[0].name == "campaign",
              let value = queryItems[0].value,
              let campaignID = UUID(uuidString: value),
              campaignID.uuidString.caseInsensitiveCompare(value) == .orderedSame else {
            return nil
        }
        return campaignID
    }

    static func isBoardURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        let isBoardRoot = components.scheme?.caseInsensitiveCompare("com.join-cosign.ios") == .orderedSame
            && components.host?.caseInsensitiveCompare(boardRouteKey) == .orderedSame
            && components.path.isEmpty
            && components.user == nil
            && components.password == nil
            && components.port == nil
            && components.fragment == nil
        guard isBoardRoot else { return false }
        return (components.queryItems?.isEmpty ?? true) || campaignID(from: url) != nil
    }

    @discardableResult
    static func save(_ snapshot: CosignCreatorCampaignWidgetSnapshot) -> Bool {
        guard snapshot.isValid,
              let defaults = UserDefaults(suiteName: appGroupIdentifier),
              let data = try? JSONEncoder().encode(snapshot) else { return false }
        defaults.set(data, forKey: storageKey)
        return true
    }

    static func load() -> CosignCreatorCampaignWidgetSnapshot? {
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier),
              let data = defaults.data(forKey: storageKey),
              let snapshot = try? JSONDecoder().decode(CosignCreatorCampaignWidgetSnapshot.self, from: data),
              snapshot.isValid else { return nil }
        return snapshot
    }

    static func clear() {
        UserDefaults(suiteName: appGroupIdentifier)?.removeObject(forKey: storageKey)
    }
}

/// A private, account-bound snapshot of the next accepted-deal deadline.
/// The widget extension reads only this last-confirmed value from the App Group;
/// it never requests account credentials or contacts the backend.
struct CosignCreatorDeadlineWidgetSnapshot: Codable, Equatable, Sendable {
    let ownerID: String
    let dealID: String
    let title: String
    let brandName: String
    let dueAt: Date
    let updatedAt: Date

    var isValid: Bool {
        UUID(uuidString: ownerID) != nil
            && UUID(uuidString: dealID) != nil
            && Self.validText(title, maximumLength: 120)
            && Self.validText(brandName, maximumLength: 80)
            && dueAt.timeIntervalSince1970.isFinite
            && updatedAt.timeIntervalSince1970.isFinite
            && dueAt > .distantPast
            && updatedAt > .distantPast
    }

    private static func validText(_ value: String, maximumLength: Int) -> Bool {
        !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.count <= maximumLength
            && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
}

enum CosignCreatorDeadlineWidgetSnapshotStore {
    static let widgetKind = "CosignCreatorDeadlineWidget"
    static let calendarRouteKey = "creator-calendar"
    static let calendarURL = URL(string: "com.join-cosign.ios://creator-calendar")

    static func calendarURL(for dealID: UUID) -> URL? {
        var components = URLComponents()
        components.scheme = "com.join-cosign.ios"
        components.host = calendarRouteKey
        components.queryItems = [
            URLQueryItem(name: "deal", value: dealID.uuidString.lowercased())
        ]
        return components.url
    }

    static func dealID(from url: URL) -> UUID? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.caseInsensitiveCompare("com.join-cosign.ios") == .orderedSame,
              components.host?.caseInsensitiveCompare(calendarRouteKey) == .orderedSame,
              components.path.isEmpty, components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil,
              let queryItems = components.queryItems, queryItems.count == 1,
              queryItems[0].name == "deal",
              let value = queryItems[0].value,
              let dealID = UUID(uuidString: value),
              dealID.uuidString.caseInsensitiveCompare(value) == .orderedSame else {
            return nil
        }
        return dealID
    }

    static func isCalendarURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        let isCalendarRoot = components.scheme?.caseInsensitiveCompare("com.join-cosign.ios") == .orderedSame
            && components.host?.caseInsensitiveCompare(calendarRouteKey) == .orderedSame
            && components.path.isEmpty
            && components.user == nil
            && components.password == nil
            && components.port == nil
            && components.fragment == nil
        guard isCalendarRoot else { return false }
        return (components.queryItems?.isEmpty ?? true) || dealID(from: url) != nil
    }

    @discardableResult
    static func save(
        _ snapshot: CosignCreatorDeadlineWidgetSnapshot, binding: CosignCreatorPrivateWidgetStore.Binding
    ) -> Bool {
        CosignCreatorPrivateWidgetStore.shared?.saveDeadline(snapshot, binding: binding) ?? false
    }

    static func load() -> CosignCreatorDeadlineWidgetSnapshot? {
        CosignCreatorPrivateWidgetStore.shared?.deadline()
    }

    static func clear(binding: CosignCreatorPrivateWidgetStore.Binding) -> Bool {
        CosignCreatorPrivateWidgetStore.shared?.clearDeadline(binding: binding) ?? false
    }
}

/// Publishes the confirmed account and both private widget snapshots as one record.
/// The app owns session changes and writes. The widget extension only reads them.
struct CosignCreatorPrivateWidgetStore {
    struct Binding: Codable, Equatable {
        let ownerID: UUID
        let authSessionID: UUID
        let generation: UUID
    }

    private struct Session: Codable {
        let binding: Binding
        var progress: CosignCreatorWidgetSnapshot?
        var deadline: CosignCreatorDeadlineWidgetSnapshot?
    }

    private static let sessionKey = "cosign.creator-private-widget-session.v1"
    private static let legacyProgressKey = "cosign.creator-progress-widget.v1"
    private static let legacyDeadlineKey = "cosign.creator-deadline-widget.v1"

    let defaults: UserDefaults

    static var shared: Self? {
        UserDefaults(suiteName: CosignCreatorWidgetSnapshotStore.appGroupIdentifier)
            .map { Self(defaults: $0) }
    }

    var activeBinding: Binding? { load()?.binding }

    @discardableResult
    func activate(ownerID: UUID, authSessionID: UUID) -> Bool {
        if let activeBinding, activeBinding.ownerID == ownerID,
           activeBinding.authSessionID == authSessionID { return false }
        invalidate()
        let binding = Binding(ownerID: ownerID, authSessionID: authSessionID, generation: UUID())
        return save(Session(binding: binding, progress: nil, deadline: nil))
    }

    func invalidate() {
        defaults.removeObject(forKey: Self.sessionKey)
        defaults.removeObject(forKey: Self.legacyProgressKey)
        defaults.removeObject(forKey: Self.legacyDeadlineKey)
    }

    @discardableResult
    func saveProgress(_ snapshot: CosignCreatorWidgetSnapshot, binding: Binding) -> Bool {
        guard var session = load(), session.binding == binding, snapshot.isValid,
              UUID(uuidString: snapshot.ownerID) == binding.ownerID else { return false }
        session.progress = snapshot
        return save(session)
    }

    @discardableResult
    func saveDeadline(_ snapshot: CosignCreatorDeadlineWidgetSnapshot, binding: Binding) -> Bool {
        guard var session = load(), session.binding == binding, snapshot.isValid,
              UUID(uuidString: snapshot.ownerID) == binding.ownerID else { return false }
        session.deadline = snapshot
        return save(session)
    }

    func progress() -> CosignCreatorWidgetSnapshot? {
        guard let session = load(), let snapshot = session.progress, snapshot.isValid,
              UUID(uuidString: snapshot.ownerID) == session.binding.ownerID else { return nil }
        return snapshot
    }

    func deadline() -> CosignCreatorDeadlineWidgetSnapshot? {
        guard let session = load(), let snapshot = session.deadline, snapshot.isValid,
              UUID(uuidString: snapshot.ownerID) == session.binding.ownerID else { return nil }
        return snapshot
    }

    @discardableResult
    func clearDeadline(binding: Binding) -> Bool {
        guard var session = load(), session.binding == binding,
              session.deadline != nil else { return false }
        session.deadline = nil
        return save(session)
    }

    private func load() -> Session? {
        guard let data = defaults.data(forKey: Self.sessionKey) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    @discardableResult
    private func save(_ session: Session) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else { return false }
        defaults.set(data, forKey: Self.sessionKey)
        return true
    }
}
