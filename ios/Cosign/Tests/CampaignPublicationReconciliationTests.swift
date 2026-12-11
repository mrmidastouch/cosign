import Foundation

@main
enum CampaignPublicationReconciliationTests {
    @MainActor static func main() async {
        precondition(CampaignPublicationReconciliation.resolve(
            expectedVersion: 4, state: "published", publishedVersion: 4
        ) == .sameVersionAlreadyLive)
        precondition(CampaignPublicationReconciliation.resolve(
            expectedVersion: 4, state: "published", publishedVersion: 5
        ) == .newerVersionAlreadyLive)

        for (state, version) in [
            ("published", Optional(3)),
            ("draft", Optional(4)),
            ("paused", Optional(4)),
            ("published", nil)
        ] {
            precondition(CampaignPublicationReconciliation.resolve(
                expectedVersion: 4, state: state, publishedVersion: version
            ) == .notConfirmed)
        }
        precondition(CampaignPublicationReconciliation.resolve(
            expectedVersion: 0, state: "published", publishedVersion: 4
        ) == .notConfirmed)

        for state in ["published", "paused", "filled_or_closed", "archived"] {
            precondition(CampaignPublicationReconciliation.acceptsReceiptReadback(
                receiptVersion: 2, displayedVersion: 3, state: state, publishedVersion: 3
            ), "An older receipt can be confirmed from the current listing, including a terminal state.")
        }
        for (state, version) in [("draft", 3), ("published", 1), ("published", 2)] {
            precondition(!CampaignPublicationReconciliation.acceptsReceiptReadback(
                receiptVersion: 2, displayedVersion: 3, state: state, publishedVersion: version
            ))
        }
        precondition(!CampaignPublicationReconciliation.acceptsReceiptReadback(
            receiptVersion: 2, displayedVersion: nil, state: "published", publishedVersion: nil
        ))
        precondition(CampaignPublicationReconciliation.receiptMessage(
            receiptVersion: 2, state: "published", publishedVersion: 3, inviteOnly: false
        ) == "Version 2 was published. Version 3 is now live.")
        precondition(CampaignPublicationReconciliation.receiptMessage(
            receiptVersion: 2, state: "paused", publishedVersion: 3, inviteOnly: false
        ).contains("paused at version 3"))
        precondition(CampaignPublicationReconciliation.receiptMessage(
            receiptVersion: 2, state: "filled_or_closed", publishedVersion: 3, inviteOnly: false
        ).contains("listing has ended"))
        precondition(CampaignPublicationReconciliation.receiptMessage(
            receiptVersion: 2, state: "published", publishedVersion: 2, inviteOnly: true
        ).contains("live for invitations"))

        let brandID = UUID()
        let anotherBrandID = UUID()
        precondition(CampaignPublicationOwnerPolicy.mayDispatch(
            expectedActorID: brandID, activeActorID: brandID
        ))
        precondition(!CampaignPublicationOwnerPolicy.mayDispatch(
            expectedActorID: brandID, activeActorID: anotherBrandID
        ))
        precondition(!CampaignPublicationOwnerPolicy.mayDispatch(
            expectedActorID: brandID, activeActorID: nil
        ))

        print("Campaign publication reconciliation and owner tests passed.")
        await PublicationEditorFixture.verifyPublicationRecovery()
    }
}

private struct CampaignEditorForm: Codable, Equatable { var brief: String }
private struct CampaignEditorPayload { let brief: String }
private enum CosignCampaignType: String, Codable { case ugc }
private enum CosignApplicationIntake: String, Codable { case open, paused, closed }
private enum CampaignEditorSection { case campaign, review }
private struct PostgrestError: Error { let code: String; let message: String }

@MainActor private final class PublicationEditorFixture {
    enum Outcome { case filtered, uncertain, published }
    struct Sent: Equatable {
        let campaignID: UUID
        let actorID: UUID
        let version: Int
        let requestID: UUID
        let inviteOnly: Bool
    }

    static var active: PublicationEditorFixture?
    var actorID: UUID? = UUID()
    var authOwnerID: UUID? = nil
    var workspaceID = UUID()
    var campaignID = UUID()
    var activeLoadRequestID: UUID? = UUID()
    var version = 4
    var publishedVersion: Int?
    var form = CampaignEditorForm(brief: "Original saved briefing text.")
    var confirmedForm = CampaignEditorForm(brief: "Original saved briefing text.")
    var campaignState = "draft"
    let kind = CosignCampaignType.ugc
    let firstPublishableDraft = true
    let publishReadinessIssues: [String] = []
    let pendingIntake: UUID? = nil
    let pendingPhoto: UUID? = nil
    let photoPreparationRequestID: UUID? = nil
    let activePhotoUploadRequestID: UUID? = nil
    let uploadingPhoto = false
    let photoRecoveryNeedsDiscard = false
    let loadingIntake = false
    let changingIntake = false
    let validatingResume = false
    let inviteOnly = false
    var pending: CampaignEditorSaveAttempt?
    var pendingPublication: CampaignPublicationAttempt?
    var needsResumeValidation = false
    var resumeValidationError: String?
    var publicationError: String?
    var publicationMessage: String?
    var intakeError: String?
    var confirmingIntake: Bool?
    var saveError: String?
    var saveMessage: String?
    var saving = false
    var publishing = false
    var confirmPublication = true
    var activeSection = CampaignEditorSection.review
    var savedCallbacks = 0
    var readbacks = 0
    var savedRecords: [StoredCampaignEditorAttempt] = []
    var successfulClears: [StoredCampaignEditorAttempt] = []
    var sent: [Sent] = []
    var outcome = Outcome.filtered
    var storageUnavailable = false
    var afterDispatch: (() -> Void)?

    var published: Bool { publishedVersion != nil }
    var canUpdateListing: Bool { publishedVersion.map { version > $0 } ?? false }

    init() { authOwnerID = actorID }

    static func verifyPublicationRecovery() async {
        await rejectedThenCorrected()
        await failedClearRetainsTheOriginalRequest()
        await staleRequestsDoNotTouchReplacementEditors()
        await ambiguousErrorsAndWrongOwnerDoNotClearTheRequest()
        print("Native campaign filter recovery passed for saved drafts, exact cleanup, edit/save/publish, and stale scopes.")
    }

    private static func rejectedThenCorrected() async {
        let editor = PublicationEditorFixture()
        active = editor
        defer { active = nil }
        let original = editor.form
        await editor.beginPublication()
        precondition(editor.form == original && editor.confirmedForm == original && editor.version == 4)
        precondition(editor.pendingPublication == nil && editor.savedRecords.isEmpty && !editor.publishing)
        precondition(editor.readbacks == 0 && editor.savedCallbacks == 0 && editor.publishedVersion == nil)
        precondition(editor.sent.count == 1 && editor.successfulClears.count == 1)
        let rejected = editor.sent[0]
        precondition(editor.successfulClears[0].requestID == rejected.requestID && rejected.version == 4)
        precondition(editor.publicationError?.contains("Cosign’s Community Guidelines") == true)
        precondition(editor.publicationError?.contains("Your draft is saved. Edit it, save a new version, and publish again.") == true)
        precondition(editor.publicationError?.contains("campaign_publish_content_filtered") == false)
        precondition(editor.publicationMessage == nil)

        let correction = CampaignEditorForm(brief: "Revised and compliant briefing text.")
        editor.form = correction
        precondition(!editor.canPublish)
        await editor.beginPublication()
        precondition(editor.sent == [rejected], "An edited but unsaved form must not be published")
        await editor.beginSave()
        precondition(editor.confirmedForm == correction && editor.version == 5 && editor.canPublish)
        editor.outcome = .published
        await editor.beginPublication()
        precondition(editor.sent.count == 2 && editor.sent[1].version == 5)
        precondition(editor.sent[1].requestID != rejected.requestID)
        precondition(editor.form == correction && editor.confirmedForm == correction)
        precondition(editor.publicationError == nil && editor.publishedVersion == 5 && editor.savedCallbacks == 1)
        precondition(editor.pendingPublication == nil && editor.savedRecords.isEmpty && editor.readbacks == 1)
        precondition(editor.successfulClears.filter { $0.operation == .publication }.map(\.requestID) == editor.sent.map(\.requestID))
    }

    private static func failedClearRetainsTheOriginalRequest() async {
        let editor = PublicationEditorFixture()
        active = editor
        defer { active = nil }
        editor.storageUnavailable = true
        let before = editor.form
        await editor.beginPublication()
        let original = editor.sent[0]
        precondition(editor.pendingPublication?.requestID == original.requestID)
        precondition(editor.savedRecords.count == 1 && editor.savedRecords[0].requestID == original.requestID)
        precondition(editor.form == before && editor.confirmedForm == before && editor.version == 4)
        precondition(editor.publicationError?.contains("retry couldn’t be cleared") == true)
        precondition(editor.successfulClears.isEmpty && !editor.canPublish && !editor.publishing)
        await editor.beginPublication()
        precondition(editor.sent.count == 1, "Cannot replace a request while the exact retry remains saved")
        editor.storageUnavailable = false
        await editor.sendPublication()
        precondition(editor.sent == [original, original])
        precondition(editor.pendingPublication == nil && editor.savedRecords.isEmpty)
        precondition(editor.successfulClears.map(\.requestID) == [original.requestID])
    }

    private static func staleRequestsDoNotTouchReplacementEditors() async {
        let replacements: [(PublicationEditorFixture) -> Void] = [
            { $0.activeLoadRequestID = UUID() }, { $0.actorID = UUID() },
            { $0.workspaceID = UUID() }, { $0.campaignID = UUID() },
        ]
        for replace in replacements {
            let editor = PublicationEditorFixture()
            active = editor
            let replacementError = "The replacement editor’s message"
            let replacementRecord = UUID()
            editor.afterDispatch = { [weak editor] in
                guard let editor else { return }
                replace(editor)
                editor.pendingPublication = .init(actorID: editor.actorID!, campaignID: editor.campaignID,
                    workspaceID: editor.workspaceID, expectedVersion: 8, requestID: replacementRecord)
                editor.publicationError = replacementError
                editor.version = 8
                editor.form.brief = "The replacement editor’s saved text"
                editor.confirmedForm = editor.form
            }
            await editor.beginPublication()
            active = nil
            precondition(editor.sent.count == 1 && editor.savedRecords.count == 1)
            precondition(editor.savedRecords[0].requestID == editor.sent[0].requestID)
            precondition(editor.publicationError == replacementError && editor.pendingPublication?.requestID == replacementRecord)
            precondition(editor.version == 8 && editor.form == editor.confirmedForm && editor.successfulClears.isEmpty)
            precondition(editor.publishing, "A delayed failure cannot clear a replacement editor’s operation state")
            precondition(editor.savedCallbacks == 0 && editor.readbacks == 0)
        }
    }

    private static func ambiguousErrorsAndWrongOwnerDoNotClearTheRequest() async {
        let editor = PublicationEditorFixture()
        active = editor
        editor.outcome = .uncertain
        await editor.beginPublication()
        precondition(editor.sent.count == 1 && editor.pendingPublication?.requestID == editor.sent[0].requestID)
        precondition(editor.savedRecords.count == 1 && editor.successfulClears.isEmpty)

        let wrongOwner = PublicationEditorFixture()
        active = wrongOwner
        wrongOwner.authOwnerID = UUID()
        await wrongOwner.beginPublication()
        active = nil
        precondition(wrongOwner.sent.isEmpty && wrongOwner.pendingPublication != nil)
        precondition(wrongOwner.savedRecords.count == 1 && wrongOwner.successfulClears.isEmpty)
        precondition(wrongOwner.publicationError?.contains("Brand account") == true)
    }

    private func makePayload(_ form: CampaignEditorForm) throws -> CampaignEditorPayload { .init(brief: form.brief) }

    private func sendPending() async {
        let attempt = pending!
        precondition(attempt.expectedVersion == version && attempt.payload.brief == form.brief)
        precondition(attempt.form == form)
        precondition(savedRecords.contains { $0.operation == .save && $0.form == form && $0.requestID == attempt.requestID })
        try! CampaignEditorAttemptStore.clear(actorID: attempt.actorID, workspaceID: attempt.workspaceID,
            campaignID: attempt.campaignID, operation: .save, requestID: attempt.requestID)
        version += 1
        confirmedForm = attempt.form
        pending = nil
    }

    private func reconcileDraftConflict(
        campaignID: UUID, workspaceID: UUID, expectedActorID: UUID, confirmedListing: CampaignListingReceipt? = nil
    ) async -> Bool {
        readbacks += 1
        precondition(campaignID == self.campaignID && workspaceID == self.workspaceID && expectedActorID == actorID)
        guard case let .publication(confirmed)? = confirmedListing else { preconditionFailure("Unexpected conflict readback") }
        precondition(confirmed == version)
        publishedVersion = confirmed
        campaignState = "published"
        return true
    }

    private func onSaved() { savedCallbacks += 1 }

    // Insert production campaign publication methods.
}

@MainActor private enum CampaignEditorAttemptStore {
    static func save(_ attempt: StoredCampaignEditorAttempt) throws {
        let editor = PublicationEditorFixture.active!
        precondition(!editor.savedRecords.contains { $0.operation == attempt.operation })
        editor.savedRecords.append(attempt)
    }

    static func clear(actorID: UUID, workspaceID: UUID, campaignID: UUID,
                      operation: CampaignEditorAttemptOperation, requestID: UUID) throws {
        let editor = PublicationEditorFixture.active!
        guard let offset = editor.savedRecords.firstIndex(where: { record in
            record.actorID == actorID && record.workspaceID == workspaceID && record.campaignID == campaignID
                && record.operation == operation && record.requestID == requestID
        }) else { preconditionFailure("The handler tried to clear a different campaign operation") }
        if editor.storageUnavailable { throw CampaignEditorAttemptStoreError.unavailable }
        editor.successfulClears.append(editor.savedRecords.remove(at: offset))
    }
}

@MainActor private enum CampaignPublicationService {
    static func publish(campaignID: UUID, expectedActorID: UUID, expectedVersion: Int, requestID: UUID,
                        inviteOnly: Bool) async throws -> Int {
        let editor = PublicationEditorFixture.active!
        precondition(editor.savedRecords.contains { record in
            record.actorID == expectedActorID && record.workspaceID == editor.workspaceID && record.campaignID == campaignID
                && record.operation == .publication && record.expectedVersion == expectedVersion && record.requestID == requestID
        }, "Save the exact publication request before sending it")
        editor.sent.append(.init(campaignID: campaignID, actorID: expectedActorID, version: expectedVersion,
                                 requestID: requestID, inviteOnly: inviteOnly))
        editor.afterDispatch?()
        switch editor.outcome {
        case .filtered: throw PostgrestError(code: "22023", message: "campaign_publish_content_filtered")
        case .uncertain: throw PostgrestError(code: "PGRST000", message: "database connection interrupted")
        case .published: return expectedVersion
        }
    }
}

@MainActor private enum CosignBackend {
    struct Client { let auth: Auth }
    struct Auth { let currentSession: Session? }
    struct Session { let user: User }
    struct User { let id: UUID }

    static var client: Client {
        get throws {
            Client(auth: Auth(currentSession: PublicationEditorFixture.active?.authOwnerID.map { Session(user: User(id: $0)) }))
        }
    }
}
