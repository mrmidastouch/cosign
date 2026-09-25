import SwiftUI

struct OnboardingStartActions {
    let loadAppearance: () async throws -> CosignAppearance?
    let saveAppearance: (CosignAppearance) async throws -> CosignAppearance
    let loadCreatorResume: () async throws -> CreatorOnboardingResume
    let loadBrandResume: () async throws -> BrandOnboardingResume
    let beginCreator: (String, String) async throws -> CreatorSignupIdentity
    let beginBrand: (String, String) async throws -> BrandSignupIdentity

    @MainActor
    static var live: Self {
        .init(
            loadAppearance: { try await AppearancePreferenceService.load() },
            saveAppearance: { try await AppearancePreferenceService.save($0) },
            loadCreatorResume: { try await OnboardingResumeService.creator() },
            loadBrandResume: { try await OnboardingResumeService.brand() },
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
        case chooseWorkspace
    }

    private enum Stage {
        case loading
        case loadError
        case role
        case checking(SignupRole)
        case checkError(SignupRole)
        case appearance(SignupRole)
        case identity(SignupRole)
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
            case .checking:
                statusView(title: "Loading your setup…", message: nil, actionTitle: "Back") {
                    checkGeneration += 1
                    stage = .role
                }
            case .checkError(let role):
                statusView(title: "We couldn’t load your setup.", message: "Your saved information is still on your account.", actionTitle: "Retry") {
                    Task { await chooseRole(role) }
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
                        BrandIdentityStepView(appearance: appearance ?? .light, onCreate: actions.beginBrand) { _ in
                            stage = .saved(role, .inProgress)
                        }
                    }
                }
                .overlay(alignment: .topLeading) { backButton { stage = .appearance(role) } }
            case .saved(let role, let savedState):
                let message: String = switch savedState {
                case .inProgress: "Your identity is saved. The remaining setup steps are being prepared."
                case .complete: "Your profile is ready. The Desk is being prepared."
                case .chooseWorkspace: "You have more than one Brand workspace. Workspace selection is being prepared."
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
        checkGeneration += 1
        let generation = checkGeneration
        stage = .checking(role)
        do {
            if role == .creator {
                let resume = try await actions.loadCreatorResume()
                guard generation == checkGeneration else { return }
                switch resume {
                case .identityRequired: stage = .appearance(role)
                case .draft: stage = .saved(role, .inProgress)
                case .ready: stage = .saved(role, .complete)
                }
            } else {
                let resume = try await actions.loadBrandResume()
                guard generation == checkGeneration else { return }
                switch resume {
                case .identityRequired: stage = .appearance(role)
                case .chooseWorkspace: stage = .saved(role, .chooseWorkspace)
                case .draft: stage = .saved(role, .inProgress)
                case .ready: stage = .saved(role, .complete)
                }
            }
        } catch {
            if generation == checkGeneration { stage = .checkError(role) }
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
