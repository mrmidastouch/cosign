import Foundation

@main
enum CreatorStripeConnectReturnTests {
    static func main() {
        checkBuildModes()
        let handoff = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherHandoff = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let owner = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let otherOwner = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!

        let exact = "com.join-cosign.ios://stripe-payout/setup-return?handoff_id=\(handoff.uuidString)"
        precondition(CreatorStripeConnectReturn.handoffID(from: URL(string: exact)!) == handoff)

        let rejected = [
            "com.join-cosign.ios://wrong-host/setup-return?handoff_id=\(handoff)",
            "com.join-cosign.ios://stripe-payout/wrong-path?handoff_id=\(handoff)",
            "com.join-cosign.ios://stripe-payout/setup-return/extra?handoff_id=\(handoff)",
            "com.join-cosign.ios://stripe-payout:443/setup-return?handoff_id=\(handoff)",
            "com.join-cosign.ios://user@stripe-payout/setup-return?handoff_id=\(handoff)",
            "com.join-cosign.ios://user:secret@stripe-payout/setup-return?handoff_id=\(handoff)",
            "com.join-cosign.ios://stripe-payout/setup-return?handoff_id=\(handoff)#fragment",
            "com.join-cosign.ios://stripe-payout/setup-return?handoff_id=\(handoff)#",
            "com.join-cosign.ios://stripe-payout/setup-return?handoff_id=\(handoff)&extra=1",
            "com.join-cosign.ios://stripe-payout/setup-return?handoff_id=\(handoff)&handoff_id=\(handoff)",
            "com.join-cosign.ios://stripe-payout/setup-return?token=secret",
            "com.join-cosign.ios://stripe-payout/setup-return?handoff_id=not-a-uuid",
            "https://stripe-payout/setup-return?handoff_id=\(handoff)",
        ]
        for value in rejected {
            precondition(CreatorStripeConnectReturn.handoffID(from: URL(string: value)!) == nil,
                         "A callback URL outside the exact handoff shape must be ignored: \(value)")
        }

        precondition(CreatorStripeConnectReturn.matches(
            handoffID: handoff, activeHandoffID: handoff,
            handoffOwnerID: owner, activeOwnerID: owner
        ), "Only the active page's exact ID for the same signed-in owner may close it.")
        precondition(!CreatorStripeConnectReturn.matches(
            handoffID: otherHandoff, activeHandoffID: handoff,
            handoffOwnerID: owner, activeOwnerID: owner
        ), "An old or unrelated handoff must not close the active page.")
        precondition(!CreatorStripeConnectReturn.matches(
            handoffID: handoff, activeHandoffID: nil,
            handoffOwnerID: owner, activeOwnerID: owner
        ), "A page without a server handoff ID remains manually dismissible only.")
        precondition(!CreatorStripeConnectReturn.matches(
            handoffID: handoff, activeHandoffID: handoff,
            handoffOwnerID: owner, activeOwnerID: otherOwner
        ), "A callback cannot cross account changes.")
        precondition(!CreatorStripeConnectReturn.matches(
            handoffID: handoff, activeHandoffID: handoff,
            handoffOwnerID: owner, activeOwnerID: nil
        ), "A signed-out account cannot consume a pending return.")

        print("Creator Stripe handoff return policy checks passed.")
    }

    private static func checkBuildModes() {
        let stage: [String: Any] = [
            "CFBundleIdentifier": "com.join-cosign.ios",
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_SUPABASE_URL": "https://uezrfdruqotvwzlzglqi.supabase.co",
            "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": "YES",
        ]
        var live: [String: Any] = [
            "CFBundleIdentifier": "com.join-cosign.ios",
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://hecmarjdbxnconcipnxp.supabase.co",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_ENABLE_STRIPE_LIVE_CONNECT": "YES",
        ]
        precondition(CreatorStripeConnectBuildGate.mode(info: stage) == .test)
        precondition(CreatorStripeConnectBuildGate.mode(info: live) == .live)
        precondition(CreatorStripeConnectMode.test.functionName == "stripe-test-connect-onboarding")
        precondition(CreatorStripeConnectMode.live.functionName == "stripe-live-connect-onboarding")
        precondition(CreatorStripeConnectMode.test.acceptsResponseMode(nil))
        precondition(CreatorStripeConnectMode.test.acceptsResponseMode("test"))
        precondition(!CreatorStripeConnectMode.test.acceptsResponseMode("live"))
        precondition(CreatorStripeConnectMode.live.acceptsResponseMode("live"))
        precondition(!CreatorStripeConnectMode.live.acceptsResponseMode("test"))
        precondition(!CreatorStripeConnectMode.live.acceptsResponseMode(nil))

        func overrides(_ info: [String: Any], _ values: [String: Any]) -> [String: Any] {
            info.merging(values) { _, new in new }
        }
        precondition(CreatorStripeConnectBuildGate.mode(info: overrides(stage, [
            "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": "NO", "COSIGN_ENABLE_STRIPE_LIVE_CONNECT": "YES",
        ])) == nil)
        for badSettings: [String: Any] in [
            ["COSIGN_ENABLE_STRIPE_LIVE_CONNECT": "NO", "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": "YES"],
            ["COSIGN_ENABLE_IOS_WORKSPACES": "NO"],
            ["COSIGN_SUPABASE_URL": "https://uezrfdruqotvwzlzglqi.supabase.co"],
            ["COSIGN_SUPABASE_URL": "https://auth.join-cosign.com:8443"],
            ["COSIGN_SUPABASE_URL": "https://auth.join-cosign.com/other"],
            ["COSIGN_SUPABASE_URL": "https://auth.join-cosign.com.lookalike.test"],
            ["CFBundleIdentifier": "com.join-cosign.ios.widget"],
        ] {
            precondition(CreatorStripeConnectBuildGate.mode(info: overrides(live, badSettings)) == nil)
        }
        live["COSIGN_SUPABASE_URL"] = "https://auth.join-cosign.com/"
        precondition(CreatorStripeConnectBuildGate.mode(info: live) == .live)
        print("Creator Stripe payout setup modes remain bound to their own build and backend.")
    }
}
