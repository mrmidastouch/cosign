import Foundation
import Supabase

enum WorkspaceLoadStage: String {
    case authenticatedUser = "authenticated-user"
    case creatorIdentity = "creator-identity"
    case brandWorkspaces = "brand-workspaces"
    case brandMemberships = "brand-memberships"
    case staffRole = "staff-role"
    case partnerRole = "partner-role"
    case creatorProfile = "creator-profile"
    case creatorDraft = "creator-draft"
    case brandProfile = "brand-profile"
    case brandDraft = "brand-draft"
    case creatorState = "creator-state"
    case brandState = "brand-state"
    case workspaceRoute = "workspace-route"
}

struct WorkspaceLoadFailure: Error {
    let stage: WorkspaceLoadStage
    let underlyingError: Error
    let localSessionAvailable: Bool?

    init(
        stage: WorkspaceLoadStage,
        underlyingError: Error,
        localSessionAvailable: Bool? = nil
    ) {
        self.stage = stage
        self.underlyingError = underlyingError
        self.localSessionAvailable = localSessionAvailable
    }
}

func withWorkspaceLoadStage<Value>(
    _ stage: WorkspaceLoadStage,
    operation: () async throws -> Value
) async throws -> Value {
    do {
        return try await operation()
    } catch let failure as WorkspaceLoadFailure {
        throw failure
    } catch {
        throw WorkspaceLoadFailure(stage: stage, underlyingError: error)
    }
}

enum OnboardingResumeError: Error {
    case profileUnavailable
    case workspaceUnavailable
    case inconsistentState
}

enum CreatorOnboardingResume {
    case identityRequired
    case draft(ownerUserID: UUID, profileID: UUID, displayName: String, handle: String, screen: String, draft: CreatorOnboardingDraft?)
    case ready(profileID: UUID)
}

enum BrandOnboardingResume {
    case identityRequired
    case chooseWorkspace([BrandWorkspaceOption])
    case awaitingOwner(workspaceID: UUID, brandName: String)
    case draft(ownerUserID: UUID, workspaceID: UUID, profileID: UUID, brandName: String, screen: String, draft: BrandOnboardingDraft?)
    case ready(workspaceID: UUID, profileID: UUID, brandName: String)
}

struct BrandWorkspaceOption {
    let workspaceID: UUID
    let profileID: UUID
    let brandName: String
    let handle: String
}

private struct ProfilePublication: Decodable {
    let id: UUID
    let published_at: String?
    let display_name: String
    let handle: String
}

enum OnboardingResumeService {
    static func creator(knownIdentities: AccountSignupIdentities? = nil) async throws -> CreatorOnboardingResume {
        let identities: AccountSignupIdentities
        if let knownIdentities {
            identities = knownIdentities
        } else {
            identities = try await IdentityService.loadAccountSignupIdentities()
        }
        switch identities.role {
        case .creator:
            break
        case .unassigned:
            // Role choice is the point where a new account commits to a role.
            // No Creator identity exists yet, so continue to identity setup.
            return .identityRequired
        default:
            throw WorkspaceLoadFailure(
                stage: .creatorState,
                underlyingError: OnboardingResumeError.inconsistentState
            )
        }
        guard let creator = identities.creator else { return .identityRequired }

        let profile = try await withWorkspaceLoadStage(.creatorProfile) {
            try await profileState(profileID: creator.profileID, expectedOwnerID: identities.ownerUserID)
        }
        let published = profile.published_at != nil
        switch creator.onboardingState {
        case "complete":
            guard published else {
                throw WorkspaceLoadFailure(
                    stage: .creatorState,
                    underlyingError: OnboardingResumeError.inconsistentState
                )
            }
            return .ready(profileID: creator.profileID)
        case "in_progress":
            guard !published else {
                throw WorkspaceLoadFailure(
                    stage: .creatorState,
                    underlyingError: OnboardingResumeError.inconsistentState
                )
            }
            let draft = try await withWorkspaceLoadStage(.creatorDraft) {
                try await OnboardingDraftService.loadCreator(
                    profileID: creator.profileID, expectedOwnerID: identities.ownerUserID
                )
            }
            return .draft(
                ownerUserID: identities.ownerUserID,
                profileID: creator.profileID,
                displayName: profile.display_name,
                handle: profile.handle,
                screen: draft?.current_screen ?? "CON-ONB-001",
                draft: draft
            )
        default:
            throw WorkspaceLoadFailure(
                stage: .creatorState,
                underlyingError: OnboardingResumeError.inconsistentState
            )
        }
    }

    static func brand(
        selectedWorkspaceID: UUID? = nil,
        knownIdentities: AccountSignupIdentities? = nil
    ) async throws -> BrandOnboardingResume {
        let identities: AccountSignupIdentities
        if let knownIdentities {
            identities = knownIdentities
        } else {
            identities = try await IdentityService.loadAccountSignupIdentities()
        }
        switch identities.role {
        case .brand:
            break
        case .unassigned:
            // A new account has not created its first Brand workspace yet.
            return .identityRequired
        default:
            throw WorkspaceLoadFailure(
                stage: .brandState,
                underlyingError: OnboardingResumeError.inconsistentState
            )
        }
        guard !identities.brands.isEmpty else { return .identityRequired }
        if selectedWorkspaceID == nil && identities.brands.count > 1 {
            var options: [BrandWorkspaceOption] = []
            for brand in identities.brands {
                let profile = try await withWorkspaceLoadStage(.brandProfile) {
                    try await profileState(profileID: brand.profileID, expectedOwnerID: identities.ownerUserID)
                }
                options.append(.init(
                    workspaceID: brand.workspaceID,
                    profileID: brand.profileID,
                    brandName: profile.display_name,
                    handle: profile.handle
                ))
            }
            return .chooseWorkspace(options)
        }

        let workspace: BrandSignupIdentity?
        if let selectedWorkspaceID {
            workspace = identities.brands.first { $0.workspaceID == selectedWorkspaceID }
        } else {
            workspace = identities.brands.first
        }
        guard let workspace else {
            throw WorkspaceLoadFailure(
                stage: .brandState,
                underlyingError: OnboardingResumeError.workspaceUnavailable
            )
        }

        let profile = try await withWorkspaceLoadStage(.brandProfile) {
            try await profileState(profileID: workspace.profileID, expectedOwnerID: identities.ownerUserID)
        }
        if profile.published_at != nil {
            return .ready(
                workspaceID: workspace.workspaceID,
                profileID: workspace.profileID,
                brandName: profile.display_name
            )
        }
        let canFinishSetup = try await withWorkspaceLoadStage(.brandState) {
            try await IdentityService.canFinishBrandWorkspaceSetup(
                workspaceID: workspace.workspaceID, profileID: workspace.profileID,
                expectedOwnerID: identities.ownerUserID
            )
        }
        guard canFinishSetup else {
            return .awaitingOwner(workspaceID: workspace.workspaceID, brandName: profile.display_name)
        }
        let draft = try await withWorkspaceLoadStage(.brandDraft) {
            try await OnboardingDraftService.loadBrand(
                profileID: workspace.profileID, expectedOwnerID: identities.ownerUserID
            )
        }
        return .draft(
            ownerUserID: identities.ownerUserID,
            workspaceID: workspace.workspaceID,
            profileID: workspace.profileID,
            brandName: profile.display_name,
            screen: draft?.current_screen ?? "BR-ONB-001",
            draft: draft
        )
    }

    private static func profileState(
        profileID: UUID, expectedOwnerID: UUID
    ) async throws -> ProfilePublication {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID, !session.accessToken.isEmpty else {
            throw OnboardingResumeError.inconsistentState
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let profile: ProfilePublication = try await requestClient
            .from("profiles")
            .select("id, published_at, display_name, handle")
            .eq("id", value: profileID.uuidString)
            .single()
            .execute()
            .value
        guard let activeSession = try? await authClient.auth.session,
              activeSession.user.id == expectedOwnerID else {
            throw OnboardingResumeError.inconsistentState
        }
        guard profile.id == profileID else {
            throw OnboardingResumeError.profileUnavailable
        }
        return profile
    }
}
