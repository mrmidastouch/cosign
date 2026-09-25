import Foundation
import Supabase

enum OnboardingResumeError: Error {
    case profileUnavailable
    case workspaceUnavailable
    case inconsistentState
}

enum CreatorOnboardingResume {
    case identityRequired
    case draft(profileID: UUID, screen: String, draft: CreatorOnboardingDraft?)
    case ready(profileID: UUID)
}

enum BrandOnboardingResume {
    case identityRequired
    case chooseWorkspace([BrandSignupIdentity])
    case draft(workspaceID: UUID, profileID: UUID, screen: String, draft: BrandOnboardingDraft?)
    case ready(workspaceID: UUID, profileID: UUID)
}

private struct ProfilePublication: Decodable {
    let id: UUID
    let published_at: String?
}

enum OnboardingResumeService {
    static func creator() async throws -> CreatorOnboardingResume {
        let identities = try await IdentityService.loadOwnedSignupIdentities()
        guard let creator = identities.creator else { return .identityRequired }

        let published = try await profilePublished(profileID: creator.profileID)
        switch creator.onboardingState {
        case "complete":
            guard published else { throw OnboardingResumeError.inconsistentState }
            return .ready(profileID: creator.profileID)
        case "in_progress":
            guard !published else { throw OnboardingResumeError.inconsistentState }
            let draft = try await OnboardingDraftService.loadCreator(profileID: creator.profileID)
            return .draft(
                profileID: creator.profileID,
                screen: draft?.current_screen ?? "CON-ONB-001",
                draft: draft
            )
        default:
            throw OnboardingResumeError.inconsistentState
        }
    }

    static func brand(selectedWorkspaceID: UUID? = nil) async throws -> BrandOnboardingResume {
        let identities = try await IdentityService.loadOwnedSignupIdentities()
        guard !identities.brands.isEmpty else { return .identityRequired }
        if selectedWorkspaceID == nil && identities.brands.count > 1 {
            return .chooseWorkspace(identities.brands)
        }

        let workspace: BrandSignupIdentity?
        if let selectedWorkspaceID {
            workspace = identities.brands.first { $0.workspaceID == selectedWorkspaceID }
        } else {
            workspace = identities.brands.first
        }
        guard let workspace else { throw OnboardingResumeError.workspaceUnavailable }

        if try await profilePublished(profileID: workspace.profileID) {
            return .ready(workspaceID: workspace.workspaceID, profileID: workspace.profileID)
        }
        let draft = try await OnboardingDraftService.loadBrand(profileID: workspace.profileID)
        return .draft(
            workspaceID: workspace.workspaceID,
            profileID: workspace.profileID,
            screen: draft?.current_screen ?? "BR-ONB-001",
            draft: draft
        )
    }

    private static func profilePublished(profileID: UUID) async throws -> Bool {
        let profile: ProfilePublication = try await CosignBackend.client
            .from("profiles")
            .select("id, published_at")
            .eq("id", value: profileID.uuidString)
            .single()
            .execute()
            .value
        guard profile.id == profileID else { throw OnboardingResumeError.profileUnavailable }
        return profile.published_at != nil
    }
}
