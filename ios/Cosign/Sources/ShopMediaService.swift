import Foundation
import Supabase

struct ShopMediaUploadPlan: Codable, Equatable {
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
    case pendingUploadUnavailable
    case unreadablePendingUpload
    case differentPendingUpload
    case accountChanged
}

struct ShopMediaPendingUpload {
    let data: Data
    let plan: ShopMediaUploadPlan
    let actorID: UUID
    let workspaceID: UUID
    let replaceIndex: Int?
}

private struct StoredShopMediaUpload: Codable, Equatable {
    let actorID: UUID
    let workspaceID: UUID
    let plan: ShopMediaUploadPlan
    let replaceIndex: Int?
}

// Keep the selected image and the exact idempotent request together on-device.
// A retry must reuse its object name and request ID after an app restart.
private enum ShopMediaPendingUploadStore {
    private static let directoryName = "ShopMediaPendingUploads"
    private static let maxImageBytes = 5 * 1024 * 1024

    private static func isValid(
        _ plan: ShopMediaUploadPlan,
        campaignID: UUID,
        replaceIndex: Int?
    ) -> Bool {
        guard plan.campaignID == campaignID,
              replaceIndex.map({ $0 >= 0 }) ?? true else { return false }
        let components = plan.objectName.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2,
              String(components[0]) == campaignID.uuidString.lowercased() else { return false }
        let filename = components[1].split(separator: ".", omittingEmptySubsequences: false)
        guard filename.count == 2,
              UUID(uuidString: String(filename[0])) != nil else {
            return false
        }
        switch (plan.contentType, String(filename[1])) {
        case ("image/jpeg", "jpg"), ("image/png", "png"), ("image/webp", "webp"):
            return true
        default:
            return false
        }
    }

    private static func folderURL(
        actorID: UUID,
        workspaceID: UUID,
        campaignID: UUID,
        createDirectory: Bool
    ) throws -> URL {
        guard let root = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { throw ShopMediaError.pendingUploadUnavailable }
        let folder = root
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(actorID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(workspaceID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(campaignID.uuidString.lowercased(), isDirectory: true)
        if createDirectory {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true
            )
        }
        return folder
    }

    private static func fileURL(
        actorID: UUID,
        workspaceID: UUID,
        campaignID: UUID,
        requestID: UUID?,
        createDirectory: Bool
    ) throws -> URL {
        let folder = try folderURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            createDirectory: createDirectory
        )
        let filename = requestID.map { $0.uuidString.lowercased() + ".image" } ?? "pending.json"
        return folder.appendingPathComponent(filename)
    }

    private static func loadRecord(
        actorID: UUID, workspaceID: UUID, campaignID: UUID
    ) throws -> StoredShopMediaUpload? {
        let url = try fileURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            requestID: nil, createDirectory: false
        )
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(StoredShopMediaUpload.self, from: data),
              record.actorID == actorID,
              record.workspaceID == workspaceID,
              isValid(
                record.plan, campaignID: campaignID, replaceIndex: record.replaceIndex
              ) else {
            throw ShopMediaError.unreadablePendingUpload
        }
        return record
    }

    private static func writeProtected(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var protectedURL = url
            try protectedURL.setResourceValues(values)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw ShopMediaError.pendingUploadUnavailable
        }
    }

    private static func removeImagesWithoutRetryRecord(
        actorID: UUID, workspaceID: UUID, campaignID: UUID
    ) throws {
        let folder = try folderURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            createDirectory: false
        )
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil
            )
            for file in files where file.pathExtension == "image" {
                try FileManager.default.removeItem(at: file)
            }
        } catch {
            throw ShopMediaError.pendingUploadUnavailable
        }
    }

    static func load(
        actorID: UUID, workspaceID: UUID, campaignID: UUID
    ) throws -> ShopMediaPendingUpload? {
        guard let record = try loadRecord(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID
        ) else {
            try removeImagesWithoutRetryRecord(
                actorID: actorID, workspaceID: workspaceID, campaignID: campaignID
            )
            return nil
        }
        let imageURL = try fileURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            requestID: record.plan.requestID, createDirectory: false
        )
        guard let data = try? Data(contentsOf: imageURL),
              (1...maxImageBytes).contains(data.count) else {
            throw ShopMediaError.unreadablePendingUpload
        }
        return ShopMediaPendingUpload(
            data: data, plan: record.plan, actorID: actorID,
            workspaceID: workspaceID, replaceIndex: record.replaceIndex
        )
    }

    static func save(
        data: Data,
        plan: ShopMediaUploadPlan,
        actorID: UUID,
        workspaceID: UUID,
        replaceIndex: Int?
    ) throws {
        guard (1...maxImageBytes).contains(data.count),
              isValid(
                plan, campaignID: plan.campaignID, replaceIndex: replaceIndex
              ) else {
            throw ShopMediaError.invalidImage
        }
        if let existing = try loadRecord(
            actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID
        ) {
            guard existing.plan == plan, existing.replaceIndex == replaceIndex,
                  try load(
                    actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID
                  )?.data == data else {
                throw ShopMediaError.differentPendingUpload
            }
            return
        }

        try removeImagesWithoutRetryRecord(
            actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID
        )

        let imageURL = try fileURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID,
            requestID: plan.requestID, createDirectory: true
        )
        try writeProtected(data, to: imageURL)
        let record = StoredShopMediaUpload(
            actorID: actorID, workspaceID: workspaceID,
            plan: plan, replaceIndex: replaceIndex
        )
        do {
            let encoded = try JSONEncoder().encode(record)
            let recordURL = try fileURL(
                actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID,
                requestID: nil, createDirectory: true
            )
            try writeProtected(encoded, to: recordURL)
        } catch {
            try? FileManager.default.removeItem(at: imageURL)
            throw error
        }
    }

    static func clear(
        plan: ShopMediaUploadPlan, actorID: UUID, workspaceID: UUID
    ) throws {
        if let existing = try loadRecord(
            actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID
        ), existing.plan != plan {
            throw ShopMediaError.differentPendingUpload
        }
        let recordURL = try fileURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID,
            requestID: nil, createDirectory: false
        )
        let imageURL = try fileURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: plan.campaignID,
            requestID: plan.requestID, createDirectory: false
        )
        // Keep the retry record until the private product image is removed.
        // If local cleanup fails, the editor can retry instead of losing the
        // only reference to the remaining file.
        try removeIfPresent(at: imageURL)
        try removeIfPresent(at: recordURL)
    }

    private static func removeIfPresent(at url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { /* already clear */ }
        catch { throw ShopMediaError.pendingUploadUnavailable }
    }

    // Used only after the user explicitly clears an unreadable retry. The path
    // is fenced by the authenticated owner, workspace, and campaign UUIDs.
    static func discard(
        actorID: UUID, workspaceID: UUID, campaignID: UUID
    ) throws {
        let folder = try folderURL(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
            createDirectory: false
        )
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }
}

private struct RegisterShopMediaParameters: Encodable {
    let p_campaign_id: UUID
    let p_object_name: String
    let p_request_id: UUID
}

// This service belongs to local migration sixteen. The native Brand editor
// invokes it; hosted Storage behavior still needs verification.
enum ShopMediaService {
    private static let bucketID = "campaign-shop-media"
    private static let maxImageBytes = 5 * 1024 * 1024

    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func savePendingUpload(
        data: Data, plan: ShopMediaUploadPlan, actorID: UUID,
        workspaceID: UUID, replaceIndex: Int?
    ) throws {
        try ShopMediaPendingUploadStore.save(
            data: data, plan: plan, actorID: actorID,
            workspaceID: workspaceID, replaceIndex: replaceIndex
        )
    }

    static func loadPendingUpload(
        campaignID: UUID, actorID: UUID, workspaceID: UUID
    ) throws -> ShopMediaPendingUpload? {
        try ShopMediaPendingUploadStore.load(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID
        )
    }

    static func clearPendingUpload(
        plan: ShopMediaUploadPlan, actorID: UUID, workspaceID: UUID
    ) throws {
        try ShopMediaPendingUploadStore.clear(
            plan: plan, actorID: actorID, workspaceID: workspaceID
        )
    }

    static func discardPendingUpload(
        campaignID: UUID, actorID: UUID, workspaceID: UUID
    ) throws {
        try ShopMediaPendingUploadStore.discard(
            actorID: actorID, workspaceID: workspaceID, campaignID: campaignID
        )
    }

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

    private static func upload(
        data: Data, plan: ShopMediaUploadPlan, context: RequestContext
    ) async throws {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ShopMediaError.invalidImage
        }
        try await verifyActiveOwner(context)
        let response = try await context.requestClient.storage
            .from(bucketID)
            .upload(plan.objectName, data: data, options: FileOptions(
                contentType: plan.contentType,
                upsert: false
            ))
        try await verifyActiveOwner(context)
        guard response.fullPath == plan.storagePath else {
            throw ShopMediaError.unexpectedServerPath
        }
    }

    private static func register(
        plan: ShopMediaUploadPlan, context: RequestContext
    ) async throws -> String {
        try await verifyActiveOwner(context)
        let path: String = try await context.requestClient
            .rpc("register_shop_campaign_media", params: RegisterShopMediaParameters(
                p_campaign_id: plan.campaignID,
                p_object_name: plan.objectName,
                p_request_id: plan.requestID
            ))
            .execute()
            .value
        try await verifyActiveOwner(context)
        guard path == plan.storagePath else {
            throw ShopMediaError.unexpectedServerPath
        }
        return path
    }

    static func uploadAndRegister(
        data: Data,
        plan: ShopMediaUploadPlan,
        expectedOwnerID: UUID
    ) async throws -> String {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ShopMediaError.invalidImage
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            try await upload(data: data, plan: plan, context: context)
        } catch {
            let uploadError = error
            // An upload can commit before its response is lost. Registration
            // confirms the exact object without creating a second one.
            do { return try await register(plan: plan, context: context) }
            catch { throw uploadError }
        }
        return try await register(plan: plan, context: context)
    }

    static func previewURL(
        campaignID: UUID, storagePath: String, expectedOwnerID: UUID
    ) async throws -> URL {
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
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let url = try await context.requestClient.storage
            .from(bucketID)
            .createSignedURL(
                path: String(parts[1]) + "/" + String(parts[2]),
                expiresIn: 300
            )
        try await verifyActiveOwner(context)
        return url
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard !session.accessToken.isEmpty, session.user.id == expectedOwnerID else {
            throw ShopMediaError.accountChanged
        }
        return RequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id
        )
    }

    private static func verifyActiveOwner(_ context: RequestContext) async throws {
        guard let activeSession = try? await context.authClient.auth.session,
              activeSession.user.id == context.ownerID else {
            throw ShopMediaError.accountChanged
        }
    }
}
