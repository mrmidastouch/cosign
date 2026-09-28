import Foundation
import Supabase

enum OnboardingResumeError: Error {
    case profileUnavailable
    case workspaceUnavailable
    case inconsistentState
}

enum CreatorOnboardingResume {
    case identityRequired
    case draft(profileID: UUID, displayName: String, handle: String, screen: String, draft: CreatorOnboardingDraft?)
    case ready(profileID: UUID)
}

enum BrandOnboardingResume {
    case identityRequired
    case chooseWorkspace([BrandWorkspaceOption])
    case draft(workspaceID: UUID, profileID: UUID, brandName: String, screen: String, draft: BrandOnboardingDraft?)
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
    static func creator() async throws -> CreatorOnboardingResume {
        let identities = try await IdentityService.loadAccountSignupIdentities()
        guard identities.role == .creator else { throw OnboardingResumeError.inconsistentState }
        guard let creator = identities.creator else { return .identityRequired }

        let profile = try await profileState(profileID: creator.profileID)
        let published = profile.published_at != nil
        switch creator.onboardingState {
        case "complete":
            guard published else { throw OnboardingResumeError.inconsistentState }
            return .ready(profileID: creator.profileID)
        case "in_progress":
            guard !published else { throw OnboardingResumeError.inconsistentState }
            let draft = try await OnboardingDraftService.loadCreator(profileID: creator.profileID)
            return .draft(
                profileID: creator.profileID,
                displayName: profile.display_name,
                handle: profile.handle,
                screen: draft?.current_screen ?? "CON-ONB-001",
                draft: draft
            )
        default:
            throw OnboardingResumeError.inconsistentState
        }
    }

    static func brand(selectedWorkspaceID: UUID? = nil) async throws -> BrandOnboardingResume {
        let identities = try await IdentityService.loadAccountSignupIdentities()
        guard identities.role == .brand else { throw OnboardingResumeError.inconsistentState }
        guard !identities.brands.isEmpty else { return .identityRequired }
        if selectedWorkspaceID == nil && identities.brands.count > 1 {
            var options: [BrandWorkspaceOption] = []
            for brand in identities.brands {
                let profile = try await profileState(profileID: brand.profileID)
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
        guard let workspace else { throw OnboardingResumeError.workspaceUnavailable }

        let profile = try await profileState(profileID: workspace.profileID)
        if profile.published_at != nil {
            return .ready(
                workspaceID: workspace.workspaceID,
                profileID: workspace.profileID,
                brandName: profile.display_name
            )
        }
        let draft = try await OnboardingDraftService.loadBrand(profileID: workspace.profileID)
        return .draft(
            workspaceID: workspace.workspaceID,
            profileID: workspace.profileID,
            brandName: profile.display_name,
            screen: draft?.current_screen ?? "BR-ONB-001",
            draft: draft
        )
    }

    private static func profileState(profileID: UUID) async throws -> ProfilePublication {
        let profile: ProfilePublication = try await CosignBackend.client
            .from("profiles")
            .select("id, published_at, display_name, handle")
            .eq("id", value: profileID.uuidString)
            .single()
            .execute()
            .value
        guard profile.id == profileID else { throw OnboardingResumeError.profileUnavailable }
        return profile
    }
}
