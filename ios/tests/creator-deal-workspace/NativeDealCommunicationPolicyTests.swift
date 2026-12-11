import Foundation

@main
private struct NativeDealCommunicationPolicyTests {
    static func main() {
        let allowedURLs = [
            "https://auth.join-cosign.com",
            "https://hecmarjdbxnconcipnxp.supabase.co",
        ]
        let cases: [(NativeDealCommunication.Surface, String, NativeCampaignMarketplace.Surface)] = [
            (.creatorConversation, "COSIGN_ENABLE_DEAL_CHAT_PREVIEW", .creatorDealBrief),
            (.creatorRoom, "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW", .creatorDealBrief),
            (.brandInbox, "COSIGN_ENABLE_BRAND_INBOX_PREVIEW", .brandCampaigns),
            (.brandRoom, "COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW", .brandCampaigns),
        ]

        precondition(NativeDealCommunication.releaseFlag == "COSIGN_ENABLE_IOS_DEAL_COMMUNICATION")
        for (surface, previewFlag, marketplaceSurface) in cases {
            precondition(surface.previewFlag == previewFlag, "Each communication surface needs its own Preview gate.")
            precondition(surface.marketplaceSurface == marketplaceSurface,
                         "Release conversation access must retain its related marketplace prerequisite.")

            for url in allowedURLs {
                var info = releaseInfo(url)
                info[NativeDealCommunication.releaseFlag] = "YES"
                precondition(NativeDealCommunication.isEnabled(surface, info: info, backendConfigured: true),
                             "The exact Release opt-ins and validated host should enable \(surface).")
            }

            for (changedKey, value) in [
                (NativeDealCommunication.releaseFlag, "NO"),
                (NativeCampaignMarketplace.releaseFlag, "NO"),
                (NativeWorkspaceAvailability.releaseFlag, "NO"),
            ] {
                var info = releaseInfo(allowedURLs[0])
                info[changedKey] = value
                precondition(!NativeDealCommunication.isEnabled(surface, info: info, backendConfigured: true),
                             "\(surface) must remain closed without \(changedKey)=YES.")
            }

            var booleanReleaseOptIn = releaseInfo(allowedURLs[0])
            booleanReleaseOptIn[NativeDealCommunication.releaseFlag] = true
            precondition(!NativeDealCommunication.isEnabled(surface, info: booleanReleaseOptIn, backendConfigured: true),
                         "Release opt-in must be exactly the YES string for \(surface).")
            precondition(!NativeDealCommunication.isEnabled(
                surface, info: releaseInfo(allowedURLs[0]), backendConfigured: false
            ), "Incomplete Production backend configuration must keep \(surface) closed.")

            for invalidURL in [
                "http://auth.join-cosign.com",
                "https://auth.join-cosign.com.attacker.example",
                "https://auth.join-cosign.com.attacker.example/auth.join-cosign.com",
                "https://auth.join-cosign.com:443",
                "https://auth.join-cosign.com/api",
                "https://user@auth.join-cosign.com",
            ] {
                var info = releaseInfo(invalidURL)
                info[NativeDealCommunication.releaseFlag] = "YES"
                precondition(!NativeDealCommunication.isEnabled(surface, info: info, backendConfigured: true),
                             "Invalid Production host/URL must keep \(surface) closed: \(invalidURL)")
            }

            var staging: [String: Any] = [
                "COSIGN_BACKEND_ENVIRONMENT": "staging",
                NativeDealCommunication.releaseFlag: "NO",
                NativeCampaignMarketplace.releaseFlag: "NO",
                NativeWorkspaceAvailability.releaseFlag: "NO",
            ]
            for candidate in cases { staging[candidate.1] = "NO" }
            staging[previewFlag] = "YES"
            precondition(NativeDealCommunication.isEnabled(surface, info: staging, backendConfigured: false),
                         "Preview \(surface) must be independently enabled by its own flag.")

            staging[previewFlag] = "NO"
            staging[NativeDealCommunication.releaseFlag] = "YES"
            precondition(!NativeDealCommunication.isEnabled(surface, info: staging, backendConfigured: false),
                         "Release opt-in must not bypass a disabled Preview gate for \(surface).")

            staging[previewFlag] = true
            precondition(NativeDealCommunication.isEnabled(surface, info: staging, backendConfigured: false),
                         "Preview should accept its existing YES/Bool configuration forms.")
        }

        var invalidEnvironment = releaseInfo(allowedURLs[0])
        invalidEnvironment[NativeDealCommunication.releaseFlag] = "YES"
        invalidEnvironment["COSIGN_BACKEND_ENVIRONMENT"] = "qa"
        precondition(!NativeDealCommunication.isEnabled(.creatorConversation, info: invalidEnvironment, backendConfigured: true))

        print("Native deal communication Release and independent Preview policy checks passed.")
    }

    private static func releaseInfo(_ url: String) -> [String: Any] {
        [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            NativeWorkspaceAvailability.releaseFlag: "YES",
            NativeCampaignMarketplace.releaseFlag: "YES",
            "COSIGN_SUPABASE_URL": url,
        ]
    }
}
