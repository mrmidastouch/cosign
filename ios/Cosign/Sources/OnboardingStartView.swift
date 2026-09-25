import SwiftUI

struct OnboardingStartActions {
    let loadAppearance: () async throws -> CosignAppearance?
    let saveAppearance: (CosignAppearance) async throws -> CosignAppearance
    let loadCreatorResume: () async throws -> CreatorOnboardingResume
    let loadBrandResume: (UUID?) async throws -> BrandOnboardingResume
    let ensureBrandDraft: (UUID) async throws -> BrandOnboardingDraft
    let saveBrandDraft: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let uploadBrandLogo: (Data, ProfileMediaUploadPlan) async throws -> String
    let beginCreator: (String, String) async throws -> CreatorSignupIdentity
    let beginBrand: (String, String) async throws -> BrandSignupIdentity

    @MainActor
    static var live: Self {
        .init(
            loadAppearance: { try await AppearancePreferenceService.load() },
            saveAppearance: { try await AppearancePreferenceService.save($0) },
            loadCreatorResume: { try await OnboardingResumeService.creator() },
            loadBrandResume: { try await OnboardingResumeService.brand(selectedWorkspaceID: $0) },
            ensureBrandDraft: { try await OnboardingDraftService.ensureBrand(profileID: $0) },
            saveBrandDraft: { draft, fields in
                try await OnboardingDraftService.saveBrand(
                    profileID: draft.profile_id,
                    expectedRevision: draft.revision,
                    fields: fields
                )
            },
            uploadBrandLogo: { data, plan in
                return try await ProfileMediaService.uploadAndRegister(data: data, plan: plan)
            },
            beginCreator: { name, handle in
                let identity = try await IdentityService.beginCreatorSignup(
                    handle: handle, displayName: name
                )
                _ = try await OnboardingDraftService.ensureCreator(profileID: identity.profileID)
                return identity
            },
            beginBrand: { name, handle in
                let identity = try await IdentityService.beginBrandSignup(
                    handle: handle, displayName: name
                )
                _ = try await OnboardingDraftService.ensureBrand(profileID: identity.profileID)
                return identity
            }
        )
    }
}

struct OnboardingStartView: View {
    let actions: OnboardingStartActions

    private enum SavedState {
        case inProgress
        case complete
    }

    private enum Stage {
        case loading
        case loadError
        case role
        case checking(SignupRole)
        case checkError(SignupRole, UUID?)
        case appearance(SignupRole)
        case identity(SignupRole)
        case brandBusiness(name: String, draft: BrandOnboardingDraft)
        case brandIntent(name: String, draft: BrandOnboardingDraft)
        case brandReview(name: String, draft: BrandOnboardingDraft)
        case chooseWorkspace([BrandWorkspaceOption])
        case saved(SignupRole, SavedState)
    }

    @State private var stage: Stage = .loading
    @State private var appearance: CosignAppearance?
    @State private var checkGeneration = 0

    var body: some View {
        Group {
            switch stage {
            case .loading:
                statusView(title: "Loading your setup…", message: nil)
            case .loadError:
                statusView(title: "We couldn’t load your setup.", message: "Your saved information is still on your account.", actionTitle: "Retry") {
                    Task { await loadInitial() }
                }
            case .role:
                OnboardingRoleChoiceView { role in
                    Task { await chooseRole(role) }
                }
            case .chooseWorkspace(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: appearance ?? .light,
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
            case .appearance(let role):
                OnboardingAppearanceChoiceView(
                    initialAppearance: appearance,
                    onSave: { selected in
                        let confirmed = try await actions.saveAppearance(selected)
                        if confirmed == selected { appearance = selected }
                        return confirmed
                    },
                    onContinue: { stage = .identity(role) }
                )
                .overlay(alignment: .topLeading) { backButton { stage = .role } }
            case .identity(let role):
                Group {
                    if role == .creator {
                        CreatorIdentityStepView(appearance: appearance ?? .light, onCreate: actions.beginCreator) { _ in
                            stage = .saved(role, .inProgress)
                        }
                    } else {
                        BrandIdentityStepView(appearance: appearance ?? .light, onCreate: actions.beginBrand) { identity in
                            // The selected workspace ID resolves this newly created Brand even
                            // when the account owns more than one workspace.
                            Task { await resumeBrand(workspaceID: identity.workspaceID) }
                        }
                    }
                }
                .overlay(alignment: .topLeading) { backButton { stage = .appearance(role) } }
            case .brandBusiness(let name, let draft):
                BrandBusinessStepView(
                    appearance: appearance ?? .light,
                    brandName: name,
                    draft: draft,
                    onUploadLogo: actions.uploadBrandLogo,
                    onSave: { fields in try await actions.saveBrandDraft(draft, fields) },
                    onSaved: { saved in stage = .brandIntent(name: name, draft: saved) },
                    onBack: { stage = .role }
                )
            case .brandIntent(let name, let draft):
                BrandIntentStepView(
                    appearance: appearance ?? .light,
                    draft: draft,
                    onSave: { fields in try await actions.saveBrandDraft(draft, fields) },
                    onSaved: { saved in stage = .brandReview(name: name, draft: saved) },
                    onBack: { stage = .brandBusiness(name: name, draft: draft) }
                )
            case .brandReview(let name, let draft):
                BrandReviewStepView(
                    appearance: appearance ?? .light,
                    brandName: name,
                    draft: draft,
                    onEditBusiness: { stage = .brandBusiness(name: name, draft: draft) },
                    onEditIntent: { stage = .brandIntent(name: name, draft: draft) }
                )
            case .saved(let role, let savedState):
                let message: String = switch savedState {
                case .inProgress: "Your identity is saved. The remaining setup steps are being prepared."
                case .complete: "Your profile is ready. The Desk is being prepared."
                }
                statusView(title: role == .creator ? "Creator setup" : "Brand setup", message: message, actionTitle: "Choose another path") {
                    stage = .role
                }
            }
        }
        .task {
            if case .loading = stage { await loadInitial() }
        }
    }

    @MainActor
    private func loadInitial() async {
        stage = .loading
        do {
            appearance = try await actions.loadAppearance()
            stage = .role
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
            case .identityRequired: stage = .appearance(role)
            case .draft: stage = .saved(role, .inProgress)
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
        stage = .checking(.brand)
        do {
            let resume = try await actions.loadBrandResume(workspaceID)
            guard generation == checkGeneration else { return }
            switch resume {
            case .identityRequired:
                stage = .appearance(.brand)
            case .chooseWorkspace(let workspaces):
                stage = .chooseWorkspace(workspaces)
            case .ready:
                stage = .saved(.brand, .complete)
            case .draft(_, let profileID, let brandName, let screen, let existing):
                if screen == "BR-ONB-001" || screen == "BR-ONB-002" {
                    let draft: BrandOnboardingDraft
                    if let existing { draft = existing }
                    else { draft = try await actions.ensureBrandDraft(profileID) }
                    guard generation == checkGeneration else { return }
                    stage = screen == "BR-ONB-001"
                        ? .brandBusiness(name: brandName, draft: draft)
                        : .brandIntent(name: brandName, draft: draft)
                } else {
                    guard let existing else { throw OnboardingResumeError.inconsistentState }
                    stage = .brandReview(name: brandName, draft: existing)
                }
            }
        } catch {
            if generation == checkGeneration { stage = .checkError(.brand, workspaceID) }
        }
    }

    private func backButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Back", systemImage: "arrow.left")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 15)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(CosignTheme.ink)
        .background(.white.opacity(0.95), in: Capsule())
        .padding(.leading, 12)
        .padding(.top, 8)
    }

    private func statusView(
        title: String,
        message: String?,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(CosignTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let message {
                    Text(message)
                        .font(.body)
                        .foregroundStyle(CosignTheme.muted)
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
