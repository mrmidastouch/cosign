import Foundation
import Supabase

enum CosignAppearance: String, Codable {
    case light
    case dark
    case system
}

private struct AppearanceRow: Decodable {
    let appearance: CosignAppearance?
}

private struct AppearancePayload: Encodable {
    let user_id: UUID
    let appearance: CosignAppearance
}

private struct AppearanceUpdate: Encodable {
    let appearance: CosignAppearance
}

enum AppearancePreferenceError: Error {
    case unconfirmed
}

enum AppearancePreferenceService {
    static func load() async throws -> CosignAppearance? {
        let user = try await CosignBackend.client.auth.user()
        let row: AppearanceRow? = try await CosignBackend.client
            .from("user_preferences")
            .select("appearance")
            .eq("user_id", value: user.id.uuidString)
            .maybeSingle()
            .execute()
            .value
        return row?.appearance
    }

    static func save(_ appearance: CosignAppearance) async throws -> CosignAppearance {
        let user = try await CosignBackend.client.auth.user()
        let updated = try await updateOwnedPreference(appearance, userID: user.id)
        if let updated { return updated }

        do {
            let row: AppearanceRow = try await CosignBackend.client
                .from("user_preferences")
                .insert(AppearancePayload(user_id: user.id, appearance: appearance))
                .select("appearance")
                .single()
                .execute()
                .value
            guard row.appearance == appearance else {
                throw AppearancePreferenceError.unconfirmed
            }
            return appearance
        } catch let error as PostgrestError where error.code == "23505" {
            // Another device may have inserted the first row since the update
            // found none. Retry an owner-scoped update without touching user_id.
            if let raced = try await updateOwnedPreference(appearance, userID: user.id) {
                return raced
            }
            throw error
        }
    }

    private static func updateOwnedPreference(
        _ appearance: CosignAppearance,
        userID: UUID
    ) async throws -> CosignAppearance? {
        let row: AppearanceRow? = try await CosignBackend.client
            .from("user_preferences")
            .update(AppearanceUpdate(appearance: appearance))
            .eq("user_id", value: userID.uuidString)
            .select("appearance")
            .maybeSingle()
            .execute()
            .value
        guard let row else { return nil }
        guard row.appearance == appearance else {
            throw AppearancePreferenceError.unconfirmed
        }
        return row.appearance
    }
}
