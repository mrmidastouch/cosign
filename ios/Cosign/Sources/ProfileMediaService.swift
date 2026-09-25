import Foundation
import Supabase

enum ProfileMediaKind {
    case creator
    case brand

    var bucketID: String {
        switch self {
        case .creator: "public-profile-media"
        case .brand: "brand-public-media"
        }
    }
}

enum ProfileMediaError: Error {
    case invalidImage
    case unexpectedServerPath
    case invalidStoredPath
}

struct ProfileMediaUploadPlan {
    let profileID: UUID
    let bucketID: String
    let objectName: String
    let contentType: String
    let requestID: UUID

    var storagePath: String { bucketID + "/" + objectName }
}

private struct RegisterProfileMediaParameters: Encodable {
    let p_profile_id: UUID
    let p_bucket_id: String
    let p_object_name: String
    let p_request_id: UUID
}

enum ProfileMediaService {
    private static let maxImageBytes = 5 * 1024 * 1024

    // Retain the plan across retries. Replacing it after an unknown upload
    // result could leave an unreferenced object in Storage.
    static func makePlan(
        profileID: UUID,
        kind: ProfileMediaKind,
        contentType: String,
        byteCount: Int
    ) throws -> ProfileMediaUploadPlan {
        guard (1...maxImageBytes).contains(byteCount) else {
            throw ProfileMediaError.invalidImage
        }
        let imageExtension: String
        switch contentType {
        case "image/jpeg": imageExtension = "jpg"
        case "image/png": imageExtension = "png"
        case "image/webp": imageExtension = "webp"
        default: throw ProfileMediaError.invalidImage
        }
        return ProfileMediaUploadPlan(
            profileID: profileID,
            bucketID: kind.bucketID,
            objectName: profileID.uuidString.lowercased() + "/"
                + UUID().uuidString.lowercased() + "." + imageExtension,
            contentType: contentType,
            requestID: UUID()
        )
    }

    static func upload(data: Data, plan: ProfileMediaUploadPlan) async throws {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ProfileMediaError.invalidImage
        }
        let response = try await CosignBackend.client.storage
            .from(plan.bucketID)
            .upload(plan.objectName, data: data, options: FileOptions(
                contentType: plan.contentType,
                upsert: false
            ))
        guard response.fullPath == plan.storagePath else {
            throw ProfileMediaError.unexpectedServerPath
        }
    }

    // Save this returned path into the onboarding draft. No draft should use
    // a path until Storage ownership is confirmed by the server RPC.
    static func register(plan: ProfileMediaUploadPlan) async throws -> String {
        let path: String = try await CosignBackend.client
            .rpc("register_profile_media", params: RegisterProfileMediaParameters(
                p_profile_id: plan.profileID,
                p_bucket_id: plan.bucketID,
                p_object_name: plan.objectName,
                p_request_id: plan.requestID
            ))
            .execute()
            .value
        guard path == plan.storagePath else {
            throw ProfileMediaError.unexpectedServerPath
        }
        return path
    }

    static func uploadAndRegister(
        data: Data,
        plan: ProfileMediaUploadPlan
    ) async throws -> String {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ProfileMediaError.invalidImage
        }
        do {
            try await upload(data: data, plan: plan)
        } catch {
            let uploadError = error
            // The upload may have committed before its response was lost.
            do { return try await register(plan: plan) }
            catch { throw uploadError }
        }
        return try await register(plan: plan)
    }

    static func previewURL(storagePath: String) async throws -> URL {
        let parts = storagePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3,
              ["public-profile-media", "brand-public-media"].contains(String(parts[0])),
              !parts[1].isEmpty, !parts[2].isEmpty else {
            throw ProfileMediaError.invalidStoredPath
        }
        return try await CosignBackend.client.storage
            .from(String(parts[0]))
            .createSignedURL(
                path: String(parts[1]) + "/" + String(parts[2]),
                expiresIn: 300
            )
    }
}
