import Foundation

private enum CreatorSocialConnectionStatus {
    case checking
    case unavailable
    case disconnected
    case connected

    var isConnected: Bool { self == .connected }
    var isResolved: Bool { self == .connected || self == .disconnected }
}

private enum EmailRecoverySessionPolicy {
    struct Identity: Equatable {
        let ownerID: UUID
        let sessionID: UUID?
    }
}

@MainActor private enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity?
}

private enum NativeTikTokConnectionOutcome: Equatable {
    case connected(connectionID: UUID)
    case recoveredConnection(connectionID: UUID)
    case cancelled
    case signInRequired
    case unavailable
    case accountMismatch
    case completionUnconfirmed
    case failed
}

private enum NativeTikTokSetupScope: Equatable {
    case profile
    case performance
    case campaign(UUID)
}

@MainActor private enum NativeTikTokConnectionService {
    enum Call: Equatable {
        case connect(UUID)
        case check(NativeTikTokSetupScope, UUID)
        case discard(NativeTikTokSetupScope, UUID)
    }

    static var calls: [Call] = []
    static var startResult = NativeTikTokConnectionOutcome.failed
    static var savedResult: NativeTikTokConnectionOutcome?
    static var discardResult = true
    static var afterCheck: (() -> Void)?

    static func connect(expectedOwnerID: UUID) async -> NativeTikTokConnectionOutcome {
        calls.append(.connect(expectedOwnerID))
        return startResult
    }

    static func resumeSavedSetup(
        scope: NativeTikTokSetupScope, expectedOwnerID: UUID
    ) async -> NativeTikTokConnectionOutcome? {
        calls.append(.check(scope, expectedOwnerID))
        let result = savedResult
        afterCheck?()
        return result
    }

    static func discardSavedSetup(scope: NativeTikTokSetupScope, expectedOwnerID: UUID) -> Bool {
        calls.append(.discard(scope, expectedOwnerID))
        return discardResult
    }

    static func reset() {
        calls = []
        startResult = .failed
        savedResult = nil
        discardResult = true
        afterCheck = nil
    }
}

@MainActor private final class PanelFixture {
    enum ScenePhase { case active, background }

    let expectedOwnerID: UUID?
    var scenePhase = ScenePhase.active
    var configured = true
    var connectionStatus = CreatorSocialConnectionStatus.disconnected
    private var displayedSession: EmailRecoverySessionPolicy.Identity?
    private var operation: Operation?
    private var outcome: NativeTikTokConnectionOutcome?
    private var discardFailed = false
    private(set) var refreshedConnections = 0

    init(expectedOwnerID: UUID?) { self.expectedOwnerID = expectedOwnerID }

    private func onConnected() async { refreshedConnections += 1 }

    // Insert production panel methods.

    func updateSession() { updateDisplayedSession() }
    func start() async { await connect() }
    func check() async { await checkSavedSetup() }
    func discard() { discardSavedSetup() }

    var pending: Bool { awaitingRecovery }
    var linked: Bool { hasConnectedAccount }
    var status: String? { statusMessage }
    var busyChecking: Bool { checkingSavedSetup }

    func stageReplacementCheck() { operation = Operation(kind: .check) }
}

@main @MainActor private enum TikTokProfileRecoveryTests {
    static func main() async {
        await recoveredAccountRefreshesWithoutOpeningTikTok()
        await discardingTouchesOnlyPendingProfileSetup()
        await staleSessionsAndBackgroundCannotPublish()
        await freshSignInStillRequiresConfirmedAccountStatus()
        print("Creator TikTok profile recovery passed scoped check, discard, and session fencing tests.")
    }

    private static func recoveredAccountRefreshesWithoutOpeningTikTok() async {
        let (owner, panel) = signedInPanel()
        panel.connectionStatus = .checking
        NativeTikTokConnectionService.savedResult = .completionUnconfirmed
        await panel.check()
        precondition(panel.pending && !panel.linked && panel.refreshedConnections == 0)
        precondition(panel.status == "Your saved TikTok setup is awaiting confirmation.")
        await panel.start()
        precondition(NativeTikTokConnectionService.calls == [.check(.profile, owner)])

        NativeTikTokConnectionService.savedResult = .recoveredConnection(connectionID: UUID())
        await panel.check()
        precondition(panel.linked && !panel.pending && panel.refreshedConnections == 1)
        precondition(panel.status == nil)
        precondition(NativeTikTokConnectionService.calls == [.check(.profile, owner), .check(.profile, owner)])
    }

    private static func discardingTouchesOnlyPendingProfileSetup() async {
        let (owner, panel) = signedInPanel()
        panel.connectionStatus = .connected
        panel.discard()
        precondition(NativeTikTokConnectionService.calls.isEmpty)
        NativeTikTokConnectionService.savedResult = .completionUnconfirmed
        await panel.check()
        NativeTikTokConnectionService.discardResult = false
        panel.discard()
        precondition(panel.pending && panel.linked)
        precondition(panel.status == "Couldn’t discard the saved setup. Try again.")
        NativeTikTokConnectionService.discardResult = true
        panel.discard()
        precondition(!panel.pending && panel.linked && panel.status == nil)
        precondition(panel.refreshedConnections == 0)
        precondition(NativeTikTokConnectionService.calls == [
            .check(.profile, owner), .discard(.profile, owner), .discard(.profile, owner),
        ])
    }

    private static func staleSessionsAndBackgroundCannotPublish() async {
        let (owner, panel) = signedInPanel()
        panel.scenePhase = .background
        await panel.check()
        await panel.start()
        precondition(NativeTikTokConnectionService.calls.isEmpty)
        panel.scenePhase = .active

        NativeTikTokConnectionService.savedResult = .recoveredConnection(connectionID: UUID())
        NativeTikTokConnectionService.afterCheck = {
            EmailAuthService.activeRecoveryIdentity = .init(ownerID: owner, sessionID: UUID())
            panel.updateSession()
            panel.stageReplacementCheck()
        }
        await panel.check()
        precondition(panel.busyChecking && !panel.linked && panel.refreshedConnections == 0)

        NativeTikTokConnectionService.afterCheck = nil
        EmailAuthService.activeRecoveryIdentity = .init(ownerID: UUID(), sessionID: UUID())
        panel.updateSession()
        precondition(!panel.busyChecking)
        await panel.check()
        await panel.start()
        panel.discard()
        precondition(NativeTikTokConnectionService.calls == [.check(.profile, owner)])
    }

    private static func freshSignInStillRequiresConfirmedAccountStatus() async {
        let (owner, panel) = signedInPanel()
        panel.configured = false
        await panel.check()
        await panel.start()
        precondition(NativeTikTokConnectionService.calls.isEmpty)
        panel.configured = true
        panel.connectionStatus = .unavailable
        await panel.start()
        precondition(NativeTikTokConnectionService.calls.isEmpty)
        panel.connectionStatus = .disconnected
        NativeTikTokConnectionService.startResult = .connected(connectionID: UUID())
        await panel.start()
        precondition(NativeTikTokConnectionService.calls == [.connect(owner)])
        precondition(panel.linked && panel.refreshedConnections == 1)

        await panel.check()
        precondition(panel.linked && panel.refreshedConnections == 1)
        precondition(NativeTikTokConnectionService.calls == [.connect(owner), .check(.profile, owner)])
    }

    private static func signedInPanel() -> (UUID, PanelFixture) {
        NativeTikTokConnectionService.reset()
        let owner = UUID()
        EmailAuthService.activeRecoveryIdentity = .init(ownerID: owner, sessionID: UUID())
        let panel = PanelFixture(expectedOwnerID: owner)
        panel.updateSession()
        return (owner, panel)
    }
}
