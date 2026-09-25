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
        let row: AppearanceRow = try await CosignBackend.client
            .from("user_preferences")
            .upsert(
                AppearancePayload(user_id: user.id, appearance: appearance),
                onConflict: "user_id"
            )
            .select("appearance")
            .single()
            .execute()
            .value
        guard row.appearance == appearance else {
            throw AppearancePreferenceError.unconfirmed
        }
        return appearance
    }
}
