import Foundation
import Supabase

enum ProfileMediaKind: String, Codable {
    case creator
    case brand

    var bucketID: String {
        switch self {
        case .creator: "public-profile-media"
        case .brand: "brand-public-media"
        }
    }
}

enum ProfileMediaError: LocalizedError {
    case invalidImage
    case unexpectedServerPath
    case invalidStoredPath
    case pendingUploadUnavailable
    case differentPendingUpload
    case accountChanged

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            "Choose a supported image under 5 MB."
        case .unexpectedServerPath:
            "The uploaded image could not be confirmed. Retry the same upload."
        case .invalidStoredPath:
            "This saved image reference is invalid. Choose the image again."
        case .pendingUploadUnavailable:
            "Sign in to the account that started this upload to continue."
        case .differentPendingUpload:
            "Finish the pending image upload before starting another one."
        case .accountChanged:
            "The signed-in account changed. Reopen the profile and retry the upload."
        }
    }
}

struct ProfileMediaUploadPlan: Codable, Equatable {
    let profileID: UUID
    let bucketID: String
    let objectName: String
    let contentType: String
    let requestID: UUID

    var storagePath: String { bucketID + "/" + objectName }
}

struct ProfileMediaPendingUpload {
    let plan: ProfileMediaUploadPlan
    let data: Data
}

enum ProfileMediaRequestPolicy {
    static func responseBelongsToCurrentContext(
        requestGeneration: Int,
        currentGeneration: Int,
        requestProfileID: UUID,
        currentProfileID: UUID?,
        requestActorID: UUID,
        currentActorID: UUID?,
        authenticatedActorID: UUID?,
        requestID: UUID? = nil,
        currentRequestID: UUID? = nil
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestProfileID == currentProfileID &&
            requestActorID == currentActorID &&
            requestActorID == authenticatedActorID &&
            (requestID == nil || requestID == currentRequestID)
    }
}

private struct StoredProfileMediaUpload: Codable, Equatable {
    let actorID: UUID
    let kind: ProfileMediaKind
    let plan: ProfileMediaUploadPlan
}

// Keep the exact plan and image together in protected, non-backed-up app
// support. Keychain entries can survive app removal after their companion
// file is deleted, leaving an attempt that can never be resumed.
private enum ProfileMediaPendingUploadStore {
    private static let directoryName = "ProfileMediaPendingUploads"

    private static func isValid(
        _ plan: ProfileMediaUploadPlan, profileID: UUID, kind: ProfileMediaKind
    ) -> Bool {
        guard plan.profileID == profileID, plan.bucketID == kind.bucketID else { return false }
        let components = plan.objectName.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2,
              String(components[0]) == profileID.uuidString.lowercased() else { return false }
        let filename = components[1].split(separator: ".", omittingEmptySubsequences: false)
        guard filename.count == 2,
              UUID(uuidString: String(filename[0])) != nil else { return false }
        switch (plan.contentType, String(filename[1])) {
        case ("image/jpeg", "jpg"), ("image/png", "png"), ("image/webp", "webp"):
            return true
        default:
            return false
        }
    }

    private static func loadRecord(
        actorID: UUID, profileID: UUID, kind: ProfileMediaKind
    ) throws -> StoredProfileMediaUpload? {
        let url = try fileURL(
            actorID: actorID, profileID: profileID, kind: kind,
            requestID: nil, createDirectory: false
        )
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(StoredProfileMediaUpload.self, from: data),
              record.actorID == actorID,
              record.kind == kind,
              isValid(record.plan, profileID: profileID, kind: kind) else {
            throw ProfileMediaError.pendingUploadUnavailable
        }
        return record
    }

    private static func fileURL(
        actorID: UUID, profileID: UUID, kind: ProfileMediaKind, requestID: UUID?,
        createDirectory: Bool
    ) throws -> URL {
        guard let root = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { throw ProfileMediaError.pendingUploadUnavailable }
        let folder = root
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(actorID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(profileID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(kind.rawValue, isDirectory: true)
        if createDirectory {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true
            )
        }
        let filename = requestID.map { $0.uuidString.lowercased() + ".image" } ?? "pending.json"
        return folder.appendingPathComponent(filename)
    }

    static func load(
        actorID: UUID, profileID: UUID, kind: ProfileMediaKind
    ) throws -> ProfileMediaPendingUpload? {
        guard let record = try loadRecord(actorID: actorID, profileID: profileID, kind: kind) else {
            return nil
        }
        let url = try fileURL(
            actorID: actorID, profileID: profileID, kind: kind,
            requestID: record.plan.requestID, createDirectory: false
        )
        guard let data = try? Data(contentsOf: url), (1...5 * 1024 * 1024).contains(data.count) else {
            throw ProfileMediaError.pendingUploadUnavailable
        }
        return ProfileMediaPendingUpload(plan: record.plan, data: data)
    }

    static func save(
        data: Data, plan: ProfileMediaUploadPlan,
        actorID: UUID, kind: ProfileMediaKind
    ) throws {
        guard isValid(plan, profileID: plan.profileID, kind: kind),
              (1...5 * 1024 * 1024).contains(data.count) else {
            throw ProfileMediaError.invalidImage
        }
        let existing = try loadRecord(
            actorID: actorID, profileID: plan.profileID, kind: kind
        )
        if let existing {
            guard existing.plan == plan,
                  try load(actorID: actorID, profileID: plan.profileID, kind: kind)?.data == data else {
                throw ProfileMediaError.differentPendingUpload
            }
            return
        }

        let url = try fileURL(
            actorID: actorID, profileID: plan.profileID, kind: kind,
            requestID: plan.requestID, createDirectory: true
        )
        var removeFileOnFailure = true
        defer {
            if removeFileOnFailure { try? FileManager.default.removeItem(at: url) }
        }
        try data.write(to: url, options: .atomic)
        do {
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var protectedURL = url
            try protectedURL.setResourceValues(values)
        } catch {
            throw ProfileMediaError.pendingUploadUnavailable
        }

        let record = StoredProfileMediaUpload(actorID: actorID, kind: kind, plan: plan)
        let encoded = try JSONEncoder().encode(record)
        let recordURL = try fileURL(
            actorID: actorID, profileID: plan.profileID, kind: kind,
            requestID: nil, createDirectory: true
        )
        do {
            try encoded.write(to: recordURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: recordURL.path
            )
            var recordValues = URLResourceValues()
            recordValues.isExcludedFromBackup = true
            var protectedRecordURL = recordURL
            try protectedRecordURL.setResourceValues(recordValues)
        } catch {
            try? FileManager.default.removeItem(at: recordURL)
            throw ProfileMediaError.pendingUploadUnavailable
        }
        removeFileOnFailure = false
    }

    static func clear(
        actorID: UUID, profileID: UUID, kind: ProfileMediaKind, requestID: UUID
    ) throws {
        if let existing = try loadRecord(actorID: actorID, profileID: profileID, kind: kind),
           existing.plan.requestID != requestID {
            throw ProfileMediaError.differentPendingUpload
        }
        let imageURL = try fileURL(
            actorID: actorID, profileID: profileID, kind: kind,
            requestID: requestID, createDirectory: false
        )
        let recordURL = try fileURL(
            actorID: actorID, profileID: profileID, kind: kind,
            requestID: nil, createDirectory: false
        )
        // Keep the record until the private image is actually removed. If
        // cleanup fails, the UI can retain the retry state instead of losing
        // the only reference to a leftover image in Application Support.
        try removeIfPresent(at: imageURL)
        try removeIfPresent(at: recordURL)
    }

    private static func removeIfPresent(at url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { /* already clear */ }
        catch { throw ProfileMediaError.pendingUploadUnavailable }
    }
}

private struct RegisterProfileMediaParameters: Encodable {
    let p_profile_id: UUID
    let p_bucket_id: String
    let p_object_name: String
    let p_request_id: UUID
}

enum ProfileMediaService {
    private static let maxImageBytes = 5 * 1024 * 1024

    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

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

    static func upload(
        data: Data, plan: ProfileMediaUploadPlan, expectedOwnerID: UUID? = nil
    ) async throws {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ProfileMediaError.invalidImage
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await upload(data: data, plan: plan, context: context)
    }

    private static func upload(
        data: Data, plan: ProfileMediaUploadPlan, context: RequestContext
    ) async throws {
        try await verifyActiveOwner(context)
        let response = try await context.requestClient.storage
            .from(plan.bucketID)
            .upload(plan.objectName, data: data, options: FileOptions(
                contentType: plan.contentType,
                upsert: false
            ))
        try await verifyActiveOwner(context)
        guard response.fullPath == plan.storagePath else {
            throw ProfileMediaError.unexpectedServerPath
        }
    }

    static func savePendingUpload(
        data: Data, plan: ProfileMediaUploadPlan,
        actorID: UUID, kind: ProfileMediaKind
    ) throws {
        try ProfileMediaPendingUploadStore.save(
            data: data, plan: plan, actorID: actorID, kind: kind
        )
    }

    static func loadPendingUpload(
        profileID: UUID, actorID: UUID, kind: ProfileMediaKind
    ) throws -> ProfileMediaPendingUpload? {
        try ProfileMediaPendingUploadStore.load(
            actorID: actorID, profileID: profileID, kind: kind
        )
    }

    static func clearPendingUpload(
        plan: ProfileMediaUploadPlan, actorID: UUID, kind: ProfileMediaKind
    ) throws {
        try ProfileMediaPendingUploadStore.clear(
            actorID: actorID, profileID: plan.profileID, kind: kind,
            requestID: plan.requestID
        )
    }

    // Save this returned path into the onboarding draft. No draft should use
    // a path until Storage ownership is confirmed by the server RPC.
    static func register(
        plan: ProfileMediaUploadPlan, expectedOwnerID: UUID? = nil
    ) async throws -> String {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        return try await register(plan: plan, context: context)
    }

    private static func register(
        plan: ProfileMediaUploadPlan, context: RequestContext
    ) async throws -> String {
        try await verifyActiveOwner(context)
        let path: String = try await context.requestClient
            .rpc("register_profile_media", params: RegisterProfileMediaParameters(
                p_profile_id: plan.profileID,
                p_bucket_id: plan.bucketID,
                p_object_name: plan.objectName,
                p_request_id: plan.requestID
            ))
            .execute()
            .value
        try await verifyActiveOwner(context)
        guard path == plan.storagePath else {
            throw ProfileMediaError.unexpectedServerPath
        }
        return path
    }

    static func uploadAndRegister(
        data: Data,
        plan: ProfileMediaUploadPlan,
        expectedOwnerID: UUID? = nil
    ) async throws -> String {
        guard (1...maxImageBytes).contains(data.count) else {
            throw ProfileMediaError.invalidImage
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            try await upload(data: data, plan: plan, context: context)
        } catch {
            let uploadError = error
            // The upload may have committed before its response was lost.
            do { return try await register(plan: plan, context: context) }
            catch { throw uploadError }
        }
        return try await register(plan: plan, context: context)
    }

    static func previewURL(
        storagePath: String, expectedOwnerID: UUID? = nil
    ) async throws -> URL {
        let parts = storagePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3,
              ["public-profile-media", "brand-public-media"].contains(String(parts[0])),
              !parts[1].isEmpty, !parts[2].isEmpty else {
            throw ProfileMediaError.invalidStoredPath
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let url = try await context.requestClient.storage
            .from(String(parts[0]))
            .createSignedURL(
                path: String(parts[1]) + "/" + String(parts[2]),
                expiresIn: 300
            )
        try await verifyActiveOwner(context)
        return url
    }

    private static func requestContext(expectedOwnerID: UUID? = nil) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard !session.accessToken.isEmpty,
              expectedOwnerID == nil || session.user.id == expectedOwnerID else {
            throw ProfileMediaError.accountChanged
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
            throw ProfileMediaError.accountChanged
        }
    }
}
