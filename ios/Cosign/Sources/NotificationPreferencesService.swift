import Foundation
import Supabase

struct NotificationPreferenceSnapshot: Decodable, Equatable {
    let push_enabled: Bool
    let category_preferences: [String: Bool]
    let version: Int
    let updated_at: String?
}

private struct NotificationPreferenceReadParameters: Encodable {
    let p_role: CosignNotificationRole
}

private struct NotificationPreferenceSaveParameters: Encodable {
    let p_role: CosignNotificationRole
    let p_push_enabled: Bool
    let p_category_preferences: [String: Bool]
    let p_expected_version: Int
    let p_request_id: UUID
}

enum NotificationPreferenceError: Error {
    case invalidInput
    case unconfirmed
    case stale
}

enum NotificationPreferencesPreviewConfiguration {
    static var enabled: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["COSIGN_ENABLE_NOTIFICATIONS_PREVIEW"] as? String == "YES"
            && info["COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW"] as? String == "YES"
    }
}

enum NotificationPreferencesService {
    static func categoryKeys(for role: CosignNotificationRole) -> Set<String> {
        switch role {
        case .creator:
            return ["campaigns", "deals", "payments", "community", "progression", "support"]
        case .brand:
            return ["campaigns", "deals", "payments", "support"]
        }
    }

    static func load(role: CosignNotificationRole) async throws -> NotificationPreferenceSnapshot {
        _ = try await CosignBackend.client.auth.user()
        let rows: [NotificationPreferenceSnapshot] = try await CosignBackend.client
            .rpc("get_my_notification_preferences", params:
                NotificationPreferenceReadParameters(p_role: role))
            .execute().value
        guard rows.count == 1, valid(rows[0], for: role) else {
            throw NotificationPreferenceError.unconfirmed
        }
        return rows[0]
    }

    static func save(
        role: CosignNotificationRole,
        pushEnabled: Bool,
        categories: [String: Bool],
        expectedVersion: Int,
        requestID: UUID
    ) async throws -> NotificationPreferenceSnapshot {
        guard expectedVersion >= 0,
              Set(categories.keys) == categoryKeys(for: role) else {
            throw NotificationPreferenceError.invalidInput
        }
        _ = try await CosignBackend.client.auth.user()
        let rows: [NotificationPreferenceSnapshot] = try await CosignBackend.client
            .rpc("save_my_notification_preferences", params:
                NotificationPreferenceSaveParameters(
                    p_role: role,
                    p_push_enabled: pushEnabled,
                    p_category_preferences: categories,
                    p_expected_version: expectedVersion,
                    p_request_id: requestID
                ))
            .execute().value
        guard rows.count == 1, valid(rows[0], for: role) else {
            throw NotificationPreferenceError.unconfirmed
        }
        return rows[0]
    }

    static func isStale(_ error: Error) -> Bool {
        String(describing: error).contains("stale_notification_preferences")
    }

    private static func valid(
        _ snapshot: NotificationPreferenceSnapshot,
        for role: CosignNotificationRole
    ) -> Bool {
        guard snapshot.version >= 0,
              Set(snapshot.category_preferences.keys) == categoryKeys(for: role) else {
            return false
        }
        if snapshot.version == 0 { return snapshot.updated_at == nil }
        guard let timestamp = snapshot.updated_at else { return false }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: timestamp) != nil
            || ISO8601DateFormatter().date(from: timestamp) != nil
    }
}
