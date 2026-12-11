private typealias OnboardingDraftService = OnboardingFixture
private enum SignupRole: String, CaseIterable { case creator, brand }

@MainActor private final class CorrectionBackend {
    let auth = OnboardingTransport(error: URLError(.badServerResponse))
    let workspaceID = UUID()
    let role: SignupRole
    let profileRevision: Int64 = 7
    var queryResult: OnboardingProfileIdentity?
    var onRead: (() -> Void)?
    var onSave: (() -> Void)?
    var readCount = 0
    var updateCount = 0
    var updateResult: Result<Int64, PostgrestError> = .success(8)

    init(role: SignupRole) {
        self.role = role
        queryResult = identity()
        CosignBackend.transport = auth
        OnboardingIdentityCorrectionTests.backend = self
    }

    func identity(
        id: UUID? = nil, owner: UUID? = nil, kind: String? = nil,
        published: String? = nil, revision: Int64? = nil
    ) -> OnboardingProfileIdentity {
        .init(id: id ?? auth.profileID, owner_user_id: owner ?? auth.ownerID,
              handle: "saved-handle", display_name: "Saved name", kind: kind ?? role.rawValue,
              published_at: published, profile_revision: revision ?? profileRevision)
    }

    var selectedWorkspace: UUID? { role == .brand ? workspaceID : nil }
}

private extension SupabaseClient {
    func from(_ table: String) -> CorrectionQuery {
        precondition(table == "profiles")
        return CorrectionQuery(token: token)
    }

    func rpc(_ name: String, params: OnboardingProfileIdentityUpdate) -> CorrectionUpdate {
        precondition(name == "update_my_onboarding_profile_identity")
        return CorrectionUpdate(token: token, params: params)
    }
}

@MainActor private struct CorrectionQuery {
    struct Response { let value: OnboardingProfileIdentity }

    let token: String?
    var predicates: [String: String] = [:]

    func select(_ columns: String) -> Self {
        precondition(columns == "id,owner_user_id,handle,display_name,kind,published_at,profile_revision")
        return self
    }

    func eq(_ column: String, value: String) -> Self {
        var updated = self
        precondition(updated.predicates.updateValue(value, forKey: column) == nil)
        return updated
    }

    func single() -> Self { self }

    func execute() async throws -> Response {
        let backend = OnboardingIdentityCorrectionTests.backend!
        precondition(token == backend.auth.token)
        precondition(predicates == ["id": backend.auth.profileID.uuidString, "owner_user_id": backend.auth.ownerID.uuidString])
        backend.readCount += 1
        backend.onRead?()
        return Response(value: backend.queryResult!)
    }
}

@MainActor private struct CorrectionUpdate {
    struct Response { let value: Int64 }

    let token: String?
    let params: OnboardingProfileIdentityUpdate

    func execute() async throws -> Response {
        let backend = OnboardingIdentityCorrectionTests.backend!
        precondition(token == backend.auth.token)
        precondition(params.p_profile_id == backend.auth.profileID && params.p_expected_revision == backend.profileRevision)
        precondition(params.p_workspace_id == backend.selectedWorkspace)
        precondition(params.p_display_name == "Corrected name" && params.p_handle == "corrected-handle")
        backend.updateCount += 1
        backend.onSave?()
        return Response(value: try backend.updateResult.get())
    }
}

@MainActor private final class CorrectionStageFixture {
    struct Reload: Equatable {
        let role: SignupRole
        let workspaceID: UUID?
        let expectedOwnerID: UUID?
    }

    struct Draft {
        let owner_user_id: UUID
        let profile_id: UUID
        let revision: Int64
    }

    enum Stage {
        case creatorReview(String, String, Int, Draft)
        case brandReview(UUID, String, Draft, String?)
        case correctIdentity(role: SignupRole, workspaceID: UUID?, identity: OnboardingProfileIdentity)
        case role
    }

    var stage = Stage.role
    var checkGeneration = 3
    let draftRevision: Int64 = 15
    var reloads: [Reload] = []

    func review(_ backend: CorrectionBackend, workspace: UUID? = nil, revision: Int64? = nil, corrected: Bool = false) {
        let draft = Draft(owner_user_id: backend.auth.ownerID, profile_id: backend.auth.profileID,
                          revision: revision ?? draftRevision)
        let name = corrected ? "Corrected name" : "Saved name"
        let handle = corrected ? "corrected-handle" : "saved-handle"
        switch backend.role {
        case .creator: stage = .creatorReview(name, handle, 1, draft)
        case .brand: stage = .brandReview(workspace ?? backend.workspaceID, name, draft, nil)
        }
    }

    func open(_ backend: CorrectionBackend) async throws {
        try await openIdentityCorrection(
            role: backend.role, workspaceID: backend.selectedWorkspace, profileID: backend.auth.profileID,
            ownerID: backend.auth.ownerID, revision: draftRevision, generation: checkGeneration
        )
    }

    func back(_ backend: CorrectionBackend, identity: OnboardingProfileIdentity, generation: Int) async {
        await returnFromIdentityCorrection(
            role: backend.role, workspaceID: backend.selectedWorkspace, identity: identity, generation: generation
        )
    }

    private func chooseRole(_ role: SignupRole, expectedOwnerID: UUID?) async {
        reloads.append(.init(role: role, workspaceID: nil, expectedOwnerID: expectedOwnerID))
        review(OnboardingIdentityCorrectionTests.backend!, corrected: true)
    }

    private func resumeBrand(workspaceID: UUID?, expectedOwnerID: UUID?) async {
        reloads.append(.init(role: .brand, workspaceID: workspaceID, expectedOwnerID: expectedOwnerID))
        review(OnboardingIdentityCorrectionTests.backend!, workspace: workspaceID, corrected: true)
    }

    // Insert production correction stage methods.
}

@MainActor private enum OnboardingIdentityCorrectionTests {
    static var backend: CorrectionBackend?

    static func verify() async throws {
        defer { backend = nil }
        for role in SignupRole.allCases {
            try await verifyRead(role)
            try await verifySave(role)
            try await verifyStage(role)
            try await verifyReturnToReview(role)
        }
        print("Saved name and handle correction enforces profile scope, workspace, revision and active review stage.")
    }

    private static func verifyRead(_ role: SignupRole) async throws {
        let backend = CorrectionBackend(role: role)
        let loaded = try await load(backend)
        precondition(loaded.id == backend.auth.profileID && loaded.profile_revision == backend.profileRevision)
        precondition(loaded.handle == "saved-handle" && loaded.display_name == "Saved name")
        for wrong in [
            backend.identity(id: UUID()), backend.identity(owner: UUID()), backend.identity(kind: "other"),
            backend.identity(published: "2026-12-02"), backend.identity(revision: 0), backend.identity(revision: Int64.max),
        ] {
            backend.queryResult = wrong
            do {
                _ = try await load(backend)
                preconditionFailure("Readback outside the owned unpublished identity must fail")
            } catch OnboardingDraftError.changedOrUnavailable {}
        }
        backend.queryResult = loaded
        backend.onRead = { [weak backend] in backend?.auth.activeOwnerID = UUID() }
        do {
            _ = try await load(backend)
            preconditionFailure("A signed-in owner change must fence the readback")
        } catch OnboardingDraftError.accountChanged {}
    }

    private static func verifySave(_ role: SignupRole) async throws {
        let backend = CorrectionBackend(role: role)
        let identity = try await load(backend)
        for revision in [backend.profileRevision, backend.profileRevision + 1] {
            backend.updateResult = .success(revision)
            try await save(identity, workspace: backend.selectedWorkspace)
        }
        for revision in [backend.profileRevision - 1, backend.profileRevision + 2] {
            backend.updateResult = .success(revision)
            do {
                try await save(identity, workspace: backend.selectedWorkspace)
                preconditionFailure("Accept only the same or incremented profile revision")
            } catch OnboardingDraftError.unconfirmed {}
        }
        let wrongKindWorkspace: UUID? = role == .brand ? nil : UUID()
        do {
            try await save(identity, workspace: wrongKindWorkspace)
            preconditionFailure("The selected workspace must match the role before issuing a request")
        } catch OnboardingDraftError.changedOrUnavailable {}
        precondition(backend.updateCount == 4)

        let conflict = PostgrestError(code: "40001", message: "onboarding_profile_identity_changed")
        backend.updateResult = .failure(conflict)
        do {
            try await save(identity, workspace: backend.selectedWorkspace)
            preconditionFailure("The server revision conflict must reach the form")
        } catch let error as PostgrestError {
            precondition(error == conflict)
        }
        for result in [Result<Int64, PostgrestError>.success(backend.profileRevision + 1), .failure(conflict)] {
            backend.auth.activeOwnerID = backend.auth.ownerID
            backend.updateResult = result
            backend.onSave = { [weak backend] in backend?.auth.activeOwnerID = UUID() }
            do {
                try await save(identity, workspace: backend.selectedWorkspace)
                preconditionFailure("A save cannot expose results to a replacement account")
            } catch OnboardingDraftError.accountChanged {}
        }
    }

    private static func verifyStage(_ role: SignupRole) async throws {
        let backend = CorrectionBackend(role: role)
        let fixture = CorrectionStageFixture()
        fixture.review(backend)
        try await fixture.open(backend)
        guard case let .correctIdentity(selected, workspace, identity) = fixture.stage else {
            preconditionFailure("The matching review should open the correction form")
        }
        precondition(selected == role && workspace == backend.selectedWorkspace && identity.id == backend.auth.profileID)
        precondition(identity.profile_revision == backend.profileRevision)

        fixture.review(backend, revision: fixture.draftRevision + 1)
        try await fixture.open(backend)
        verifyReview(fixture, role: role)
        if role == .brand {
            fixture.review(backend, workspace: UUID())
            try await fixture.open(backend)
            verifyReview(fixture, role: role)
        }
        fixture.review(backend)
        backend.onRead = { [weak fixture] in fixture?.checkGeneration += 1 }
        try await fixture.open(backend)
        verifyReview(fixture, role: role)

        fixture.review(backend)
        backend.onRead = { [weak fixture] in fixture?.stage = .role }
        try await fixture.open(backend)
        guard case .role = fixture.stage else { preconditionFailure("A late read must leave a replacement stage intact") }
        backend.onRead = nil
    }

    private static func verifyReturnToReview(_ role: SignupRole) async throws {
        let backend = CorrectionBackend(role: role)
        let fixture = CorrectionStageFixture()
        fixture.review(backend)
        try await fixture.open(backend)
        guard case let .correctIdentity(_, _, identity) = fixture.stage else {
            preconditionFailure("The matching review should open the correction form")
        }
        let generation = fixture.checkGeneration
        try await save(identity, workspace: backend.selectedWorkspace)
        await fixture.back(backend, identity: identity, generation: generation + 1)
        await fixture.back(backend, identity: backend.identity(revision: identity.profile_revision - 1), generation: generation)
        await fixture.back(backend, identity: backend.identity(id: UUID()), generation: generation)
        backend.auth.activeOwnerID = UUID()
        await fixture.back(backend, identity: identity, generation: generation)
        backend.auth.activeOwnerID = backend.auth.ownerID
        if role == .brand {
            fixture.stage = .correctIdentity(role: role, workspaceID: UUID(), identity: identity)
            await fixture.back(backend, identity: identity, generation: generation)
        }
        fixture.stage = .role
        await fixture.back(backend, identity: identity, generation: generation)
        precondition(fixture.reloads.isEmpty)
        guard case .role = fixture.stage else { preconditionFailure("A callback from the old correction must not navigate") }

        fixture.stage = .correctIdentity(role: role, workspaceID: backend.selectedWorkspace, identity: identity)
        await fixture.back(backend, identity: identity, generation: generation)
        precondition(fixture.reloads == [
            .init(role: role, workspaceID: backend.selectedWorkspace, expectedOwnerID: backend.auth.ownerID),
        ])
        switch fixture.stage {
        case .creatorReview(let name, let handle, _, let draft):
            precondition(role == .creator && name == "Corrected name" && handle == "corrected-handle")
            precondition(draft.revision == fixture.draftRevision)
        case .brandReview(let workspace, let name, let draft, _):
            precondition(role == .brand && workspace == backend.workspaceID && name == "Corrected name")
            precondition(draft.revision == fixture.draftRevision)
        default: preconditionFailure("A confirmed correction should refresh the active review")
        }
    }

    private static func verifyReview(_ fixture: CorrectionStageFixture, role: SignupRole) {
        switch (role, fixture.stage) {
        case (.creator, .creatorReview), (.brand, .brandReview): break
        default: preconditionFailure("A mismatched draft must keep the current review")
        }
    }

    private static func load(_ backend: CorrectionBackend) async throws -> OnboardingProfileIdentity {
        try await OnboardingDraftService.loadUnpublishedIdentity(
            profileID: backend.auth.profileID, expectedOwnerID: backend.auth.ownerID, role: backend.role
        )
    }

    private static func save(_ identity: OnboardingProfileIdentity, workspace: UUID?) async throws {
        try await OnboardingDraftService.saveUnpublishedIdentity(
            identity, workspaceID: workspace, name: "Corrected name", handle: "corrected-handle"
        )
    }
}
