import Foundation
import ImageIO
import UIKit

enum SupportTicketAttachmentError: Error {
    case invalidImage
    case pendingImageUnavailable
}

enum SupportTicketAttachmentImage {
    static let maximumBytes = 2 * 1024 * 1024
    private static let maximumPixelDimension = 1_600

    static func thumbnail(from input: Data) throws -> UIImage {
        guard !input.isEmpty,
              let source = CGImageSourceCreateWithData(input as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelDimension
              ] as CFDictionary) else {
            throw SupportTicketAttachmentError.invalidImage
        }
        return UIImage(cgImage: image)
    }

    // Re-encode selected images as JPEG so metadata is stripped and Storage
    // receives one predictable, bounded content type.
    static func jpeg(from input: Data) throws -> Data {
        let thumbnail = try thumbnail(from: input)
        let compressionQualities: [CGFloat] = [0.82, 0.72, 0.62, 0.52, 0.42]
        for quality in compressionQualities {
            guard let data = thumbnail.jpegData(compressionQuality: quality) else { continue }
            if (1...maximumBytes).contains(data.count) { return data }
        }
        throw SupportTicketAttachmentError.invalidImage
    }
}

// Keeps the one pending image owner-scoped, protected on device, and out of
// backups while a retry-safe support submission is unresolved.
enum SupportTicketAttachmentStore {
    private static let directoryName = "CosignPendingSupportAttachments"

    private static func fileURL(userID: UUID, requestID: UUID, createDirectory: Bool) throws -> URL {
        guard let root = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { throw SupportTicketAttachmentError.pendingImageUnavailable }
        let folder = root
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(userID.uuidString.lowercased(), isDirectory: true)
        if createDirectory {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder.appendingPathComponent(requestID.uuidString.lowercased() + ".jpg")
    }

    static func save(_ data: Data, userID: UUID, requestID: UUID) throws {
        guard (1...SupportTicketAttachmentImage.maximumBytes).contains(data.count) else {
            throw SupportTicketAttachmentError.invalidImage
        }
        let url = try fileURL(userID: userID, requestID: requestID, createDirectory: true)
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
            throw SupportTicketAttachmentError.pendingImageUnavailable
        }
    }

    static func load(userID: UUID, requestID: UUID) throws -> Data {
        let url = try fileURL(userID: userID, requestID: requestID, createDirectory: false)
        guard let data = try? Data(contentsOf: url),
              (1...SupportTicketAttachmentImage.maximumBytes).contains(data.count) else {
            throw SupportTicketAttachmentError.pendingImageUnavailable
        }
        return data
    }

    static func clear(userID: UUID, requestID: UUID) throws {
        let url = try fileURL(userID: userID, requestID: requestID, createDirectory: false)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
