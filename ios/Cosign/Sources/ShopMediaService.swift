import Foundation
import Supabase

struct ShopMediaUploadPlan {
    let campaignID: UUID
    let objectName: String
    let contentType: String
    let requestID: UUID

    var storagePath: String { "campaign-shop-media/" + objectName }
}

enum ShopMediaError: Error {
    case invalidImage
    case invalidStoredPath
    case unexpectedServerPath
}

private struct RegisterShopMediaParameters: Encodable {
    let p_campaign_id: UUID
    let p_object_name: String
    let p_request_id: UUID
}

// This service is prepared for local migration sixteen. No product screen
// invokes it until that migration and hosted Storage behavior are verified.
enum ShopMediaService {
    private static let bucketID = "campaign-shop-media"
    private static let maxImageBytes = 5 * 1024 * 1024

    static func makePlan(
        campaignID: UUID,
        contentType: String,
        byteCount: Int
    ) throws -> ShopMediaUploadPlan {
        guard (1...maxImageBytes).contains(byteCount) else {
            throw ShopMediaError.invalidImage
        }
        let imageExtension: String
        switch contentType {
        case "image/jpeg": imageExtension = "jpg"
        case "image/png": imageExtension = "png"
        case "image/webp": imageExtension = "webp"
        default: throw ShopMediaError.invalidImage
        }
        return ShopMediaUploadPlan(
            campaignID: campaignID,
            objectName: campaignID.uuidString.lowercased() + "/"
                + UUID().uuidString.lowercased() + "." + imageExtension,
            contentType: contentType,
            requestID: UUID()
        )
    }

    static func upload(data: Data, plan: ShopMediaUploadPlan) async throws {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ShopMediaError.invalidImage
        }
        let response = try await CosignBackend.client.storage
            .from(bucketID)
            .upload(plan.objectName, data: data, options: FileOptions(
                contentType: plan.contentType,
                upsert: false
            ))
        guard response.fullPath == plan.storagePath else {
            throw ShopMediaError.unexpectedServerPath
        }
    }

    static func register(plan: ShopMediaUploadPlan) async throws -> String {
        let path: String = try await CosignBackend.client
            .rpc("register_shop_campaign_media", params: RegisterShopMediaParameters(
                p_campaign_id: plan.campaignID,
                p_object_name: plan.objectName,
                p_request_id: plan.requestID
            ))
            .execute()
            .value
        guard path == plan.storagePath else {
            throw ShopMediaError.unexpectedServerPath
        }
        return path
    }

    static func uploadAndRegister(
        data: Data,
        plan: ShopMediaUploadPlan
    ) async throws -> String {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ShopMediaError.invalidImage
        }
        do {
            try await upload(data: data, plan: plan)
        } catch {
            let uploadError = error
            // An upload can commit before its response is lost. Registration
            // confirms the exact object without creating a second one.
            do { return try await register(plan: plan) }
            catch { throw uploadError }
        }
        return try await register(plan: plan)
    }

    static func previewURL(campaignID: UUID, storagePath: String) async throws -> URL {
        let parts = storagePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == Substring(bucketID),
              UUID(uuidString: String(parts[1])) == campaignID else {
            throw ShopMediaError.invalidStoredPath
        }
        let file = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        guard file.count == 2, UUID(uuidString: String(file[0])) != nil,
              ["jpg", "jpeg", "png", "webp"].contains(file[1].lowercased()) else {
            throw ShopMediaError.invalidStoredPath
        }
        return try await CosignBackend.client.storage
            .from(bucketID)
            .createSignedURL(
                path: String(parts[1]) + "/" + String(parts[2]),
                expiresIn: 300
            )
    }
}
