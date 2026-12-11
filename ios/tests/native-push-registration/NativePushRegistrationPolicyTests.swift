import Foundation
import Darwin

private var checks = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    guard condition() else {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

let owner = UUID()
let otherOwner = UUID()
let stagingConfiguration = APNsDeviceRegistrationConfiguration(
    backendEnvironment: "staging",
    apnsEnvironment: "development",
    bundleID: "com.join-cosign.ios"
)
let validToken = String(repeating: "a", count: 64)

expect(stagingConfiguration?.environment == "development",
       "Staging must use the development APNs environment.")
expect(APNsDeviceRegistrationConfiguration(
    backendEnvironment: "staging",
    apnsEnvironment: "production",
    bundleID: "com.join-cosign.ios"
) == nil, "Staging must reject production APNs configuration.")

expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: false,
    permissionAllowsPush: true,
    token: validToken,
    configuration: stagingConfiguration,
    requestAlreadyMade: false,
    requestInFlight: false
) == .revoke, "A category-only save with push consent off must never register a token.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: nil,
    permissionAllowsPush: true,
    token: validToken,
    configuration: stagingConfiguration,
    requestAlreadyMade: false,
    requestInFlight: false
) == .wait, "Unknown server consent must fail closed without registering.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: true,
    permissionAllowsPush: false,
    token: validToken,
    configuration: stagingConfiguration,
    requestAlreadyMade: false,
    requestInFlight: false
) == .revoke, "Disabled OS permission must revoke rather than register.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: true,
    permissionAllowsPush: true,
    token: nil,
    configuration: nil,
    requestAlreadyMade: false,
    requestInFlight: false
) == .wait, "Missing APNs configuration must not request remote registration.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: true,
    permissionAllowsPush: true,
    token: nil,
    configuration: stagingConfiguration,
    requestAlreadyMade: false,
    requestInFlight: false
) == .requestRemoteRegistration, "Valid consent and configuration may request the APNs token.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: true,
    permissionAllowsPush: true,
    token: nil,
    configuration: stagingConfiguration,
    requestAlreadyMade: true,
    requestInFlight: false
) == .wait, "The current launch must not request the APNs token twice.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: true,
    permissionAllowsPush: true,
    token: nil,
    configuration: stagingConfiguration,
    requestAlreadyMade: false,
    requestInFlight: true
) == .wait, "An in-flight APNs request must not be duplicated.")
expect(NativePushRegistrationPolicy.decision(
    hasPushConsent: true,
    permissionAllowsPush: true,
    token: validToken,
    configuration: stagingConfiguration,
    requestAlreadyMade: false,
    requestInFlight: false
) == .register(token: validToken), "A valid token is registered only after consent checks pass.")

expect(NativePushRegistrationPolicy.mayCommitRegistration(
    expectedOwnerID: owner,
    activeOwnerID: owner
), "A registration may commit for the owner who started it.")
expect(!NativePushRegistrationPolicy.mayCommitRegistration(
    expectedOwnerID: owner,
    activeOwnerID: otherOwner
), "A late registration must not commit after an account switch.")
expect(NativePushRegistrationPolicy.mayHaveServerRegistration(
    ownerID: owner,
    registeredOwnerID: nil,
    registrationAttemptOwnerID: owner
), "An interrupted request must remain revocable for its recorded owner.")
expect(!NativePushRegistrationPolicy.mayHaveServerRegistration(
    ownerID: owner,
    registeredOwnerID: otherOwner,
    registrationAttemptOwnerID: nil
), "A different account's registration must not be revoked as the current owner.")

expect(NativePushRegistrationPolicy.registrationRetryDelayNanoseconds(failureCount: 0) == nil,
       "APNs registration must not retry before a failure.")
expect(NativePushRegistrationPolicy.registrationRetryDelayNanoseconds(failureCount: 1) == 1_000_000_000,
       "The first transient APNs failure uses a short retry delay.")
expect(NativePushRegistrationPolicy.registrationRetryDelayNanoseconds(failureCount: 2) == 4_000_000_000,
       "Repeated APNs failures back off.")
expect(NativePushRegistrationPolicy.registrationRetryDelayNanoseconds(failureCount: 3) == 16_000_000_000,
       "The final automatic APNs retry remains bounded.")
expect(NativePushRegistrationPolicy.registrationRetryDelayNanoseconds(failureCount: 4) == nil,
       "Automatic APNs retries stop after the configured limit.")

var launchState = NativePushRegistrationLaunchState()
expect(launchState.observeOwner(owner), "The first authenticated owner must be observed.")
expect(launchState.beginRemoteRegistrationRequest(), "The first launch may reserve one OS token request.")
expect(!launchState.beginRemoteRegistrationRequest(), "A duplicate token request must be rejected in flight.")
expect(launchState.recordRemoteRegistrationFailure() == 1_000_000_000,
       "A failed token request schedules its first bounded retry.")
expect(!launchState.requestInFlight && !launchState.requestMadeThisLaunch,
       "A failed token request clears its in-flight reservation.")
expect(launchState.recordRemoteRegistrationFailure() == 4_000_000_000,
       "A second failure advances the retry backoff.")
expect(launchState.recordRemoteRegistrationFailure() == 16_000_000_000,
       "A third failure returns the final retry delay.")
expect(launchState.recordRemoteRegistrationFailure() == nil,
       "A fourth failure schedules no more automatic retries.")
expect(launchState.beginRemoteRegistrationRequest(), "A new user-triggered attempt remains available after backoff is exhausted.")
launchState.finishRemoteRegistrationRequest(succeeded: true)
expect(launchState.requestMadeThisLaunch, "Successful token registration is remembered for the launch.")
expect(launchState.registrationFailureCount == 0, "A success resets the retry backoff.")
expect(launchState.observeOwner(otherOwner), "An account switch must reset owner-scoped launch state.")
expect(!launchState.requestMadeThisLaunch && !launchState.requestInFlight,
       "Account switching must clear the prior owner's APNs request state.")
expect(launchState.registrationFailureCount == 0, "An account switch resets the prior owner's retry backoff.")

print("Native push registration policy checks passed (\(checks) assertions).")
