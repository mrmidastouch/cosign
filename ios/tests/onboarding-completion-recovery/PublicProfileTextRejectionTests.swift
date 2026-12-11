import Foundation

private struct PostgrestError: Error, Equatable {
    let code: String?
    let message: String
}

private struct HTTPError: Error {
    struct Response { let statusCode: Int }
    let response: Response
}

private struct ProfileFields: Codable, Equatable {
    let name: String
    let handle: String
    let description: String
}

private typealias CreatorProfileSave = ProfileFields
private typealias BrandProfileSave = ProfileFields

private enum Role: String, CaseIterable {
    case creator
    case brand
}

private enum SavePhase {
    case saving
    case ready
    case uncertain
    case conflict
    case failed
}

private struct ProfileAttemptKey: Hashable {
    let role: Role
    let actorID: UUID
    let profileID: UUID
    let requestID: UUID
}

@MainActor private enum ProfileEditAttemptStore {
    static var records: Set<ProfileAttemptKey> = []
    static var clears: [ProfileAttemptKey] = []
    static var unavailable = false

    static func clearCreator(_ attempt: PendingCreatorProfileSave, userID: UUID, profileID: UUID) throws {
        try clear(.init(role: .creator, actorID: userID, profileID: profileID, requestID: attempt.requestID))
    }

    static func clearBrand(_ attempt: PendingBrandProfileSave, userID: UUID, profileID: UUID) throws {
        try clear(.init(role: .brand, actorID: userID, profileID: profileID, requestID: attempt.requestID))
    }

    private static func clear(_ key: ProfileAttemptKey) throws {
        clears.append(key)
        if unavailable { throw CocoaError(.fileWriteUnknown) }
        precondition(records.remove(key) != nil, "Must clear the exact stored profile save")
    }
}

@MainActor private final class ProfileEditorFixture<Attempt: Equatable> {
    var fields: ProfileFields
    var pendingUpload: String? = "pending-avatar.jpg"
    var pendingUploadData: Data? = Data([11, 22, 33])
    var uploadMessage: String? = "Photo upload pending."
    var phase = SavePhase.saving
    var pendingSave: Attempt?
    var message: String?

    init(fields: ProfileFields, pendingSave: Attempt) {
        self.fields = fields
        self.pendingSave = pendingSave
    }

    func verifyFieldsAndMedia(fields original: ProfileFields) {
        precondition(fields == original)
        precondition(pendingUpload == "pending-avatar.jpg")
        precondition(pendingUploadData == Data([11, 22, 33]))
        precondition(uploadMessage == "Photo upload pending.")
    }
}

private extension ProfileEditorFixture where Attempt == PendingCreatorProfileSave {
    // Insert Creator resolve method.

    func reject(_ error: PostgrestError, attempt: Attempt, key: ProfileAttemptKey) {
        resolve(error, attempt: attempt, actorID: key.actorID, profileID: key.profileID)
    }
}

private extension ProfileEditorFixture where Attempt == PendingBrandProfileSave {
    // Insert Brand resolve method.

    func reject(_ error: PostgrestError, attempt: Attempt, key: ProfileAttemptKey) {
        resolve(error, attempt: attempt, actorID: key.actorID, profileID: key.profileID)
    }
}

@MainActor private final class OnboardingTransport {
    struct Dispatch: Equatable {
        let procedure: String
        let token: String
        let profileID: UUID
        let revision: Int64
        let requestID: UUID
    }

    let ownerID = UUID()
    let profileID = UUID()
    let requestID = UUID()
    let token = "synthetic-access-token"
    var activeOwnerID: UUID
    var ownerChecks = 0
    var dispatched: [Dispatch] = []
    var readinessReads: [(Role, UUID, UUID)] = []
    var afterDispatch: (() -> Void)?
    let rpcError: Error

    init(error: Error) {
        rpcError = error
        activeOwnerID = ownerID
    }
}

@MainActor private enum CosignBackend {
    static var transport: OnboardingTransport?

    static var client: SupabaseClient { get throws { SupabaseClient(token: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        SupabaseClient(token: accessToken)
    }
}

@MainActor private struct SupabaseClient {
    struct Session {
        struct User { let id: UUID }
        let user: User
        let accessToken: String
    }

    @MainActor struct Auth {
        var currentSession: Session? {
            guard let transport = CosignBackend.transport else { return nil }
            return Session(user: .init(id: transport.activeOwnerID), accessToken: transport.token)
        }

        var session: Session {
            get async throws {
                let transport = CosignBackend.transport!
                transport.ownerChecks += 1
                return currentSession!
            }
        }
    }

    @MainActor struct Request {
        let dispatch: OnboardingTransport.Dispatch

        func execute() async throws -> Response {
            let transport = CosignBackend.transport!
            transport.dispatched.append(dispatch)
            transport.afterDispatch?()
            throw transport.rpcError
        }
    }

    struct Response { let value: UUID }

    let token: String?
    var auth: Auth { Auth() }

    func rpc(_ procedure: String, params: CompleteOnboardingParameters) -> Request {
        Request(dispatch: .init(
            procedure: procedure, token: token ?? "", profileID: params.p_profile_id,
            revision: params.p_expected_revision, requestID: params.p_request_id
        ))
    }
}

@MainActor private enum OnboardingFixture {
    // Insert production onboarding methods.

    private static func readReadyProfile(_ kind: CompletionKind, profileID: UUID, ownerID: UUID) async throws -> UUID? {
        let transport = CosignBackend.transport!
        transport.readinessReads.append((Role(rawValue: kind.rawValue)!, profileID, ownerID))
        return transport.profileID
    }

    static func finish(_ role: Role, transport: OnboardingTransport) async throws -> UUID {
        switch role {
        case .creator:
            try await completeCreator(profileID: transport.profileID, expectedRevision: 4,
                                      requestID: transport.requestID, expectedOwnerID: transport.ownerID)
        case .brand:
            try await completeBrand(profileID: transport.profileID, expectedRevision: 4,
                                    requestID: transport.requestID, expectedOwnerID: transport.ownerID)
        }
    }
}

@main @MainActor private enum PublicProfileTextRejectionTests {
    private static let fields = ProfileFields(name: "Draft name", handle: "draft-handle", description: "Draft public text")
    private static let identityMessage = "Edit your public name or handle to follow Cosign’s Community Guidelines."
    private static let contentMessage = "Review your public profile text for compliance with Cosign’s Community Guidelines. Your changes are still here."

    static func main() async throws {
        verifyEditor(.creator, fallback: "Check the handle, required fields and links.") { key in
            let attempt = PendingCreatorProfileSave(revision: 4, requestID: key.requestID, values: fields)
            let editor = ProfileEditorFixture(fields: fields, pendingSave: attempt)
            return (editor, attempt, { editor.reject($0, attempt: attempt, key: key) })
        }
        verifyEditor(.brand, fallback: "Check the handle, industry, years and website.") { key in
            let attempt = PendingBrandProfileSave(revision: 4, requestID: key.requestID, values: fields)
            let editor = ProfileEditorFixture(fields: fields, pendingSave: attempt)
            return (editor, attempt, { editor.reject($0, attempt: attempt, key: key) })
        }
        print("Creator and Brand profile saves preserve editable fields and pending media after definitive text rejection.")

        for role in Role.allCases {
            try await verifyOnboarding(role, expected: .identity)
            try await verifyOnboarding(role, expected: .content)
            try await verifyPreviousOnboardingBehavior(role)
        }
        print("Creator and Brand onboarding check the active owner after definitive text rejection and bypass readiness recovery.")
        try await OnboardingIdentityCorrectionTests.verify()
    }

    private static func verifyEditor<Attempt: Equatable>(
        _ role: Role, fallback: String,
        makeEditor: (ProfileAttemptKey) -> (ProfileEditorFixture<Attempt>, Attempt, (PostgrestError) -> Void)
    ) {
        let cases: [(code: String?, error: String, unavailable: Bool, phase: SavePhase, details: String, clear: Bool)] = [
            ("22023", "profile_public_identity_filtered", false, .ready, identityMessage, true),
            ("22023", "profile_public_content_filtered", false, .ready, contentMessage, true),
            ("22023", "private internal validation detail", false, .ready, fallback, true),
            ("22023", "profile_public_content_filtered", true, .uncertain, "Retry the same changes.", true),
            ("PGRST000", "profile_public_content_filtered", false, .uncertain, "Retry the same changes.", false),
            (nil, "profile_public_identity_filtered", false, .uncertain, "Retry the same changes.", false),
            ("23505", "private constraint detail", false, .ready, "That handle is unavailable.", true),
            ("40001", "private concurrency detail", false, .conflict, "Profile changed elsewhere.", true),
            ("42501", "private access detail", false, .failed, "This profile is unavailable to this account.", true),
        ]

        for test in cases {
            let key = ProfileAttemptKey(role: role, actorID: UUID(), profileID: UUID(), requestID: UUID())
            let other = ProfileAttemptKey(role: role, actorID: UUID(), profileID: key.profileID, requestID: key.requestID)
            ProfileEditAttemptStore.records = [key, other]
            ProfileEditAttemptStore.clears = []
            ProfileEditAttemptStore.unavailable = test.unavailable
            let (editor, attempt, reject) = makeEditor(key)
            reject(PostgrestError(code: test.code, message: test.error))
            precondition(editor.phase == test.phase && editor.message?.contains(test.details) == true)
            precondition(editor.message?.contains(test.error) == false, "Keep raw server details out of profile feedback")
            precondition(ProfileEditAttemptStore.clears == (test.clear ? [key] : []))
            let removed = test.clear && !test.unavailable
            precondition(ProfileEditAttemptStore.records == (removed ? [other] : [key, other]))
            precondition(editor.pendingSave == (removed ? nil : attempt))
            editor.verifyFieldsAndMedia(fields: fields)
        }
    }

    private static func verifyOnboarding(_ role: Role, expected: PublicProfileTextRejection) async throws {
        for switchesOwner in [false, true] {
            let transport = OnboardingTransport(error: PostgrestError(code: "22023", message: expected.rawValue))
            CosignBackend.transport = transport
            if switchesOwner {
                transport.afterDispatch = { [weak transport] in transport?.activeOwnerID = UUID() }
            }
            do {
                _ = try await OnboardingFixture.finish(role, transport: transport)
                preconditionFailure("A definitive server rejection cannot complete onboarding")
            } catch let rejection as PublicProfileTextRejection {
                precondition(!switchesOwner && rejection == expected)
                precondition(rejection.localizedDescription == (expected == .identity ? identityMessage : contentMessage))
            } catch OnboardingDraftError.accountChanged {
                precondition(switchesOwner, "Only the replaced owner should lose access to the rejection")
            }
            verifyDispatch(role, transport: transport)
            precondition(transport.ownerChecks == 3, "Recheck the initiating owner after the rejection")
            precondition(transport.readinessReads.isEmpty, "A definitive rejection needs no readiness recovery")
        }
    }

    private static func verifyPreviousOnboardingBehavior(_ role: Role) async throws {
        let unrelated = PostgrestError(code: "22023", message: "different_validation_failure")
        let unknown = OnboardingTransport(error: unrelated)
        CosignBackend.transport = unknown
        do {
            _ = try await OnboardingFixture.finish(role, transport: unknown)
            preconditionFailure("An unrelated server failure cannot complete onboarding")
        } catch let error as PostgrestError {
            precondition(error == unrelated)
        }
        verifyDispatch(role, transport: unknown)
        precondition(unknown.readinessReads.isEmpty)

        let timeout = OnboardingTransport(error: URLError(.timedOut))
        CosignBackend.transport = timeout
        let recovered = try await OnboardingFixture.finish(role, transport: timeout)
        precondition(recovered == timeout.profileID)
        verifyDispatch(role, transport: timeout)
        precondition(timeout.ownerChecks == 4 && timeout.readinessReads.count == 1)
        let (readRole, profileID, ownerID) = timeout.readinessReads[0]
        precondition(readRole == role && profileID == timeout.profileID && ownerID == timeout.ownerID)
    }

    private static func verifyDispatch(_ role: Role, transport: OnboardingTransport) {
        precondition(transport.dispatched == [.init(
            procedure: "complete_\(role.rawValue)_onboarding", token: transport.token,
            profileID: transport.profileID, revision: 4, requestID: transport.requestID
        )])
    }
}
