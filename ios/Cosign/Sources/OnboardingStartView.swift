import SwiftUI

struct OnboardingStartActions {
    let loadAppearance: () async throws -> CosignAppearance?
    let loadAccountSignupIdentities: () async throws -> AccountSignupIdentities
    let loadCreatorResume: () async throws -> CreatorOnboardingResume
    let loadCreatorConnections: () async throws -> [CreatorSocialConnection]
    let loadBrandResume: (UUID?) async throws -> BrandOnboardingResume
    let isBrandWorkEmailVerified: (UUID) async throws -> Bool
    let ensureCreatorDraft: (UUID) async throws -> CreatorOnboardingDraft
    let saveCreatorDraft: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let completeCreator: (UUID, Int64, UUID) async throws -> UUID
    let uploadCreatorPhoto: (Data, ProfileMediaUploadPlan) async throws -> String
    let ensureBrandDraft: (UUID) async throws -> BrandOnboardingDraft
    let saveBrandDraft: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let completeBrand: (UUID, Int64, UUID) async throws -> UUID
    let uploadBrandLogo: (Data, ProfileMediaUploadPlan) async throws -> String
    let beginCreator: (String, String) async throws -> CreatorSignupIdentity
    let beginBrand: (String, String) async throws -> BrandSignupIdentity

    @MainActor
    static var live: Self {
        .init(
            loadAppearance: { try await AppearancePreferenceService.load() },
            loadAccountSignupIdentities: { try await IdentityService.loadAccountSignupIdentities() },
            loadCreatorResume: { try await OnboardingResumeService.creator() },
            loadCreatorConnections: {
                let user = try await CosignBackend.client.auth.user()
                let connections = try await CampaignApplicationService.listCreatorConnections(creatorUserID: user.id)
                guard connections.allSatisfy({ $0.creator_user_id == user.id }) else {
                    throw OnboardingResumeError.inconsistentState
                }
                return connections
            },
            loadBrandResume: { try await OnboardingResumeService.brand(selectedWorkspaceID: $0) },
            isBrandWorkEmailVerified: { try await OnboardingDraftService.isBrandWorkEmailVerified(profileID: $0) },
            ensureCreatorDraft: { try await OnboardingDraftService.ensureCreator(profileID: $0) },
            saveCreatorDraft: { draft, fields in
                try await OnboardingDraftService.saveCreator(
                    profileID: draft.profile_id,
                    expectedRevision: draft.revision,
                    fields: fields
                )
            },
            completeCreator: { profileID, revision, requestID in
                try await OnboardingDraftService.completeCreator(
                    profileID: profileID, expectedRevision: revision, requestID: requestID
                )
            },
            uploadCreatorPhoto: { data, plan in
                try await ProfileMediaService.uploadAndRegister(data: data, plan: plan)
            },
            ensureBrandDraft: { try await OnboardingDraftService.ensureBrand(profileID: $0) },
            saveBrandDraft: { draft, fields in
                try await OnboardingDraftService.saveBrand(
                    profileID: draft.profile_id,
                    expectedRevision: draft.revision,
                    fields: fields
                )
            },
            completeBrand: { profileID, revision, requestID in
                try await OnboardingDraftService.completeBrand(
                    profileID: profileID, expectedRevision: revision, requestID: requestID
                )
            },
            uploadBrandLogo: { data, plan in
                return try await ProfileMediaService.uploadAndRegister(data: data, plan: plan)
            },
            beginCreator: { name, handle in
                try await IdentityService.beginCreatorSignup(
                    handle: handle, displayName: name
                )
            },
            beginBrand: { name, handle in
                try await IdentityService.beginBrandSignup(
                    handle: handle, displayName: name
                )
            }
        )
    }
}

struct OnboardingStartView: View {
    let actions: OnboardingStartActions

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    private enum SavedState {
        case inProgress
        case complete
    }

    private enum Stage {
        case loading
        case loadError
        case roleConflict
        case staffWorkspace
        case brandWorkspaceUnavailable
        case role
        case checking(SignupRole)
        case checkError(SignupRole, UUID?)
        case identity(SignupRole)
        case creatorAccounts(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorExperience(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorNiches(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorWork(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorReview(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case brandBusiness(workspaceID: UUID, name: String, draft: BrandOnboardingDraft)
        case brandIntent(workspaceID: UUID, name: String, draft: BrandOnboardingDraft)
        case brandReview(workspaceID: UUID, name: String, draft: BrandOnboardingDraft, workEmailVerified: Bool)
        case chooseWorkspace([BrandWorkspaceOption])
        case saved(SignupRole, SavedState)
    }

    @State private var stage: Stage = .loading
    @State private var appearance: CosignAppearance?
    @State private var checkGeneration = 0
    @State private var completionRequestIDs: [UUID: UUID] = [:]

    private var effectiveAppearance: CosignAppearance {
        switch appearance {
        case .some(.light): .light
        case .some(.dark): .dark
        case .some(.system), .none: colorScheme == .dark ? .dark : .light
        }
    }
    private var preferredColorSchemeOverride: ColorScheme? {
        switch appearance {
        case .some(.light): .light
        case .some(.dark): .dark
        case .some(.system), .none: nil
        }
    }
    private var isDark: Bool { effectiveAppearance == .dark }
    private var canvas: Color { isDark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        Group {
            switch stage {
            case .loading:
                statusView(title: "Loading your setup…", message: nil)
            case .loadError:
                statusView(title: "We couldn’t load your setup.", message: "Your saved information is still on your account.", actionTitle: "Retry") {
                    Task { await loadInitial() }
                }
            case .roleConflict:
                statusView(
                    title: "This account has conflicting workspace access.",
                    message: "Creator, Brand, and Staff assignments are separate. Contact support so we can review the account and restore the correct access.",
                    actionTitle: "Contact Cosign support"
                ) { openSupport() }
            case .staffWorkspace:
                StaffWorkspaceSwitchView(appearance: effectiveAppearance)
            case .brandWorkspaceUnavailable:
                statusView(
                    title: "No Brand workspace is available.",
                    message: "This account is assigned to the Brand section, but no workspace you can currently access can be resumed here. Contact support if you think this is a mistake.",
                    actionTitle: "Contact Cosign support"
                ) { openSupport() }
            case .role:
                OnboardingRoleChoiceView(appearance: effectiveAppearance) { role in
                    Task { await chooseRole(role) }
                }
            case .chooseWorkspace(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: effectiveAppearance,
                    workspaces: workspaces,
                    onChoose: { workspaceID in Task { await resumeBrand(workspaceID: workspaceID) } },
                    onBack: { stage = .role }
                )
            case .checking:
                statusView(title: "Loading your setup…", message: nil, actionTitle: "Back") {
                    checkGeneration += 1
                    stage = .role
                }
            case .checkError(let role, let workspaceID):
                statusView(title: "We couldn’t load your setup.", message: "Your saved information is still on your account.", actionTitle: "Retry") {
                    Task {
                        if role == .brand { await resumeBrand(workspaceID: workspaceID) }
                        else { await chooseRole(role) }
                    }
                }
            case .identity(let role):
                Group {
                    if role == .creator {
                        CreatorIdentityStepView(appearance: effectiveAppearance, onCreate: actions.beginCreator) { _ in
                            Task { await chooseRole(.creator) }
                        }
                    } else {
                        BrandIdentityStepView(appearance: effectiveAppearance, onCreate: actions.beginBrand) { identity in
                            // The selected workspace ID resolves this newly created Brand even
                            // when the account owns more than one workspace.
                            Task { await resumeBrand(workspaceID: identity.workspaceID) }
                        }
                    }
                }
                .overlay(alignment: .topLeading) { backButton { stage = .role } }
            case .creatorAccounts(let name, let handle, let connections, let draft):
                CreatorAccountsStepView(
                    appearance: effectiveAppearance,
                    displayName: name, handle: handle, connections: connections,
                    draft: draft,
                    onUploadPhoto: actions.uploadCreatorPhoto,
                    onSave: actions.saveCreatorDraft,
                    onSaved: { saved in
                        stage = .creatorExperience(name: name, handle: handle, connections: connections, draft: saved)
                    },
                    onBack: { stage = .role }
                )
            case .creatorExperience(let name, let handle, let connections, let draft):
                CreatorExperienceStepView(
                    appearance: effectiveAppearance,
                    draft: draft, onSave: actions.saveCreatorDraft,
                    onSaved: { saved in
                        stage = .creatorNiches(name: name, handle: handle, connections: connections, draft: saved)
                    },
                    onBack: { saved in
                        stage = .creatorAccounts(name: name, handle: handle, connections: connections, draft: saved)
                    }
                )
            case .creatorNiches(let name, let handle, let connections, let draft):
                CreatorNichesStepView(
                    appearance: effectiveAppearance,
                    draft: draft, onSave: actions.saveCreatorDraft,
                    onSaved: { saved in
                        stage = .creatorWork(name: name, handle: handle, connections: connections, draft: saved)
                    },
                    onBack: { saved in
                        stage = .creatorExperience(name: name, handle: handle, connections: connections, draft: saved)
                    }
                )
            case .creatorWork(let name, let handle, let connections, let draft):
                CreatorWorkStepView(
                    appearance: effectiveAppearance,
                    draft: draft, onSave: actions.saveCreatorDraft,
                    onSaved: { saved in
                        stage = .creatorReview(name: name, handle: handle, connections: connections, draft: saved)
                    },
                    onBack: { saved in
                        stage = .creatorNiches(name: name, handle: handle, connections: connections, draft: saved)
                    }
                )
            case .creatorReview(let name, let handle, let connections, let draft):
                CreatorReviewStepView(
                    appearance: effectiveAppearance,
                    displayName: name, handle: handle, connections: connections,
                    draft: draft,
                    onEditAccounts: {
                        stage = .creatorAccounts(name: name, handle: handle, connections: connections, draft: draft)
                    },
                    onEditExperience: {
                        stage = .creatorExperience(name: name, handle: handle, connections: connections, draft: draft)
                    },
                    onEditNiches: {
                        stage = .creatorNiches(name: name, handle: handle, connections: connections, draft: draft)
                    },
                    onEditWork: {
                        stage = .creatorWork(name: name, handle: handle, connections: connections, draft: draft)
                    },
                    onSaveProgress: { stage = .saved(.creator, .inProgress) },
                    onComplete: { try await finishCreatorSetup(draft) }
                )
            case .brandBusiness(let workspaceID, let name, let draft):
                BrandBusinessStepView(
                    appearance: effectiveAppearance,
                    brandName: name,
                    draft: draft,
                    onUploadLogo: actions.uploadBrandLogo,
                    onSave: actions.saveBrandDraft,
                    onSaved: { saved in
                        stage = .brandIntent(workspaceID: workspaceID, name: name, draft: saved)
                    },
                    onBack: { stage = .role }
                )
            case .brandIntent(let workspaceID, let name, let draft):
                BrandIntentStepView(
                    appearance: effectiveAppearance,
                    draft: draft,
                    onSave: actions.saveBrandDraft,
                    onSaved: { saved in
                        refreshBrandReview(workspaceID: workspaceID, name: name, draft: saved)
                    },
                    onBack: { saved in
                        stage = .brandBusiness(workspaceID: workspaceID, name: name, draft: saved)
                    }
                )
            case .brandReview(let workspaceID, let name, let draft, let workEmailVerified):
                BrandReviewStepView(
                    appearance: effectiveAppearance,
                    brandName: name,
                    draft: draft,
                    workEmailVerified: workEmailVerified,
                    onEditBusiness: {
                        stage = .brandBusiness(workspaceID: workspaceID, name: name, draft: draft)
                    },
                    onEditIntent: {
                        stage = .brandIntent(workspaceID: workspaceID, name: name, draft: draft)
                    },
                    onSaveProgress: { stage = .saved(.brand, .inProgress) },
                    onComplete: { try await finishBrandSetup(draft) }
                )
            case .saved(let role, .complete):
                SelectedRoleDeskEntryView(role: role, appearance: effectiveAppearance)
            case .saved(let role, .inProgress):
                statusView(
                    title: role == .creator ? "Creator setup" : "Brand setup",
                    message: role == .creator
                        ? "Your Creator profile is saved. Social account linking isn’t available in this build, so Creator setup can’t finish yet."
                        : "Your Brand profile is saved. Work-email verification isn’t available in this build, so setup can’t finish yet.",
                    actionTitle: "Continue setup"
                ) { Task { await chooseRole(role) } }
            }
        }
        .preferredColorScheme(preferredColorSchemeOverride)
        .task {
            if case .loading = stage { await loadInitial() }
        }
    }

    @MainActor
    private func loadInitial() async {
        stage = .loading
        do {
            appearance = try await actions.loadAppearance()
            let identities = try await actions.loadAccountSignupIdentities()
            switch identities.role {
            case .conflict:
                stage = .roleConflict
            case .staff:
                stage = .staffWorkspace
            case .creator:
                guard identities.creator != nil else { throw OnboardingResumeError.inconsistentState }
                await chooseRole(.creator)
            case .brand:
                guard !identities.brands.isEmpty else {
                    stage = .brandWorkspaceUnavailable
                    return
                }
                await resumeBrand(workspaceID: nil)
            case .unassigned:
                stage = .role
            }
        } catch {
            stage = .loadError
        }
    }

    @MainActor
    private func chooseRole(_ role: SignupRole) async {
        if role == .brand {
            await resumeBrand(workspaceID: nil)
            return
        }
        checkGeneration += 1
        let generation = checkGeneration
        stage = .checking(role)
        do {
            let resume = try await actions.loadCreatorResume()
            guard generation == checkGeneration else { return }
            switch resume {
            case .identityRequired: stage = .identity(role)
            case .draft(let profileID, let name, let handle, let screen, let existing):
                let draft: CreatorOnboardingDraft
                if let existing { draft = existing }
                else { draft = try await actions.ensureCreatorDraft(profileID) }
                guard generation == checkGeneration else { return }
                let connections = try await actions.loadCreatorConnections()
                guard generation == checkGeneration else { return }
                switch screen {
                case "CON-ONB-001":
                    stage = .creatorAccounts(name: name, handle: handle, connections: connections, draft: draft)
                case "CON-ONB-002":
                    stage = .creatorExperience(name: name, handle: handle, connections: connections, draft: draft)
                case "CON-ONB-003":
                    stage = .creatorNiches(name: name, handle: handle, connections: connections, draft: draft)
                case "CON-ONB-004":
                    stage = .creatorWork(name: name, handle: handle, connections: connections, draft: draft)
                case "CON-ONB-005":
                    stage = .creatorReview(name: name, handle: handle, connections: connections, draft: draft)
                default:
                    throw OnboardingResumeError.inconsistentState
                }
            case .ready: stage = .saved(role, .complete)
            }
        } catch {
            if generation == checkGeneration { stage = .checkError(role, nil) }
        }
    }

    @MainActor
    private func resumeBrand(workspaceID: UUID?) async {
        checkGeneration += 1
        let generation = checkGeneration
        var resolvedWorkspaceID = workspaceID
        stage = .checking(.brand)
        do {
            let resume = try await actions.loadBrandResume(workspaceID)
            guard generation == checkGeneration else { return }
            switch resume {
            case .identityRequired:
                stage = .identity(.brand)
            case .chooseWorkspace(let workspaces):
                stage = .chooseWorkspace(workspaces)
            case .ready:
                stage = .saved(.brand, .complete)
            case .draft(let selectedID, let profileID, let brandName, let screen, let existing):
                resolvedWorkspaceID = selectedID
                switch screen {
                case "BR-ONB-001", "BR-ONB-002":
                    let draft: BrandOnboardingDraft
                    if let existing { draft = existing }
                    else { draft = try await actions.ensureBrandDraft(profileID) }
                    guard generation == checkGeneration else { return }
                    stage = screen == "BR-ONB-001"
                        ? .brandBusiness(workspaceID: selectedID, name: brandName, draft: draft)
                        : .brandIntent(workspaceID: selectedID, name: brandName, draft: draft)
                case "BR-ONB-003":
                    guard let existing else { throw OnboardingResumeError.inconsistentState }
                    let workEmailVerified = try await actions.isBrandWorkEmailVerified(profileID)
                    guard generation == checkGeneration else { return }
                    stage = .brandReview(workspaceID: selectedID, name: brandName, draft: existing,
                                         workEmailVerified: workEmailVerified)
                default:
                    throw OnboardingResumeError.inconsistentState
                }
            }
        } catch {
            if generation == checkGeneration { stage = .checkError(.brand, resolvedWorkspaceID) }
        }
    }

    @MainActor
    private func refreshBrandReview(workspaceID: UUID, name: String, draft: BrandOnboardingDraft) {
        checkGeneration += 1
        let generation = checkGeneration
        stage = .checking(.brand)
        Task {
            do {
                let workEmailVerified = try await actions.isBrandWorkEmailVerified(draft.profile_id)
                guard generation == checkGeneration else { return }
                stage = .brandReview(workspaceID: workspaceID, name: name, draft: draft,
                                     workEmailVerified: workEmailVerified)
            } catch {
                if generation == checkGeneration { stage = .checkError(.brand, workspaceID) }
            }
        }
    }

    @MainActor
    private func completionRequestID(for profileID: UUID) -> UUID {
        if let requestID = completionRequestIDs[profileID] { return requestID }
        let requestID = UUID()
        completionRequestIDs[profileID] = requestID
        return requestID
    }

    @MainActor
    private func finishCreatorSetup(_ draft: CreatorOnboardingDraft) async throws {
        let completedProfileID = try await actions.completeCreator(
            draft.profile_id, draft.revision, completionRequestID(for: draft.profile_id)
        )
        guard completedProfileID == draft.profile_id else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        stage = .saved(.creator, .complete)
    }

    @MainActor
    private func finishBrandSetup(_ draft: BrandOnboardingDraft) async throws {
        let completedProfileID = try await actions.completeBrand(
            draft.profile_id, draft.revision, completionRequestID(for: draft.profile_id)
        )
        guard completedProfileID == draft.profile_id else {
            throw OnboardingDraftError.changedOrUnavailable
        }
        stage = .saved(.brand, .complete)
    }

    private func backButton(action: @escaping () -> Void) -> some View {
        CosignBackButton(title: "Back", isDark: isDark, action: action)
            .padding(.leading, 12)
            .padding(.top, 8)
    }

    private func openSupport() {
        guard let url = URL(string: "https://discord.gg/GXcPAjk84h") else { return }
        openURL(url)
    }

    private func statusView(
        title: String,
        message: String?,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        ZStack {
            canvas.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                if let message {
                    Text(message)
                        .font(.body)
                        .foregroundStyle(muted)
                }
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                        .padding(.top, 8)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, 24)
        }
    }
}
