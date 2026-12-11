import Foundation

// Insert model declarations.

@MainActor
private enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity?
}

@MainActor
private final class CirclePanelFixture {
    enum Phase { case active, background }
    enum Sheet { case report }
    enum Confirmation { case blockCreator, redact, other }

    struct Room {
        let visibility_revision = UUID()
    }

    let ownerID = UUID()
    let circleID = UUID()
    var isVisible = true
    var scenePhase: Phase = .active
    var accountVerified = true
    var userID: UUID?
    var selectedCircleID: UUID?
    var observedVisibilitySession: EmailRecoverySessionPolicy.Identity?
    var roomRequestID = UUID()
    var messageRequestID = UUID()
    var room: Room? = Room()
    var members = ["A private creator"]
    var messages = ["Private conversation"]
    var mentionedMessage: String? = "Private mention"
    var messageEcho: String? = "Pending message echo"
    var messageCursor: UUID? = UUID()
    var mentionCheckFailed = true
    var locatedInitialMessageID: UUID? = UUID()
    var messagesLoading = true
    var messagesRefreshing = true
    var messagesFailed = true
    var loadingOlder = true
    var olderFailed = true
    var joinRequests = ["Private applicant"]
    var joinRequestCursor: UUID? = UUID()
    var joinRequestsLoading = true
    var joinRequestsFailed = true
    var notifiedJoinRequest: String? = "An exact private applicant"
    var notifiedJoinRequestFailed = true
    var activeSheet: Sheet? = .report
    var confirmation: Confirmation? = .redact
    var pending: UUID? = UUID()
    var busy = true
    var messageDraft = "Unsent draft"
    var cancelledMessageRefreshes = 0
    var roomReads: [CreatorCircleVisibilityScope] = []
    var onRoomRead: (() -> Void)?

    init() {
        userID = ownerID
        selectedCircleID = circleID
        observedVisibilitySession = .init(ownerID: ownerID, sessionID: UUID())
        EmailAuthService.activeRecoveryIdentity = observedVisibilitySession
    }

    var scope: CreatorCircleVisibilityScope { visibilityScope! }

    func receive(_ scope: CreatorCircleVisibilityScope) async {
        await revalidateCircleVisibility(in: scope)
    }

    func checkRevision(_ revision: UUID?) -> Bool {
        clearCircleVisibilityCacheIfChanged(to: revision)
    }

    private func cancelRealtimeMessageRefresh() {
        cancelledMessageRefreshes += 1
    }

    private func loadRoom(_ circleID: UUID, expectedVisibility: CreatorCircleVisibilityScope) async {
        precondition(circleID == expectedVisibility.circleID)
        roomReads.append(expectedVisibility)
        onRoomRead?()
        await Task.yield()
    }

    // Insert panel declarations.
}

@main
@MainActor
enum CircleVisibilityRefreshTests {
    static func main() async {
        await clearsPrivateCacheBeforeRoomRead()
        await rejectsInactiveOrMismatchedEvents()
        verifiesPollingStillUsesVisibilityRevision()
        print("Circle visibility invalidations passed cache clearing, request generation and session scope checks.")
    }

    private static func clearsPrivateCacheBeforeRoomRead() async {
        let panel = CirclePanelFixture()
        let scope = panel.scope
        let oldRoomRequest = panel.roomRequestID
        let oldMessageRequest = panel.messageRequestID
        let savedAttempt = panel.pending
        panel.onRoomRead = { [unowned panel] in
            precondition(panel.roomRequestID != oldRoomRequest && panel.messageRequestID != oldMessageRequest)
            precondition(panel.members.isEmpty && panel.messages.isEmpty)
            precondition(panel.mentionedMessage == nil && panel.messageEcho == nil && panel.messageCursor == nil)
            precondition(panel.locatedInitialMessageID == nil && !panel.mentionCheckFailed && !panel.loadingOlder)
            precondition(panel.joinRequests.isEmpty && panel.notifiedJoinRequest == nil && panel.joinRequestCursor == nil)
            precondition(!panel.joinRequestsLoading && !panel.joinRequestsFailed && !panel.notifiedJoinRequestFailed)
            precondition(panel.activeSheet == nil && panel.confirmation == nil)
            precondition(panel.cancelledMessageRefreshes == 1)
            precondition(panel.busy && panel.pending == savedAttempt && panel.messageDraft == "Unsent draft")
        }
        await panel.receive(scope)
        precondition(panel.roomReads == [scope])
    }

    private static func rejectsInactiveOrMismatchedEvents() async {
        let changes: [(CirclePanelFixture) -> Void] = [
            { $0.scenePhase = .background },
            { $0.isVisible = false },
            { $0.accountVerified = false },
            { $0.userID = UUID() },
            { $0.selectedCircleID = UUID() },
            { _ in EmailAuthService.activeRecoveryIdentity = nil },
            { panel in
                panel.observedVisibilitySession = .init(ownerID: panel.ownerID, sessionID: nil)
                EmailAuthService.activeRecoveryIdentity = panel.observedVisibilitySession
            },
            { panel in
                EmailAuthService.activeRecoveryIdentity = .init(ownerID: panel.ownerID, sessionID: UUID())
            },
            { panel in
                panel.observedVisibilitySession = .init(ownerID: panel.ownerID, sessionID: UUID())
                EmailAuthService.activeRecoveryIdentity = panel.observedVisibilitySession
            },
        ]
        for change in changes {
            let panel = CirclePanelFixture()
            let scope = panel.scope
            let oldRoomRequest = panel.roomRequestID
            let oldMessageRequest = panel.messageRequestID
            change(panel)
            await panel.receive(scope)
            precondition(panel.roomReads.isEmpty && !panel.members.isEmpty && !panel.messages.isEmpty)
            precondition(panel.roomRequestID == oldRoomRequest && panel.messageRequestID == oldMessageRequest)
        }

        let panel = CirclePanelFixture()
        let scope = panel.scope
        let cancelled = Task { await panel.receive(scope) }
        cancelled.cancel()
        await cancelled.value
        precondition(panel.roomReads.isEmpty && panel.cancelledMessageRefreshes == 0)
    }

    private static func verifiesPollingStillUsesVisibilityRevision() {
        let panel = CirclePanelFixture()
        let sameRevision = panel.room?.visibility_revision
        precondition(!panel.checkRevision(nil) && !panel.checkRevision(sameRevision))
        precondition(!panel.members.isEmpty && !panel.messages.isEmpty)
        panel.confirmation = .blockCreator
        precondition(panel.checkRevision(UUID()))
        precondition(panel.members.isEmpty && panel.messages.isEmpty && panel.confirmation == nil)
    }
}
