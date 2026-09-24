import Foundation
import Supabase

enum CosignBackend {
    // The publishable key is public client configuration. Never use a secret
    // or service-role key in an app binary.
    static let client = SupabaseClient(
        supabaseURL: URL(string: "https://hecmarjdbxnconcipnxp.supabase.co")!,
        supabaseKey: "sb_publishable_zGQMsWIAh4ZABZix3zbuEA_gCCqETbl"
    )
}

private struct BeginSignupParameters: Encodable {
    let p_handle: String
    let p_display_name: String
}

enum IdentityService {
    static func beginCreatorSignup(handle: String, displayName: String) async throws -> UUID {
        try await beginSignup(
            "begin_creator_signup",
            handle: handle,
            displayName: displayName
        )
    }

    static func beginBrandSignup(handle: String, displayName: String) async throws -> UUID {
        try await beginSignup(
            "begin_brand_signup",
            handle: handle,
            displayName: displayName
        )
    }

    private static func beginSignup(
        _ operation: String,
        handle: String,
        displayName: String
    ) async throws -> UUID {
        let parameters = BeginSignupParameters(
            p_handle: handle.trimmingCharacters(in: .whitespacesAndNewlines),
            p_display_name: displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let id: UUID = try await CosignBackend.client
            .rpc(operation, params: parameters)
            .execute()
            .value
        return id
    }
}
