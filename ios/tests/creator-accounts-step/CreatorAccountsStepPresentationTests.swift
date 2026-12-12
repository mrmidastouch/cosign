import Foundation

@main
enum CreatorAccountsStepPresentationTests {
    static func main() {
        let connectedWithoutVerification = connection(.healthy, ownership: nil)
        precondition(CreatorAccountsStepPresentation.connectionStatus(connectedWithoutVerification.state)
                     == "Connected and synced")
        precondition(CreatorAccountsStepPresentation.ownershipStatus(connectedWithoutVerification)
                     == "Not verified")
        precondition(!CreatorAccountsStepPresentation.hasEligibleConnection([connectedWithoutVerification]))
        precondition(CreatorAccountsStepPresentation.eligibleConnectionCount([connectedWithoutVerification]) == 0)
        precondition(CreatorAccountsStepPresentation.setupGuidance([connectedWithoutVerification])
                     == "The account needs provider-verified ownership before it can appear on your profile or be selected for a campaign.")
        precondition(CreatorAccountsStepPresentation.accountAccessibilityLabel(
            platform: "Instagram", connection: connectedWithoutVerification
        ) == "Instagram, @creator, connection Connected and synced, ownership Not verified")
        let missingHandle = connection(.connected, ownership: nil, handle: " \n")
        precondition(CreatorAccountsStepPresentation.displayAccountName(missingHandle)
                     == "Account handle unavailable")

        let malformedVerification = connection(.healthy, ownership: "not-a-date")
        precondition(CreatorAccountsStepPresentation.ownershipStatus(malformedVerification) == "Not verified")
        precondition(!CreatorAccountsStepPresentation.isOwnershipVerified(malformedVerification))
        precondition(!CreatorAccountsStepPresentation.hasEligibleConnection([malformedVerification]))
        precondition(CreatorAccountsStepPresentation.eligibleConnectionCount([malformedVerification]) == 0,
                     "A malformed non-empty timestamp must not unlock Creator setup completion.")

        let futureOwnership = connection(.healthy, ownership: "2999-10-17T10:15:30Z")
        precondition(!CreatorAccountsStepPresentation.isOwnershipVerified(futureOwnership))
        precondition(!CreatorAccountsStepPresentation.hasEligibleConnection([futureOwnership]))
        precondition(CreatorAccountsStepPresentation.eligibleConnectionCount([futureOwnership]) == 0,
                     "A future verification timestamp must not unlock Creator setup completion.")
        precondition(CreatorAccountsStepPresentation.setupGuidance([futureOwnership])
                     == "The account needs provider-verified ownership before it can appear on your profile or be selected for a campaign.")

        let disconnectedWithVerification = connection(
            .disconnected, ownership: "2026-10-17T10:15:30Z"
        )
        precondition(CreatorAccountsStepPresentation.connectionStatus(disconnectedWithVerification.state)
                     == "Disconnected")
        precondition(CreatorAccountsStepPresentation.ownershipStatus(disconnectedWithVerification)
                     == "Verified")
        precondition(!CreatorAccountsStepPresentation.hasEligibleConnection([disconnectedWithVerification]))
        precondition(CreatorAccountsStepPresentation.eligibleConnectionCount([disconnectedWithVerification]) == 0)

        let verifiedAndActive = connection(.permissionLimited, ownership: "2026-10-17T10:15:30Z")
        precondition(CreatorAccountsStepPresentation.connectionStatus(verifiedAndActive.state)
                     == "Limited provider permissions")
        precondition(CreatorAccountsStepPresentation.ownershipStatus(verifiedAndActive) == "Verified")
        precondition(CreatorAccountsStepPresentation.hasEligibleConnection([verifiedAndActive]))
        precondition(CreatorAccountsStepPresentation.eligibleConnectionCount([verifiedAndActive]) == 1)
        precondition(CreatorAccountsStepPresentation.setupGuidance([verifiedAndActive]) == nil)

        for blocked: CosignSocialConnectionState in [
            .authorizationPending, .disconnected, .revoked, .providerUnavailable,
        ] {
            let account = connection(blocked, ownership: "2026-10-17T10:15:30Z")
            precondition(!CreatorAccountsStepPresentation.hasEligibleConnection([account]))
        }

        let guidance = CreatorAccountsStepPresentation.setupGuidance([])
        precondition(guidance == "You can connect a social account now or later in Profile → Social accounts before applying to campaigns or withdrawing.")

        let tiktokPrimary = connection(.connected, ownership: nil, platform: .tiktok)
        let tiktokSecondary = connection(.authorizationPending, ownership: nil, platform: .tiktok)
        let youtubeOnly = connection(.healthy, ownership: nil, platform: .youtube)
        precondition(CreatorAccountsStepPresentation.onboardingAccountLimitPerPlatform == 2)
        precondition(CreatorAccountsStepPresentation.onboardingAccountCount(
            for: .tiktok, connections: [tiktokPrimary, tiktokSecondary, youtubeOnly]
        ) == 2, "Connected and pending accounts count toward the onboarding limit for their own platform.")
        precondition(!CreatorAccountsStepPresentation.canAddOnboardingAccount(
            for: .tiktok, connections: [tiktokPrimary, tiktokSecondary, youtubeOnly]
        ), "A third TikTok account should be added from Profile after onboarding.")
        precondition(CreatorAccountsStepPresentation.canAddOnboardingAccount(
            for: .instagram, connections: [tiktokPrimary, tiktokSecondary, youtubeOnly]
        ), "Another platform must keep its own two onboarding slots.")
        let disconnectedTikTok = connection(.disconnected, ownership: nil, platform: .tiktok)
        precondition(CreatorAccountsStepPresentation.canAddOnboardingAccount(
            for: .tiktok, connections: [disconnectedTikTok]
        ), "A disconnected provider record must not consume an active onboarding slot.")
        precondition(CreatorAccountsStepPresentation.onboardingAccountLimitMessage(for: "TikTok")
                     == "You’ve connected 2 TikTok accounts. You can add more from Profile after setup.")
        precondition(CreatorAccountsStepPresentation.onboardingAccountLimitAccessibilityLabel(for: "YouTube")
                     == "Two YouTube accounts connected during setup. More can be added from Profile after setup.")

        let onboardingOwnerID = UUID()
        let otherOwnerID = UUID()
        let onboardingAccount = connection(
            .connected, ownership: nil, platform: .instagram, creatorID: onboardingOwnerID
        )
        let foreignAccount = connection(
            .healthy, ownership: "2026-10-17T10:15:30Z", platform: .youtube,
            creatorID: otherOwnerID
        )
        let scopedAccounts = CreatorAccountsStepPresentation.connectionsOwnedBy(
            onboardingOwnerID, from: [onboardingAccount, foreignAccount]
        )
        precondition(scopedAccounts.map(\.creator_user_id) == [onboardingOwnerID],
                     "A Creator onboarding screen must exclude social accounts belonging to another signed-in user.")
        precondition(CreatorAccountsStepPresentation.onboardingAccountCount(
            for: .youtube, connections: scopedAccounts
        ) == 0, "Another owner's accounts must not consume this Creator's onboarding slots.")

        let pendingAuthorization = connection(.authorizationPending, ownership: nil)
        precondition(CreatorAccountsStepPresentation.setupGuidance([pendingAuthorization])
                     == "This account is waiting on provider authorization. Social account linking isn’t available yet.")

        let unavailableProvider = connection(.providerUnavailable, ownership: nil)
        precondition(CreatorAccountsStepPresentation.accountAccessibilityLabel(
            platform: "Instagram", connection: unavailableProvider
        ) == "Instagram, @creator, connection Provider unavailable, ownership Not verified")
        precondition(CreatorAccountsStepPresentation.setupGuidance([unavailableProvider])
                     == "This social provider is unavailable right now, so the account can’t be used on your profile or for applications.")

        let revokedAccount = connection(.revoked, ownership: "2026-10-17T10:15:30Z")
        precondition(CreatorAccountsStepPresentation.setupGuidance([revokedAccount])
                     == "Reconnect with the provider below before using this account on your profile or for applications.")

        precondition(CreatorAccountsStepPresentation.shouldStartConnectionRefresh(
            isRefreshing: false, isBusy: false
        ), "An ordinary account-status refresh should start when the view is idle.")
        precondition(!CreatorAccountsStepPresentation.shouldStartConnectionRefresh(
            isRefreshing: true, isBusy: false
        ), "Duplicate manual refreshes should stay suppressed.")
        precondition(CreatorAccountsStepPresentation.shouldStartConnectionRefresh(
            isRefreshing: true, isBusy: false, afterSuccessfulConnection: true
        ), "A successful YouTube OAuth must supersede a stale in-flight status read.")
        precondition(CreatorAccountsStepPresentation.shouldStartConnectionRefresh(
            isRefreshing: false, isBusy: true, afterSuccessfulConnection: true
        ), "A successful YouTube OAuth must still refresh status during another onboarding operation.")

        print("Creator account onboarding presentation tests passed.")
    }

    private static func connection(
        _ state: CosignSocialConnectionState,
        ownership: String?,
        handle: String? = "@creator",
        platform: CosignSocialPlatform = .instagram,
        creatorID: UUID? = nil
    ) -> CreatorSocialConnection {
        CreatorSocialConnection(
            id: UUID(), creator_user_id: creatorID ?? UUID(), platform: platform,
            display_handle: handle, provider_display_name: nil, state: state,
            ownership_verified_at: ownership, last_synced_at: nil
        )
    }
}
