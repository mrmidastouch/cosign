import SwiftUI

struct OnboardingStartActions {
    let loadAppearance: () async throws -> CosignAppearance?
    let loadAccountSignupIdentities: () async throws -> AccountSignupIdentities
    let loadCreatorResume: () async throws -> CreatorOnboardingResume
    let loadCreatorConnections: (UUID) async throws -> [CreatorSocialConnection]
    let loadBrandResume: (UUID?) async throws -> BrandOnboardingResume
    let isBrandWorkEmailVerified: (UUID, UUID) async throws -> Bool
    let requestBrandWorkEmailVerification: (UUID, UUID) async throws -> Void
    let ensureCreatorDraft: (UUID, UUID) async throws -> CreatorOnboardingDraft
    let saveCreatorDraft: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let completeCreator: (UUID, Int64, UUID, UUID) async throws -> UUID
    let uploadCreatorPhoto: (Data, ProfileMediaUploadPlan, UUID) async throws -> String
    let ensureBrandDraft: (UUID, UUID) async throws -> BrandOnboardingDraft
    let saveBrandDraft: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let completeBrand: (UUID, Int64, UUID, UUID) async throws -> UUID
    let uploadBrandLogo: (Data, ProfileMediaUploadPlan, UUID) async throws -> String
    let beginCreator: (String, String) async throws -> CreatorSignupIdentity
    let beginBrand: (String, String) async throws -> BrandSignupIdentity

    @MainActor
    static var live: Self {
        .init(
            loadAppearance: { try await AppearancePreferenceService.load() },
            loadAccountSignupIdentities: { try await IdentityService.loadAccountSignupIdentities() },
            loadCreatorResume: { try await OnboardingResumeService.creator() },
            loadCreatorConnections: { expectedOwnerID in
                let client = try CosignBackend.client
                let session = try await client.auth.session
                guard session.user.id == expectedOwnerID else {
                    throw OnboardingResumeError.inconsistentState
                }
                let connections = try await CampaignApplicationService.listCreatorConnections(
                    creatorUserID: expectedOwnerID
                )
                guard client.auth.currentSession?.user.id == expectedOwnerID,
                      connections.allSatisfy({ $0.creator_user_id == expectedOwnerID }) else {
                    throw OnboardingResumeError.inconsistentState
                }
                return connections
            },
            loadBrandResume: { try await OnboardingResumeService.brand(selectedWorkspaceID: $0) },
            isBrandWorkEmailVerified: { profileID, ownerID in
                try await OnboardingDraftService.isBrandWorkEmailVerified(
                    profileID: profileID, expectedOwnerID: ownerID
                )
            },
            requestBrandWorkEmailVerification: { profileID, ownerID in
                try await OnboardingDraftService.requestBrandWorkEmailVerification(
                    profileID: profileID, expectedOwnerID: ownerID
                )
            },
            ensureCreatorDraft: { profileID, ownerID in
                try await OnboardingDraftService.ensureCreator(
                    profileID: profileID, expectedOwnerID: ownerID
                )
            },
            saveCreatorDraft: { draft, fields in
                try await OnboardingDraftService.saveCreator(
                    profileID: draft.profile_id,
                    expectedRevision: draft.revision,
                    fields: fields,
                    expectedOwnerID: draft.owner_user_id
                )
            },
            completeCreator: { profileID, revision, requestID, ownerID in
                try await OnboardingDraftService.completeCreator(
                    profileID: profileID, expectedRevision: revision, requestID: requestID,
                    expectedOwnerID: ownerID
                )
            },
            uploadCreatorPhoto: { data, plan, ownerID in
                try await ProfileMediaService.uploadAndRegister(
                    data: data, plan: plan, expectedOwnerID: ownerID
                )
            },
            ensureBrandDraft: { profileID, ownerID in
                try await OnboardingDraftService.ensureBrand(
                    profileID: profileID, expectedOwnerID: ownerID
                )
            },
            saveBrandDraft: { draft, fields in
                try await OnboardingDraftService.saveBrand(
                    profileID: draft.profile_id,
                    expectedRevision: draft.revision,
                    fields: fields,
                    expectedOwnerID: draft.owner_user_id
                )
            },
            completeBrand: { profileID, revision, requestID, ownerID in
                try await OnboardingDraftService.completeBrand(
                    profileID: profileID, expectedRevision: revision, requestID: requestID,
                    expectedOwnerID: ownerID
                )
            },
            uploadBrandLogo: { data, plan, ownerID in
                return try await ProfileMediaService.uploadAndRegister(
                    data: data, plan: plan, expectedOwnerID: ownerID
                )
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

enum OnboardingProgressCopy {
    static func brandSavedMessage(workEmailVerificationAvailable: Bool) -> String {
        if workEmailVerificationAvailable {
            return "Your profile is saved. Verify your work email to finish setup."
        }
        return "Your profile is saved. Work-email verification isn’t available yet."
    }
}

struct BrandWorkEmailStatusRefresh: Equatable {
    let ownerID: UUID
    let id = UUID()
}

private enum BrandWorkEmailStatusRefreshKey: EnvironmentKey {
    static let defaultValue: BrandWorkEmailStatusRefresh? = nil
}

extension EnvironmentValues {
    var brandWorkEmailStatusRefresh: BrandWorkEmailStatusRefresh? {
        get { self[BrandWorkEmailStatusRefreshKey.self] }
        set { self[BrandWorkEmailStatusRefreshKey.self] = newValue }
    }
}

struct OnboardingStartView: View {
    let actions: OnboardingStartActions
    let onSignOutRequested: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandWorkEmailStatusRefresh) private var brandWorkEmailStatusRefresh

    private enum SavedState {
        case inProgress
        case complete
    }

    private struct AccountSheetRequest: Identifiable {
        let ownerID: UUID
        var id: UUID { ownerID }
    }

    private enum Stage {
        case loading
        case loadError
        case roleConflict
        case staffWorkspace
        case partnerWorkspace
        case brandWorkspaceUnavailable
        case brandWorkspaceAwaitingOwner(workspaceID: UUID, name: String)
        case role
        case checking(SignupRole)
        case checkError(SignupRole, UUID?)
        case identity(SignupRole)
        case correctIdentity(role: SignupRole, workspaceID: UUID?, identity: OnboardingProfileIdentity)
        case creatorAccounts(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorExperience(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorNiches(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorWork(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorReview(name: String, handle: String, connections: [CreatorSocialConnection], draft: CreatorOnboardingDraft)
        case creatorSetupDesk(name: String, handle: String, draft: CreatorOnboardingDraft)
        case brandBusiness(workspaceID: UUID, name: String, draft: BrandOnboardingDraft)
        case brandIntent(workspaceID: UUID, name: String, draft: BrandOnboardingDraft)
        case brandReview(workspaceID: UUID, name: String, draft: BrandOnboardingDraft, workEmailVerified: Bool)
        case brandDesk(workspaceID: UUID)
        case chooseWorkspace([BrandWorkspaceOption])
        case saved(SignupRole, SavedState)
    }

    @State private var stage: Stage = .loading
    @State private var appearance: CosignAppearance?
    @State private var checkGeneration = 0
    @State private var initialLoadGeneration = 0
    @State private var completionRequestIDs: [UUID: UUID] = [:]
    @State private var showingAccountLifecycle = false
    @State private var supportRequest: AccountSheetRequest?
    @State private var unassignedOwnerID: UUID?
    @State private var brandInvitationRequest: AccountSheetRequest?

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
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var privateSupportAction: (() -> Void)? {
        guard SupportTicketsAvailability.ready else { return nil }
        return { openPrivateSupport() }
    }

    private var joinBrandWorkspaceAction: (() -> Void)? {
        guard BrandTeamMembersService.onboardingInvitationAvailable,
              let unassignedOwnerID else { return nil }
        return { brandInvitationRequest = AccountSheetRequest(ownerID: unassignedOwnerID) }
    }

    init(actions: OnboardingStartActions, onSignOutRequested: @escaping () -> Void = {}) {
        self.actions = actions
        self.onSignOutRequested = onSignOutRequested
    }

    var body: some View {
        Group {
            switch stage {
            case .loading:
                statusView(title: "Loading your setup…", message: nil)
            case .loadError:
                statusView(
                    title: "We couldn’t load your setup.",
                    message: "Your saved details are safe.",
                    actionTitle: "Retry",
                    accountLifecycleAvailable: true,
                    supportShortcutAvailable: true
                ) {
                    Task { await loadInitial() }
                }
            case .roleConflict:
                statusView(
                    title: "This account has conflicting roles.",
                    message: "Contact Cosign support to resolve your access.",
                    actionTitle: "Contact Cosign support",
                    accountLifecycleAvailable: true
                ) { openSupport() }
            case .staffWorkspace:
                StaffWorkspaceEntryView(appearance: effectiveAppearance, onSignOutRequested: onSignOutRequested)
            case .partnerWorkspace:
                PartnerWorkspaceSummaryView(
                    appearance: effectiveAppearance,
                    onSignOutRequested: onSignOutRequested
                )
            case .brandWorkspaceUnavailable:
                statusView(
                    title: "No Brand workspace found.",
                    message: "Contact Cosign support if this seems wrong.",
                    actionTitle: "Contact Cosign support",
                    accountLifecycleAvailable: true
                ) { openSupport() }
            case .brandWorkspaceAwaitingOwner(let workspaceID, let name):
                BrandWorkspacePendingSetupView(name: name, appearance: effectiveAppearance,
                                              onSignOutRequested: onSignOutRequested) {
                    await resumeBrand(workspaceID: workspaceID)
                }
            case .role:
                OnboardingRoleChoiceView(
                    appearance: effectiveAppearance,
                    onOpenAccountData: { showingAccountLifecycle = true },
                    onOpenSupport: privateSupportAction,
                    onJoinBrandWorkspace: joinBrandWorkspaceAction,
                    onContinue: { role in Task { await chooseRole(role) } }
                )
            case .chooseWorkspace(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: effectiveAppearance,
                    workspaces: workspaces,
                    onChoose: { workspaceID in Task { await resumeBrand(workspaceID: workspaceID) } },
                    onBack: { stage = .role }
                )
            case .checking:
                statusView(title: "Checking your saved setup…", message: nil, actionTitle: "Back") {
                    checkGeneration += 1
                    stage = .role
                }
            case .checkError(let role, let workspaceID):
                statusView(
                    title: "We couldn’t load your setup.",
                    message: "Your saved details are safe.",
                    actionTitle: "Retry",
                    secondaryActionTitle: "Back to roles",
                    secondaryAction: {
                        checkGeneration += 1
                        stage = .role
                    },
                    accountLifecycleAvailable: true,
                    supportShortcutAvailable: true
                ) {
                    Task {
                        if role == .brand { await resumeBrand(workspaceID: workspaceID) }
                        else { await chooseRole(role) }
                    }
                }
            case .identity(let role):
                Group {
                    if role == .creator {
                        CreatorIdentityStepView(
                            appearance: effectiveAppearance,
                            onBack: { stage = .role },
                            onCreate: actions.beginCreator,
                            onCreated: { _ in
                                Task { await chooseRole(.creator) }
                            },
                            onResumeExistingSetup: { await chooseRole(.creator) }
                        )
                    } else {
                        BrandIdentityStepView(
                            appearance: effectiveAppearance,
                            onBack: { stage = .role },
                            onCreate: actions.beginBrand,
                            onCreated: { identity in
                                // Resolve this newly created Brand by its exact workspace ID.
                                Task { await resumeBrand(workspaceID: identity.workspaceID) }
                            },
                            onResumeExistingSetup: { await resumeBrand(workspaceID: nil) }
                        )
                    }
                }
            case .correctIdentity(let role, let workspaceID, let identity):
                let generation = checkGeneration
                OnboardingIdentityCorrectionView(
                    role: role, appearance: effectiveAppearance, identity: identity, workspaceID: workspaceID,
                    onReturnToReview: {
                        Task {
                            await returnFromIdentityCorrection(
                                role: role, workspaceID: workspaceID, identity: identity, generation: generation
                            )
                        }
                    }
                )
                .id(identity.id)
            case .creatorAccounts(let name, let handle, let connections, let draft):
                CreatorAccountsStepView(
                    appearance: effectiveAppearance,
                    displayName: name, handle: handle, connections: connections,
                    draft: draft,
                    onUploadPhoto: actions.uploadCreatorPhoto,
                    onSave: actions.saveCreatorDraft,
                    onSaved: { saved, refreshedConnections in
                        stage = .creatorExperience(
                            name: name, handle: handle,
                            connections: refreshedConnections, draft: saved
                        )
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
                    onRefreshConnections: { try await refreshCreatorReviewConnections(draft) },
                    onOpenSupport: privateSupportAction,
                    onSaveProgress: { try await saveCreatorProgressAndOpenDesk(name: name, handle: handle, draft: draft) },
                    onComplete: { try await finishCreatorSetup(draft) }
                )
            case .creatorSetupDesk(let name, let handle, let draft):
                CreatorSetupDeskView(
                    displayName: name,
                    handle: handle,
                    draft: draft,
                    appearance: effectiveAppearance,
                    onSignOutRequested: onSignOutRequested,
                    onResume: { Task { await chooseRole(.creator) } }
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
                    verificationActionsEnabled: OnboardingDraftService.brandWorkEmailVerificationEnabled,
                    onRequestWorkEmailVerification: {
                        try await actions.requestBrandWorkEmailVerification(
                            draft.profile_id, draft.owner_user_id
                        )
                    },
                    onRefreshWorkEmailVerification: {
                        try await refreshWorkEmailVerification(workspaceID: workspaceID, draft: draft)
                    },
                    onEditBusiness: {
                        checkGeneration += 1
                        stage = .brandBusiness(workspaceID: workspaceID, name: name, draft: draft)
                    },
                    onEditIntent: {
                        checkGeneration += 1
                        stage = .brandIntent(workspaceID: workspaceID, name: name, draft: draft)
                    },
                    onOpenAccountData: { showingAccountLifecycle = true },
                    onOpenSupport: privateSupportAction,
                    onSaveProgress: {
                        checkGeneration += 1
                        stage = .saved(.brand, .inProgress)
                    },
                    onComplete: { try await finishBrandSetup(workspaceID: workspaceID, draft: draft) }
                )
                .task(id: brandWorkEmailStatusRefresh) {
                    guard !workEmailVerified,
                          brandWorkEmailStatusRefresh?.ownerID == draft.owner_user_id else { return }
                    _ = try? await refreshWorkEmailVerification(workspaceID: workspaceID, draft: draft)
                }
            case .brandDesk(let workspaceID):
                SelectedRoleDeskEntryView(
                    role: .brand,
                    appearance: effectiveAppearance,
                    selectedBrandWorkspaceID: workspaceID,
                    onSignOutRequested: onSignOutRequested
                )
            case .saved(let role, .complete):
                SelectedRoleDeskEntryView(
                    role: role,
                    appearance: effectiveAppearance,
                    onSignOutRequested: onSignOutRequested
                )
            case .saved(let role, .inProgress):
                statusView(
                    title: role == .creator ? "Creator setup" : "Brand setup",
                    message: role == .creator
                        ? "Your profile is saved. A verified social account is required to finish."
                        : OnboardingProgressCopy.brandSavedMessage(
                            workEmailVerificationAvailable: OnboardingDraftService.brandWorkEmailVerificationEnabled
                        ),
                    actionTitle: role == .creator ? "Continue setup" : "Continue profile setup",
                    accountLifecycleAvailable: true,
                    supportShortcutAvailable: true
                ) { Task { await chooseRole(role) } }
            }
        }
        .preferredColorScheme(preferredColorSchemeOverride)
        .sheet(isPresented: $showingAccountLifecycle) {
            NavigationStack {
                AccountLifecycleView(
                    appearance: effectiveAppearance,
                    onSignOutRequested: onSignOutRequested
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showingAccountLifecycle = false }
                            .accessibilityIdentifier("brand-onboarding-account-data-dismiss")
                    }
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(item: $supportRequest) { request in
            NavigationStack {
                SupportTicketsView(appearance: effectiveAppearance, linkedOwnerID: request.ownerID)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { supportRequest = nil }
                        }
                    }
            }
        }
        .sheet(item: $brandInvitationRequest) { request in
            BrandWorkspaceInvitationJoinView(expectedActorID: request.ownerID) { workspaceID in
                guard case .role = stage, unassignedOwnerID == request.ownerID,
                      brandInvitationRequest?.ownerID == request.ownerID else { return }
                brandInvitationRequest = nil
                unassignedOwnerID = nil
                Task { await resumeBrand(workspaceID: workspaceID, expectedOwnerID: request.ownerID) }
            }
        }
        .task {
            if case .loading = stage { await loadInitial() }
        }
    }

    @MainActor
    private func loadInitial() async {
        initialLoadGeneration += 1
        let generation = initialLoadGeneration
        unassignedOwnerID = nil
        stage = .loading
        do {
            // Appearance is a preference, not an access requirement. A stale
            // preference read should never prevent a signed-in member from
            // reopening their saved setup.
            let loadedAppearance = try? await actions.loadAppearance()
            guard generation == initialLoadGeneration else { return }
            appearance = loadedAppearance
            let identities = try await actions.loadAccountSignupIdentities()
            guard generation == initialLoadGeneration else { return }
            switch identities.role {
            case .conflict:
                stage = .roleConflict
            case .staff:
                stage = .staffWorkspace
            case .partner:
                stage = .partnerWorkspace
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
                unassignedOwnerID = identities.ownerUserID
                stage = .role
            }
        } catch {
            if generation == initialLoadGeneration { stage = .loadError }
        }
    }

    @MainActor
    private func chooseRole(_ role: SignupRole, expectedOwnerID: UUID? = nil) async {
        guard isCurrentOnboardingOwner(expectedOwnerID) else { return }
        if role == .brand {
            await resumeBrand(workspaceID: nil, expectedOwnerID: expectedOwnerID)
            return
        }
        checkGeneration += 1
        let generation = checkGeneration
        stage = .checking(role)
        do {
            let resume = try await actions.loadCreatorResume()
            guard generation == checkGeneration, isCurrentOnboardingOwner(expectedOwnerID) else { return }
            switch resume {
            case .identityRequired: stage = .identity(role)
            case .draft(let ownerUserID, let profileID, let name, let handle, let screen, let existing):
                guard expectedOwnerID == nil || ownerUserID == expectedOwnerID else { return }
                let draft: CreatorOnboardingDraft
                if let existing { draft = existing }
                else { draft = try await actions.ensureCreatorDraft(profileID, ownerUserID) }
                guard generation == checkGeneration, isCurrentOnboardingOwner(expectedOwnerID) else { return }
                let connections = try await actions.loadCreatorConnections(ownerUserID)
                guard generation == checkGeneration, isCurrentOnboardingOwner(expectedOwnerID) else { return }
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
            if generation == checkGeneration, isCurrentOnboardingOwner(expectedOwnerID) {
                stage = .checkError(role, nil)
            }
        }
    }

    @MainActor
    private func resumeBrand(workspaceID: UUID?, expectedOwnerID: UUID? = nil) async {
        guard expectedOwnerID == nil
                || (try? CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID else { return }
        checkGeneration += 1
        let generation = checkGeneration
        var resolvedWorkspaceID = workspaceID
        stage = .checking(.brand)
        do {
            let resume = try await actions.loadBrandResume(workspaceID)
            guard !Task.isCancelled, generation == checkGeneration,
                  expectedOwnerID == nil
                    || (try? CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID else { return }
            switch resume {
            case .identityRequired:
                stage = workspaceID.map { .checkError(.brand, $0) } ?? .identity(.brand)
            case .chooseWorkspace(let workspaces):
                guard workspaceID == nil else { throw OnboardingResumeError.inconsistentState }
                stage = .chooseWorkspace(workspaces)
            case .ready(let selectedID, _, _):
                guard workspaceID == nil || selectedID == workspaceID else {
                    throw OnboardingResumeError.inconsistentState
                }
                stage = .brandDesk(workspaceID: selectedID)
            case .awaitingOwner(let selectedID, let name):
                guard workspaceID == nil || selectedID == workspaceID else {
                    throw OnboardingResumeError.inconsistentState
                }
                stage = .brandWorkspaceAwaitingOwner(workspaceID: selectedID, name: name)
            case .draft(let ownerUserID, let selectedID, let profileID, let brandName, let screen, let existing):
                guard workspaceID == nil || selectedID == workspaceID else {
                    throw OnboardingResumeError.inconsistentState
                }
                resolvedWorkspaceID = selectedID
                switch screen {
                case "BR-ONB-001", "BR-ONB-002":
                    let draft: BrandOnboardingDraft
                    if let existing { draft = existing }
                    else { draft = try await actions.ensureBrandDraft(profileID, ownerUserID) }
                    guard generation == checkGeneration else { return }
                    stage = screen == "BR-ONB-001"
                        ? .brandBusiness(workspaceID: selectedID, name: brandName, draft: draft)
                        : .brandIntent(workspaceID: selectedID, name: brandName, draft: draft)
                case "BR-ONB-003":
                    guard let existing else { throw OnboardingResumeError.inconsistentState }
                    let workEmailVerified = try await actions.isBrandWorkEmailVerified(
                        profileID, ownerUserID
                    )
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
    private func refreshWorkEmailVerification(workspaceID: UUID, draft: BrandOnboardingDraft) async throws -> Bool {
        let generation = checkGeneration
        let verified = try await actions.isBrandWorkEmailVerified(draft.profile_id, draft.owner_user_id)
        guard !Task.isCancelled, generation == checkGeneration,
              case let .brandReview(activeWorkspaceID, name, activeDraft, alreadyVerified) = stage,
              activeWorkspaceID == workspaceID,
              activeDraft.profile_id == draft.profile_id,
              activeDraft.owner_user_id == draft.owner_user_id,
              activeDraft.revision == draft.revision else { return false }
        if verified && !alreadyVerified {
            stage = .brandReview(workspaceID: workspaceID, name: name,
                                 draft: activeDraft, workEmailVerified: true)
        }
        return verified || alreadyVerified
    }

    @MainActor
    private func refreshBrandReview(workspaceID: UUID, name: String, draft: BrandOnboardingDraft) {
        checkGeneration += 1
        let generation = checkGeneration
        stage = .checking(.brand)
        Task {
            do {
                let workEmailVerified = try await actions.isBrandWorkEmailVerified(
                    draft.profile_id, draft.owner_user_id
                )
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
    private func saveCreatorProgressAndOpenDesk(
        name: String,
        handle: String,
        draft: CreatorOnboardingDraft
    ) async throws {
        let fields = CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-005",
            avatarPath: draft.avatar_path,
            experience: draft.experience,
            campaignTypes: draft.campaign_types,
            bio: draft.bio,
            niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
        let saved = try await actions.saveCreatorDraft(draft, fields)
        guard saved.profile_id == draft.profile_id,
              saved.current_screen == "CON-ONB-005" else {
            throw OnboardingDraftError.unconfirmed
        }
        stage = .creatorSetupDesk(name: name, handle: handle, draft: saved)
    }

    @MainActor
    private func refreshCreatorReviewConnections(_ draft: CreatorOnboardingDraft) async throws {
        let generation = checkGeneration
        let latest = try await actions.loadCreatorConnections(draft.owner_user_id)
        guard !Task.isCancelled, generation == checkGeneration,
              case let .creatorReview(name, handle, _, activeDraft) = stage,
              activeDraft.profile_id == draft.profile_id,
              activeDraft.owner_user_id == draft.owner_user_id,
              activeDraft.revision == draft.revision else { return }
        stage = .creatorReview(name: name, handle: handle, connections: latest, draft: activeDraft)
    }

    @MainActor
    private func finishCreatorSetup(_ draft: CreatorOnboardingDraft) async throws {
        let generation = checkGeneration
        do {
            let completedProfileID = try await actions.completeCreator(
                draft.profile_id, draft.revision, completionRequestID(for: draft.profile_id),
                draft.owner_user_id
            )
            guard completedProfileID == draft.profile_id else {
                throw OnboardingDraftError.changedOrUnavailable
            }
            stage = .saved(.creator, .complete)
        } catch PublicProfileTextRejection.identity {
            try await openIdentityCorrection(
                role: .creator, workspaceID: nil, profileID: draft.profile_id,
                ownerID: draft.owner_user_id, revision: draft.revision, generation: generation
            )
        } catch OnboardingDraftError.changedOrUnavailable,
                OnboardingDraftError.verifiedSocialConnectionRequired {
            // The draft or its connected-account status changed after review.
            // Reopen the server's current step and connection list so retrying
            // cannot trap the creator on stale data.
            await chooseRole(.creator)
        }
    }

    @MainActor
    private func finishBrandSetup(workspaceID: UUID, draft: BrandOnboardingDraft) async throws {
        let generation = checkGeneration
        do {
            let completedProfileID = try await actions.completeBrand(
                draft.profile_id, draft.revision, completionRequestID(for: draft.profile_id),
                draft.owner_user_id
            )
            guard completedProfileID == draft.profile_id else {
                throw OnboardingDraftError.changedOrUnavailable
            }
            stage = .brandDesk(workspaceID: workspaceID)
        } catch PublicProfileTextRejection.identity {
            try await openIdentityCorrection(
                role: .brand, workspaceID: workspaceID, profileID: draft.profile_id,
                ownerID: draft.owner_user_id, revision: draft.revision, generation: generation
            )
        } catch OnboardingDraftError.changedOrUnavailable {
            // The saved Brand draft or completion state changed while review was open.
            // Reload the server's current step so the owner can continue from fresh data.
            await resumeBrand(workspaceID: workspaceID)
        }
    }

    @MainActor
    private func openIdentityCorrection(
        role: SignupRole, workspaceID: UUID?, profileID: UUID, ownerID: UUID, revision: Int64, generation: Int
    ) async throws {
        let identity = try await OnboardingDraftService.loadUnpublishedIdentity(
            profileID: profileID, expectedOwnerID: ownerID, role: role
        )
        guard generation == checkGeneration, !Task.isCancelled, isCurrentOnboardingOwner(ownerID) else { return }
        switch stage {
        case .creatorReview(_, _, _, let current) where role == .creator && workspaceID == nil:
            guard current.owner_user_id == ownerID, current.profile_id == profileID, current.revision == revision else { return }
        case .brandReview(let selected, _, let current, _) where role == .brand && selected == workspaceID:
            guard current.owner_user_id == ownerID, current.profile_id == profileID, current.revision == revision else { return }
        default:
            return
        }
        stage = .correctIdentity(role: role, workspaceID: workspaceID, identity: identity)
    }

    @MainActor
    private func returnFromIdentityCorrection(
        role: SignupRole, workspaceID: UUID?, identity: OnboardingProfileIdentity, generation: Int
    ) async {
        guard !Task.isCancelled, generation == checkGeneration,
              isCurrentOnboardingOwner(identity.owner_user_id),
              case .correctIdentity(let activeRole, let activeWorkspace, let activeIdentity) = stage,
              activeRole == role, activeWorkspace == workspaceID, activeIdentity.id == identity.id,
              activeIdentity.owner_user_id == identity.owner_user_id,
              activeIdentity.profile_revision == identity.profile_revision else { return }
        if role == .creator {
            await chooseRole(.creator, expectedOwnerID: identity.owner_user_id)
        } else {
            await resumeBrand(workspaceID: workspaceID, expectedOwnerID: identity.owner_user_id)
        }
    }

    private func isCurrentOnboardingOwner(_ expectedOwnerID: UUID?) -> Bool {
        guard let expectedOwnerID else { return true }
        return (try? CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID
    }

    private func openSupport() {
        if SupportTicketsAvailability.ready {
            openPrivateSupport()
            return
        }
        guard let url = URL(string: "https://discord.gg/GXcPAjk84h") else { return }
        openURL(url)
    }

    private func openPrivateSupport() {
        guard SupportTicketsAvailability.ready,
              let ownerID = try? CosignBackend.client.auth.currentSession?.user.id else { return }
        supportRequest = AccountSheetRequest(ownerID: ownerID)
    }

    private func statusView(
        title: String,
        message: String?,
        actionTitle: String? = nil,
        secondaryActionTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil,
        accountLifecycleAvailable: Bool = false,
        supportShortcutAvailable: Bool = false,
        action: (() -> Void)? = nil
    ) -> some View {
        ZStack {
            CosignOnboardingBackground(isDark: isDark)

            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 22) {
                        CosignCenteredWordmark(isDark: isDark, width: 118)

                        VStack(spacing: 14) {
                            if message == nil {
                                ProgressView()
                                    .tint(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                                    .accessibilityHidden(true)
                            }

                            Text(title)
                                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                                .tracking(-0.75)
                                .foregroundStyle(ink)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)

                            if let message {
                                Text(message)
                                    .font(.body)
                                    .foregroundStyle(muted)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if let actionTitle, let action {
                                Button(action: action) {
                                    Text(actionTitle)
                                        .font(.headline.weight(.semibold))
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity, minHeight: 56)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(isDark ? CosignTheme.darkCanvas : .white)
                                .background(isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple, in: Capsule())
                                .overlay(Capsule().strokeBorder(isDark ? .white.opacity(0.22) : .white.opacity(0.42), lineWidth: 1))
                                .shadow(color: (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple).opacity(0.22), radius: 15, y: 7)
                                .padding(.top, 8)
                            }

                            if let secondaryActionTitle, let secondaryAction {
                                CosignBackButton(
                                    title: secondaryActionTitle,
                                    isDark: isDark,
                                    action: secondaryAction
                                )
                                .padding(.top, 2)
                            }

                            if accountLifecycleAvailable {
                                Button("Account & data") {
                                    showingAccountLifecycle = true
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(muted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("onboarding-account-data-entry")
                                .accessibilityHint("Manage your account, request a data export, or request account deletion.")
                            }
                            if supportShortcutAvailable, let privateSupportAction {
                                Button("Contact support", action: privateSupportAction)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(muted)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("onboarding.support")
                            }
                        }
                        .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 18 : 24)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

}
