import Foundation

@main
enum ReferralProgramCachedDashboardRefreshStateTests {
    static func main() {
        precondition(ReferralProgramDashboardLoadFailure.accountChanged.title == "Your account changed.")
        precondition(ReferralProgramDashboardLoadFailure.accountChanged.detail
            == "Sign in again, then reload your referral dashboard.")
        precondition(ReferralProgramDashboardLoadFailure.unavailable.title
            == "Referral dashboard couldn’t load.")
        precondition(ReferralProgramDashboardLoadFailure.unavailable.detail
            == "Check your connection and try again.")

        precondition(ReferralProgramCachedDashboardRefreshState.resolve(
            hasCachedDashboard: false,
            isLoading: true,
            errorMessage: nil
        ) == .none)
        precondition(ReferralProgramCachedDashboardRefreshState.resolve(
            hasCachedDashboard: false,
            isLoading: false,
            errorMessage: "Network unavailable"
        ) == .none)
        precondition(ReferralProgramCachedDashboardRefreshState.resolve(
            hasCachedDashboard: true,
            isLoading: true,
            errorMessage: nil
        ) == .refreshing)
        precondition(ReferralProgramCachedDashboardRefreshState.resolve(
            hasCachedDashboard: true,
            isLoading: false,
            errorMessage: nil
        ) == .none)
        precondition(ReferralProgramCachedDashboardRefreshState.resolve(
            hasCachedDashboard: true,
            isLoading: false,
            errorMessage: "Refresh failed"
        ) == .retryableFailure)

        let stagingURL = ReferralProgramLinkPolicy.signupURL(
            code: "AB12CD34EF",
            siteOrigin: "https://staging.join-cosign.com/"
        )
        precondition(stagingURL?.absoluteString
            == "https://staging.join-cosign.com/auth?mode=signup&ref=AB12CD34EF")
        precondition(ReferralProgramLinkPolicy.signupURL(
            code: "AB12CD34EF", siteOrigin: "https://join-cosign.com"
        )?.host == "join-cosign.com")
        for invalidOrigin in [
            nil,
            "",
            "http://staging.join-cosign.com",
            "https://staging.join-cosign.com/auth",
            "https://user:pass@staging.join-cosign.com",
            "https://staging.join-cosign.com?next=https://join-cosign.com",
            "https://staging.join-cosign.com#signup",
        ] {
            precondition(ReferralProgramLinkPolicy.signupURL(
                code: "AB12CD34EF", siteOrigin: invalidOrigin
            ) == nil)
        }
        precondition(ReferralProgramLinkPolicy.signupURL(
            code: "bad-code", siteOrigin: "https://staging.join-cosign.com"
        ) == nil)

        let owner = UUID()
        let otherOwner = UUID()
        let storageName = "cosign.referral-receipt-test.\(UUID())"
        guard let defaults = UserDefaults(suiteName: storageName) else {
            preconditionFailure("Could not open isolated test defaults.")
        }
        defer { defaults.removePersistentDomain(forName: storageName) }
        let original = UUID()
        defaults.set(original.uuidString, forKey: "cosign.referral.claim.\(owner.uuidString).USD")
        let retained = ReferralClaimRequestStore.retain(ownerID: owner, currency: "USD", defaults: defaults)
        precondition(retained == original)
        let otherRequest = ReferralClaimRequestStore.retain(ownerID: otherOwner, currency: "USD", defaults: defaults)
        let claim = UUID()
        let pending = ReferralClaimRequestStore.pending(ownerID: owner, defaults: defaults)
        precondition(pending == ["USD": original])
        let receipt = ReferralClaimReceipt(request_id: original, claim_id: claim, amount_minor: 500, currency_code: "USD")
        precondition(receipt.matches(pending))
        precondition(!receipt.matches(["USD": otherRequest]))
        precondition(!receipt.matches(["EUR": original]))
        precondition(!ReferralClaimReceipt(
            request_id: original, claim_id: claim, amount_minor: 0, currency_code: "USD"
        ).matches(pending))
        ReferralClaimRequestStore.clear(ownerID: owner, currency: "USD", requestID: UUID(), defaults: defaults)
        precondition(ReferralClaimRequestStore.pending(ownerID: owner, defaults: defaults) == pending)
        ReferralClaimRequestStore.clear(ownerID: owner, currency: "USD", requestID: original, defaults: defaults)
        precondition(ReferralClaimRequestStore.pending(ownerID: owner, defaults: defaults).isEmpty)
        precondition(ReferralClaimRequestStore.pending(ownerID: otherOwner, defaults: defaults) == ["USD": otherRequest])
        print("Referral refresh, environment-safe links, and exact claim receipt checks passed.")
    }
}
