import Foundation

@main
enum RefreshFailurePolicyTests {
    @MainActor static func main() throws {
        let previousOwner = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let currentOwner = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!

        verifyNotificationAvailability()
        precondition(NotificationPreferencesPushPermissionRequestPolicy.mayBeginRequest(isInProgress: false),
                     "The first explicit push permission request may start.")
        precondition(!NotificationPreferencesPushPermissionRequestPolicy.mayBeginRequest(isInProgress: true),
                     "A second tap must not queue another permission request while the first is pending.")

        precondition(NotificationPreferencesLoadRequestPolicy.accepts(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: previousOwner,
            currentOwnerID: previousOwner
        ), "The latest preference read may apply for the owner who started it.")
        precondition(!NotificationPreferencesLoadRequestPolicy.accepts(
            requestGeneration: 3,
            currentGeneration: 4,
            requestOwnerID: previousOwner,
            currentOwnerID: previousOwner
        ), "A delayed preference read must not overwrite a later load.")
        precondition(!NotificationPreferencesLoadRequestPolicy.accepts(
            requestGeneration: 4,
            currentGeneration: 4,
            requestOwnerID: previousOwner,
            currentOwnerID: currentOwner
        ), "A preference response must be rejected after the signed-in owner changes.")

        let firstOperation = UUID()
        let newerOperation = UUID()
        precondition(NotificationPreferencesOperationRequestPolicy.mayFinish(
            requestID: firstOperation, activeRequestID: firstOperation
        ), "Only the active operation may clear its own in-progress state.")
        precondition(!NotificationPreferencesOperationRequestPolicy.mayFinish(
            requestID: firstOperation, activeRequestID: newerOperation
        ), "A stale operation must not clear a newer request's in-progress state.")
        precondition(!NotificationPreferencesOperationRequestPolicy.mayFinish(
            requestID: firstOperation, activeRequestID: nil
        ), "An invalidated operation must not update the current screen state.")

        precondition(NotificationPreferencesRefreshFailureDisposition.resolve(
            expectedOwnerID: previousOwner,
            displayedOwnerID: previousOwner,
            activeSessionOwnerID: previousOwner
        ) == .keepCurrentOwnerAndShowRetry,
        "A same-owner refresh failure should preserve the last saved choices and offer retry.")

        precondition(NotificationPreferencesRefreshFailureDisposition.resolve(
            expectedOwnerID: previousOwner,
            displayedOwnerID: previousOwner,
            activeSessionOwnerID: currentOwner
        ) == .clearPreviousOwner,
        "A failed refresh after account switch must clear the previous account's choices.")

        precondition(NotificationPreferencesRefreshFailureDisposition.resolve(
            expectedOwnerID: previousOwner,
            displayedOwnerID: previousOwner,
            activeSessionOwnerID: nil
        ) == .clearPreviousOwner,
        "A signed-out session must not retain the prior account's notification choices.")

        precondition(NotificationPreferencesRefreshFailureDisposition.resolve(
            expectedOwnerID: previousOwner,
            displayedOwnerID: currentOwner,
            activeSessionOwnerID: currentOwner
        ) == .ignoreStaleFailure,
        "A late failure must not clear or annotate preferences already loaded for another owner.")

        precondition(NotificationPreferencesRefreshFailureDisposition.resolve(
            expectedOwnerID: previousOwner,
            displayedOwnerID: nil,
            activeSessionOwnerID: currentOwner
        ) == .ignoreStaleFailure,
        "A late failure must defer to an auth transition that has already cleared the old state.")

        precondition(NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(
            expectedOwnerID: previousOwner,
            displayedOwnerID: previousOwner,
            activeSessionOwnerID: previousOwner
        ), "A permission result applies while the same account still owns the screen.")
        precondition(!NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(
            expectedOwnerID: previousOwner,
            displayedOwnerID: previousOwner,
            activeSessionOwnerID: currentOwner
        ), "A permission result must not update the next signed-in account's toggle.")
        precondition(!NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(
            expectedOwnerID: previousOwner,
            displayedOwnerID: currentOwner,
            activeSessionOwnerID: currentOwner
        ), "A delayed result must not overwrite preferences loaded for another account.")
        precondition(!NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(
            expectedOwnerID: previousOwner,
            displayedOwnerID: previousOwner,
            activeSessionOwnerID: nil
        ), "A permission result must not apply after sign-out.")

        try saveRecovery(ownerID: previousOwner, otherOwner: currentOwner)
        print("Notification preference owner-context and save recovery checks passed")
    }

    private static func verifyNotificationAvailability() {
        let inboxFlag = "COSIGN_ENABLE_IOS_IN_APP_NOTIFICATIONS"
        let pushFlag = "COSIGN_ENABLE_IOS_PUSH_REGISTRATION"
        let previewInboxFlag = "COSIGN_ENABLE_NOTIFICATIONS_PREVIEW"
        let previewPreferencesFlag = "COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW"

        var production: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_SUPABASE_URL": "https://hecmarjdbxnconcipnxp.supabase.co",
            previewInboxFlag: "YES",
            previewPreferencesFlag: "YES"
        ]
        expectAvailability(production, inbox: false, preferences: false, push: false,
                           "Release Preview flags cannot open the inbox or preferences.")
        production[pushFlag] = "YES"
        expectAvailability(production, inbox: false, preferences: false, push: false,
                           "Push opt-in alone cannot open any Release notification route.")
        production[inboxFlag] = "YES"
        production[previewInboxFlag] = "NO"
        production[previewPreferencesFlag] = "NO"
        production.removeValue(forKey: pushFlag)
        expectAvailability(production, inbox: true, preferences: true, push: false,
                           "The Release inbox must expose preferences with push absent by default.")
        production[pushFlag] = "NO"
        expectAvailability(production, inbox: true, preferences: true, push: false,
                           "Explicitly disabling push must leave the Release inbox and preferences open.")
        production[pushFlag] = true
        expectAvailability(production, inbox: true, preferences: true, push: false,
                           "The Release push opt-in must be the exact YES string.")
        production[pushFlag] = "YES"
        for host in ["hecmarjdbxnconcipnxp.supabase.co", "auth.join-cosign.com"] {
            production["COSIGN_SUPABASE_URL"] = "https://\(host)"
            expectAvailability(production, inbox: true, preferences: true, push: true,
                               "Both Release opt-ins should work on the approved Production host \(host).")
        }
        expectAvailability(production, backendConfigured: false, inbox: false, preferences: false, push: false,
                           "Release notification surfaces must all require the configured backend.")
        for invalidOrigin in [
            "https://auth.join-cosign.com.example.test",
            "https://auth-staging.join-cosign.com",
            "http://auth.join-cosign.com",
            "https://auth.join-cosign.com/unexpected"
        ] {
            var invalid = production
            invalid["COSIGN_SUPABASE_URL"] = invalidOrigin
            expectAvailability(invalid, inbox: false, preferences: false, push: false,
                               "Release notification surfaces must reject \(invalidOrigin).")
        }
        production["COSIGN_ENABLE_IOS_WORKSPACES"] = "NO"
        expectAvailability(production, inbox: false, preferences: false, push: false,
                           "Release inbox and push opt-ins must not bypass the workspace gate.")

        for environment in ["staging", "development"] {
            var preview: [String: Any] = [
                "COSIGN_BACKEND_ENVIRONMENT": environment,
                "COSIGN_SUPABASE_URL": "https://uezrfdruqotvwzlzglqi.supabase.co",
                inboxFlag: "YES",
                pushFlag: "NO"
            ]
            expectAvailability(preview, inbox: false, preferences: false, push: true,
                               "\(environment) should preserve local push behavior without using Release inbox settings.")
            preview[previewInboxFlag] = "YES"
            expectAvailability(preview, inbox: true, preferences: false, push: true,
                               "\(environment) still requires its separate preferences Preview flag.")
            preview[previewPreferencesFlag] = "YES"
            expectAvailability(preview, inbox: true, preferences: true, push: true,
                               "\(environment) can open the existing Preview preference route.")
            preview[previewInboxFlag] = "NO"
            expectAvailability(preview, inbox: false, preferences: false, push: true,
                               "The \(environment) preference switch cannot bypass the Preview inbox flag.")
        }
        expectAvailability([inboxFlag: "YES", pushFlag: "YES"], inbox: false, preferences: false, push: false,
                           "Notification surfaces stay closed in an unknown backend environment.")
        print("Release and Preview notification availability checks passed")
    }

    private static func expectAvailability(
        _ info: [String: Any], backendConfigured: Bool = true,
        inbox: Bool, preferences: Bool, push: Bool, _ message: String
    ) {
        precondition(NativeInAppNotifications.isEnabled(info: info, backendConfigured: backendConfigured) == inbox, message)
        precondition(NativeNotificationPreferences.isEnabled(info: info, backendConfigured: backendConfigured) == preferences, message)
        precondition(NativePushRegistrationAvailability.isEnabled(info: info, backendConfigured: backendConfigured) == push, message)
    }

    @MainActor private static func saveRecovery(ownerID: UUID, otherOwner: UUID) throws {
        precondition(NotificationPreferenceSaveMode.select(
            combinedAvailable: true, pushChanged: true, emailChanged: true
        ) == .combined)
        precondition(NotificationPreferenceSaveMode.select(
            combinedAvailable: false, pushChanged: true, emailChanged: true
        ) == nil)
        precondition(NotificationPreferenceSaveMode.select(
            combinedAvailable: false, pushChanged: false, emailChanged: true
        ) == .legacyEmail)
        precondition(NotificationPreferenceSaveMode.select(
            combinedAvailable: false, pushChanged: true, emailChanged: false
        ) == .legacyPush)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = NotificationPreferenceSaveAttemptStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let attempt = NotificationPreferenceSaveAttempt(
            ownerID: ownerID, role: "creator", requestID: UUID(), mode: .combined, expectedVersion: 1,
            pushEnabled: true, emailEnabled: true, categories: ["deals": true]
        )
        try store.save(attempt)
        let reopened = NotificationPreferenceSaveAttemptStore(directory: directory)
        let retry = try reopened.load(ownerID: ownerID, role: "creator")
        precondition(retry == attempt)
        let otherAccountAttempt = try reopened.load(ownerID: otherOwner, role: "creator")
        let otherRoleAttempt = try reopened.load(ownerID: ownerID, role: "brand")
        precondition(otherAccountAttempt == nil && otherRoleAttempt == nil)
        let conflicting = NotificationPreferenceSaveAttempt(
            ownerID: ownerID, role: "creator", requestID: UUID(), mode: .legacyPush, expectedVersion: 2,
            pushEnabled: false, emailEnabled: true, categories: ["deals": false]
        )
        do {
            try reopened.save(conflicting)
            preconditionFailure("Overwrote an uncertain request")
        } catch NotificationPreferenceError.unconfirmed {}
        try reopened.clear(conflicting)
        let stillPending = try store.load(ownerID: ownerID, role: "creator")
        precondition(stillPending == attempt)

        let confirmed = NotificationPreferenceSnapshot(
            push_enabled: true, email_enabled: true, category_preferences: ["deals": true],
            version: 2, updated_at: "2026-11-25T12:00:00Z"
        )
        let newer = NotificationPreferenceSnapshot(
            push_enabled: false, email_enabled: true, category_preferences: ["deals": false],
            version: 3, updated_at: "2026-11-25T13:00:00Z"
        )
        let conflict = NotificationPreferenceSnapshot(
            push_enabled: false, email_enabled: true, category_preferences: ["deals": true],
            version: 2, updated_at: "2026-11-25T12:00:00Z"
        )
        precondition(attempt.acceptsReadback(confirmed, confirmedVersion: 2))
        precondition(attempt.acceptsReadback(newer, confirmedVersion: 2))
        precondition(!attempt.acceptsReadback(conflict, confirmedVersion: 2))
        precondition(!attempt.acceptsReadback(confirmed, confirmedVersion: 3))
        try reopened.clear(attempt)
        let cleared = try store.load(ownerID: ownerID, role: "creator")
        precondition(cleared == nil)
    }
}
