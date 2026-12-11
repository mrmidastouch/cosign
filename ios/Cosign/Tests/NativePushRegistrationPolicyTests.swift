import Foundation

@main
enum NativePushRegistrationPolicyTests {
    static func main() {
        let development = APNsDeviceRegistrationConfiguration(
            backendEnvironment: "development",
            apnsEnvironment: "development",
            bundleID: "com.join-cosign.ios"
        )!
        let staging = APNsDeviceRegistrationConfiguration(
            backendEnvironment: "staging",
            apnsEnvironment: "development",
            bundleID: "com.join-cosign.ios"
        )!
        let production = APNsDeviceRegistrationConfiguration(
            backendEnvironment: "production",
            apnsEnvironment: "production",
            bundleID: "com.join-cosign.ios"
        )!
        precondition(development.environment == "development")
        precondition(staging.environment == "development")
        precondition(production.environment == "production")

        let invalidConfigurations: [(String?, String?, String?)] = [
            (nil, "development", "com.join-cosign.ios"),
            ("development", nil, "com.join-cosign.ios"),
            ("development", "production", "com.join-cosign.ios"),
            ("production", "development", "com.join-cosign.ios"),
            ("unknown", "development", "com.join-cosign.ios"),
            ("development", "development", "bad bundle id"),
            ("development", "development", "")
        ]
        for (backend, apns, bundleID) in invalidConfigurations {
            precondition(APNsDeviceRegistrationConfiguration(
                backendEnvironment: backend,
                apnsEnvironment: apns,
                bundleID: bundleID
            ) == nil, "Unexpectedly accepted APNs configuration: \(backend ?? "nil") / \(apns ?? "nil")")
        }

        let token = String(repeating: "a", count: 64)
        let refreshedToken = String(repeating: "b", count: 64)
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: true,
            permissionAllowsPush: false,
            token: token,
            configuration: development,
            requestAlreadyMade: true,
            requestInFlight: false
        ) == .revoke, "Turning off iOS permission must revoke the server registration.")
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: false,
            permissionAllowsPush: true,
            token: token,
            configuration: development,
            requestAlreadyMade: true,
            requestInFlight: false
        ) == .revoke, "Turning off push consent must revoke the server registration.")
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: false,
            permissionAllowsPush: true,
            token: nil,
            configuration: development,
            requestAlreadyMade: false,
            requestInFlight: false
        ) == .revoke, "No APNs request may begin without explicit server-side category consent.")
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: nil,
            permissionAllowsPush: true,
            token: token,
            configuration: development,
            requestAlreadyMade: true,
            requestInFlight: false
        ) == .wait, "A failed consent read must not register or revoke a device.")

        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: true,
            permissionAllowsPush: true,
            token: refreshedToken,
            configuration: development,
            requestAlreadyMade: true,
            requestInFlight: false
        ) == .register(token: refreshedToken), "A refreshed APNs token must be sent to the backend.")
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: true,
            permissionAllowsPush: true,
            token: nil,
            configuration: nil,
            requestAlreadyMade: false,
            requestInFlight: false
        ) == .wait, "Missing or mismatched environment configuration must fail closed without revoking.")
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: true,
            permissionAllowsPush: true,
            token: nil,
            configuration: development,
            requestAlreadyMade: false,
            requestInFlight: false
        ) == .requestRemoteRegistration)
        precondition(NativePushRegistrationPolicy.decision(
            hasPushConsent: true,
            permissionAllowsPush: true,
            token: nil,
            configuration: development,
            requestAlreadyMade: true,
            requestInFlight: false
        ) == .wait)

        var state = NativePushRegistrationLaunchState()
        let firstOwner = UUID()
        let secondOwner = UUID()
        precondition(NativePushRegistrationPolicy.mayCommitRegistration(
            expectedOwnerID: firstOwner,
            activeOwnerID: firstOwner
        ), "A successful RPC may commit only for the owner it started with.")
        precondition(!NativePushRegistrationPolicy.mayCommitRegistration(
            expectedOwnerID: firstOwner,
            activeOwnerID: secondOwner
        ), "A response from a previous account must not be recorded for the new account.")
        precondition(!NativePushRegistrationPolicy.mayCommitRegistration(
            expectedOwnerID: firstOwner,
            activeOwnerID: nil
        ), "A response must not be committed after sign-out.")
        precondition(NativePushRegistrationPolicy.mayHaveServerRegistration(
            ownerID: firstOwner,
            registeredOwnerID: firstOwner,
            registrationAttemptOwnerID: nil
        ), "A known registration must be revoked before its owner signs out.")
        precondition(NativePushRegistrationPolicy.mayHaveServerRegistration(
            ownerID: firstOwner,
            registeredOwnerID: nil,
            registrationAttemptOwnerID: firstOwner
        ), "An in-flight registration must be revoked if its outcome was interrupted.")
        precondition(!NativePushRegistrationPolicy.mayHaveServerRegistration(
            ownerID: firstOwner,
            registeredOwnerID: nil,
            registrationAttemptOwnerID: nil
        ), "Sign-out should not depend on network access if no registration could exist.")
        precondition(!NativePushRegistrationPolicy.mayHaveServerRegistration(
            ownerID: secondOwner,
            registeredOwnerID: firstOwner,
            registrationAttemptOwnerID: nil
        ), "A user must never revoke another account's registration.")

        precondition(state.observeOwner(firstOwner))
        precondition(state.beginRemoteRegistrationRequest())
        precondition(state.requestMadeThisLaunch)
        precondition(state.observeOwner(secondOwner), "Account switching must reset the APNs request state.")
        precondition(state.authenticatedOwnerID == secondOwner)
        precondition(!state.requestMadeThisLaunch && !state.requestInFlight)
        precondition(state.beginRemoteRegistrationRequest())
        precondition(state.observeOwner(nil), "Sign-out must reset owner-specific request state.")
        precondition(!state.requestMadeThisLaunch && !state.requestInFlight)

        print("Native push registration policy tests passed.")
    }
}
