import Foundation

@main
enum DealPaymentStatusRefreshPolicyTests {
    static func main() {
        precondition(
            DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: false,
                hasVerifiedOwner: false
            ) == .ignoreStaleRequest,
            "A stale auth failure must not overwrite the active payment screen."
        )
        precondition(
            DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: true,
                hasVerifiedOwner: false
            ) == .clearPrivateDataAndShowRetry,
            "An auth lookup failure must clear private payment data and expose retry."
        )
        precondition(
            DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: true,
                hasVerifiedOwner: true
            ) == .retainVerifiedOwnerData,
            "A later fetch failure may keep data only after this request verified its owner."
        )
        precondition(
            DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: true, hasVerifiedOwner: true, errorCode: "42501"
            ) == .clearPrivateDataAndShowAccessUnavailable,
            "The same signed-in owner must lose cached payment data when the server denies budget access."
        )
        precondition(
            DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: true, hasVerifiedOwner: true, errorCode: "28000"
            ) == .clearPrivateDataAndShowRetry,
            "A denied session must clear payment data even when the last owner is known."
        )
        precondition(
            DealPaymentAuthContextPolicy.refreshFailureDisposition(
                isCurrentRequest: false, hasVerifiedOwner: true, errorCode: "42501"
            ) == .ignoreStaleRequest,
            "A denial from a superseded account or deal must not clear the active screen."
        )

        print("Deal payment refresh failure policy tests passed.")
    }
}
