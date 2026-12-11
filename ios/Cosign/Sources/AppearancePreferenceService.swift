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
    case ownerChanged
}

enum AppearancePreferenceOwnerContext {
    static func mayApply(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        activeOwnerID == expectedOwnerID
    }

    static func requiresReset(activeOwnerID: UUID?, loadedOwnerID: UUID?) -> Bool {
        activeOwnerID != loadedOwnerID
    }

    static func saveAttemptMayFinish(requestID: UUID, activeRequestID: UUID) -> Bool {
        requestID == activeRequestID
    }
}

enum AppearancePreferenceService {
    private static let requestSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    static func load(expectedUserID: UUID? = nil) async throws -> CosignAppearance? {
        let authClient = try CosignBackend.client
        guard let session = authClient.auth.currentSession else {
            throw AppearancePreferenceError.ownerChanged
        }
        if let expectedUserID,
           !AppearancePreferenceOwnerContext.mayApply(
                expectedOwnerID: expectedUserID,
                activeOwnerID: session.user.id
           ) {
            throw AppearancePreferenceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(
            accessToken: session.accessToken,
            session: requestSession
        )
        let row: AppearanceRow? = try await requestClient
            .from("user_preferences")
            .select("appearance")
            .eq("user_id", value: session.user.id.uuidString)
            .maybeSingle()
            .execute()
            .value
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard AppearancePreferenceOwnerContext.mayApply(
            expectedOwnerID: session.user.id, activeOwnerID: activeOwnerID
        ) else {
            throw AppearancePreferenceError.ownerChanged
        }
        return row?.appearance
    }

    static func save(
        _ appearance: CosignAppearance,
        expectedUserID: UUID? = nil
    ) async throws -> CosignAppearance {
        let authClient = try CosignBackend.client
        guard let session = authClient.auth.currentSession else {
            throw AppearancePreferenceError.ownerChanged
        }
        if let expectedUserID,
           !AppearancePreferenceOwnerContext.mayApply(
                expectedOwnerID: expectedUserID,
                activeOwnerID: session.user.id
           ) {
            throw AppearancePreferenceError.ownerChanged
        }

        let requestClient = try CosignBackend.client(
            accessToken: session.accessToken,
            session: requestSession
        )
        let confirmed = try await save(appearance, ownerID: session.user.id, client: requestClient)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard AppearancePreferenceOwnerContext.mayApply(
            expectedOwnerID: session.user.id, activeOwnerID: activeOwnerID
        ) else {
            throw AppearancePreferenceError.ownerChanged
        }
        return confirmed
    }

    private static func save(
        _ appearance: CosignAppearance,
        ownerID: UUID,
        client: SupabaseClient
    ) async throws -> CosignAppearance {
        let updated = try await updateOwnedPreference(appearance, userID: ownerID, client: client)
        if let updated { return updated }

        do {
            let row: AppearanceRow = try await client
                .from("user_preferences")
                .insert(AppearancePayload(user_id: ownerID, appearance: appearance))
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
            if let raced = try await updateOwnedPreference(appearance, userID: ownerID, client: client) {
                return raced
            }
            throw error
        }
    }

    private static func updateOwnedPreference(
        _ appearance: CosignAppearance,
        userID: UUID,
        client: SupabaseClient
    ) async throws -> CosignAppearance? {
        let row: AppearanceRow? = try await client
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
