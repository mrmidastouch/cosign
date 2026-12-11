import Foundation

enum NativeApplicationBadgePolicy {
    /// A disabled iOS badge permission clears the system badge; invalid server
    /// values are rejected so a malformed count cannot erase a known value.
    static func displayedCount(unreadCount: Int, badgePermissionEnabled: Bool) -> Int? {
        guard unreadCount >= 0 else { return nil }
        return badgePermissionEnabled ? unreadCount : 0
    }
}

struct APNsDeviceRegistrationConfiguration: Equatable {
    let environment: String
    let bundleID: String

    init?(backendEnvironment: String?, apnsEnvironment: String?, bundleID: String?) {
        guard let backendEnvironment, let apnsEnvironment, let bundleID,
              ["development", "staging", "production"].contains(backendEnvironment),
              ["development", "production"].contains(apnsEnvironment),
              !bundleID.isEmpty,
              bundleID.range(
                of: #"^[A-Za-z0-9][A-Za-z0-9.-]{0,254}$"#,
                options: .regularExpression
              ) != nil else { return nil }

        let expectedAPNsEnvironment = backendEnvironment == "production"
            ? "production" : "development"
        guard apnsEnvironment == expectedAPNsEnvironment else { return nil }
        environment = apnsEnvironment
        self.bundleID = bundleID
    }
}

enum NativePushRegistrationDecision: Equatable {
    case revoke
    case requestRemoteRegistration
    case register(token: String)
    case wait
}

enum NativePushRegistrationPolicy {
    /// Short, bounded retries recover transient APNs registration failures
    /// without repeatedly asking iOS for a token in a tight loop.
    static func registrationRetryDelayNanoseconds(failureCount: Int) -> UInt64? {
        switch failureCount {
        case 1: 1_000_000_000
        case 2: 4_000_000_000
        case 3: 16_000_000_000
        default: nil
        }
    }

    static func mayCommitRegistration(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        activeOwnerID == expectedOwnerID
    }

    static func mayHaveServerRegistration(
        ownerID: UUID,
        registeredOwnerID: UUID?,
        registrationAttemptOwnerID: UUID?
    ) -> Bool {
        registeredOwnerID == ownerID || registrationAttemptOwnerID == ownerID
    }

    static func decision(
        hasPushConsent: Bool?,
        permissionAllowsPush: Bool,
        token: String?,
        configuration: APNsDeviceRegistrationConfiguration?,
        requestAlreadyMade: Bool,
        requestInFlight: Bool
    ) -> NativePushRegistrationDecision {
        guard let hasPushConsent else { return .wait }
        guard hasPushConsent, permissionAllowsPush else {
            return .revoke
        }
        guard configuration != nil else { return .wait }
        if let token {
            return .register(token: token)
        }
        guard !requestAlreadyMade, !requestInFlight else { return .wait }
        return .requestRemoteRegistration
    }
}

struct NativePushRegistrationLaunchState: Equatable {
    private(set) var authenticatedOwnerID: UUID?
    private(set) var requestInFlight = false
    private(set) var requestMadeThisLaunch = false
    private(set) var registrationFailureCount = 0

    @discardableResult
    mutating func observeOwner(_ ownerID: UUID?) -> Bool {
        guard authenticatedOwnerID != ownerID else { return false }
        authenticatedOwnerID = ownerID
        requestInFlight = false
        requestMadeThisLaunch = false
        registrationFailureCount = 0
        return true
    }

    @discardableResult
    mutating func beginRemoteRegistrationRequest() -> Bool {
        guard !requestMadeThisLaunch, !requestInFlight else { return false }
        requestInFlight = true
        requestMadeThisLaunch = true
        return true
    }

    mutating func finishRemoteRegistrationRequest(succeeded: Bool) {
        requestInFlight = false
        requestMadeThisLaunch = succeeded
        if succeeded { registrationFailureCount = 0 }
    }

    mutating func recordRemoteRegistrationFailure() -> UInt64? {
        finishRemoteRegistrationRequest(succeeded: false)
        registrationFailureCount += 1
        return NativePushRegistrationPolicy.registrationRetryDelayNanoseconds(
            failureCount: registrationFailureCount
        )
    }

    mutating func resetRegistrationRetryBackoff() {
        registrationFailureCount = 0
    }

    mutating func resetRemoteRegistrationRequest() {
        requestInFlight = false
        requestMadeThisLaunch = false
    }
}
