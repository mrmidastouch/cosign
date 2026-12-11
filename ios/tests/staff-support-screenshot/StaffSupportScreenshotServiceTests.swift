import Foundation

@main
struct StaffSupportScreenshotServiceTests {
    private static let ownerID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    private static let ticketID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
    private static let otherTicketID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
    private static let attachmentID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
    private static let firstSessionID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
    private static let nextSessionID = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!

    static func main() async throws {
        try await validJPEGRoundTripUsesAuthenticatedStorageWithoutSignedURL()
        try await noAttachmentReturnsNilWithoutStorageAccess()
        try await firstFactorAndSignedOutSessionsAreDeniedBeforeRPC()
        try await malformedMetadataNeverDownloads()
        try await invalidDownloadedBytesAreRejected()
        try await sameOwnerSessionReplacementBeforeDownloadIsRejected()
        try await sameOwnerSessionReplacementAfterDownloadIsRejected()
        print("Staff screenshot service mocked acceptance checks passed.")
    }

    private static func validJPEGRoundTripUsesAuthenticatedStorageWithoutSignedURL() async throws {
        let session = makeSession(sessionID: firstSessionID, aal: "aal2")
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let scenario = preparedScenario(session: session, bytes: bytes)

        let result = try await SupportTicketsService.staffScreenshot(
            ticketID: ticketID, identity: EmailAuthService.recoveryIdentity(session)
        )

        expect(result == bytes, "valid JPEG bytes with the declared size should be returned")
        expect(scenario.rpcCalls == ["list_support_ticket_attachments"], "only exact attachment metadata should be read")
        expect(scenario.requestedTicketIDs == [ticketID], "metadata RPC must be filtered to the requested ticket")
        expect(scenario.downloadCount == 1, "the exact authenticated object should be downloaded once")
        expect(scenario.bucketIDs == ["private-support-attachments"], "download must use the private attachment bucket")
        expect(scenario.objectPaths == [objectName(for: ticketID)], "download must use the metadata's validated object path")
        expect(scenario.storageAccessTokens == [session.accessToken], "Storage must use the captured authenticated access token")
        expect(scenario.signedURLCount == 0, "Staff screenshot reads must not request a signed URL")
    }

    private static func noAttachmentReturnsNilWithoutStorageAccess() async throws {
        let session = makeSession(sessionID: firstSessionID, aal: "aal2")
        let scenario = ScreenshotScenario(session: session)
        CosignBackend.configuredClient = SupabaseClient(scenario: scenario)

        let result = try await SupportTicketsService.staffScreenshot(
            ticketID: ticketID, identity: EmailAuthService.recoveryIdentity(session)
        )

        expect(result == nil, "an empty metadata result should mean no screenshot")
        expect(scenario.requestedTicketIDs == [ticketID], "even an empty result must use the exact ticket filter")
        expect(scenario.downloadCount == 0 && scenario.signedURLCount == 0,
               "missing metadata must not touch Storage or create a signed URL")
    }

    private static func firstFactorAndSignedOutSessionsAreDeniedBeforeRPC() async throws {
        let firstFactor = makeSession(sessionID: firstSessionID, aal: "aal1")
        let firstFactorScenario = preparedScenario(session: firstFactor, bytes: jpeg())
        await expectError(.signedInAccountChanged, scenario: firstFactorScenario, identity: EmailAuthService.recoveryIdentity(firstFactor))
        expect(firstFactorScenario.rpcCalls.isEmpty && firstFactorScenario.downloadCount == 0,
               "AAL1 must be rejected before metadata or Storage")

        let signedOutScenario = ScreenshotScenario(session: nil)
        CosignBackend.configuredClient = SupabaseClient(scenario: signedOutScenario)
        do {
            _ = try await SupportTicketsService.staffScreenshot(
                ticketID: ticketID,
                identity: EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: firstSessionID)
            )
            fail("signed-out access should fail")
        } catch MockFailure.signedOut {
            expect(signedOutScenario.rpcCalls.isEmpty && signedOutScenario.downloadCount == 0,
                   "signed-out access must stop before metadata or Storage")
        }
    }

    private static func malformedMetadataNeverDownloads() async throws {
        let session = makeSession(sessionID: firstSessionID, aal: "aal2")
        let malformedRows: [([String: Any], String)] = [
            (row(bucket: "other-bucket"), "wrong bucket"),
            (row(object: objectName(for: otherTicketID)), "wrong ticket prefix"),
            (row(object: "\(ticketID.uuidString.lowercased())/extra/\(attachmentID.uuidString.lowercased()).jpg"), "extra object path segment"),
            (row(byteCount: 0), "zero byte size"),
            (row(byteCount: 2 * 1024 * 1024 + 1), "oversized metadata"),
            (row(contentType: "image/png"), "wrong content type"),
            (row(uploadedAt: "not-a-timestamp"), "invalid upload timestamp"),
        ]

        for (metadata, reason) in malformedRows {
            let scenario = preparedScenario(session: session, bytes: jpeg(), metadataRows: [metadata])
            await expectError(.invalidResult, scenario: scenario, identity: EmailAuthService.recoveryIdentity(session))
            expect(scenario.downloadCount == 0, "\(reason) metadata must be rejected before Storage")
            expect(scenario.signedURLCount == 0, "\(reason) metadata must never create a signed URL")
        }

        let multiple = preparedScenario(session: session, bytes: jpeg(), metadataRows: [row(), row()])
        await expectError(.invalidResult, scenario: multiple, identity: EmailAuthService.recoveryIdentity(session))
        expect(multiple.downloadCount == 0, "more than one attachment row must be rejected before download")
    }

    private static func invalidDownloadedBytesAreRejected() async throws {
        let session = makeSession(sessionID: firstSessionID, aal: "aal2")
        let wrongLength = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let wrongLengthScenario = preparedScenario(
            session: session,
            bytes: wrongLength,
            metadataRows: [row(byteCount: wrongLength.count + 1)]
        )
        await expectError(.invalidResult, scenario: wrongLengthScenario, identity: EmailAuthService.recoveryIdentity(session))

        let wrongMagic = Data([0x00, 0x01, 0x02, 0x03])
        let wrongMagicScenario = preparedScenario(session: session, bytes: wrongMagic)
        await expectError(.invalidResult, scenario: wrongMagicScenario, identity: EmailAuthService.recoveryIdentity(session))
    }

    private static func sameOwnerSessionReplacementBeforeDownloadIsRejected() async throws {
        let original = makeSession(sessionID: firstSessionID, aal: "aal2")
        let replacement = makeSession(sessionID: nextSessionID, aal: "aal2")
        let scenario = preparedScenario(session: original, bytes: jpeg())
        scenario.afterMetadata = { scenario.currentSession = replacement }

        await expectError(
            .signedInAccountChanged,
            scenario: scenario,
            identity: EmailAuthService.recoveryIdentity(original)
        )

        expect(scenario.downloadCount == 0, "a same-owner session replacement after metadata must block the download")
        expect(scenario.rpcCalls == ["list_support_ticket_attachments"],
               "replacement before download may only complete the already-started metadata read")
    }

    private static func sameOwnerSessionReplacementAfterDownloadIsRejected() async throws {
        let original = makeSession(sessionID: firstSessionID, aal: "aal2")
        let replacement = makeSession(sessionID: nextSessionID, aal: "aal2")
        let scenario = preparedScenario(session: original, bytes: jpeg())
        scenario.afterDownloadResponse = { scenario.currentSession = replacement }

        await expectError(
            .signedInAccountChanged,
            scenario: scenario,
            identity: EmailAuthService.recoveryIdentity(original)
        )

        expect(scenario.downloadCount == 1, "the access change can race an in-flight private download")
        expect(scenario.storageAccessTokens == [original.accessToken],
               "the in-flight download must remain bound to the original AAL2 token")
    }

    private static func preparedScenario(
        session: Session,
        bytes: Data,
        metadataRows: [[String: Any]]? = nil
    ) -> ScreenshotScenario {
        let scenario = ScreenshotScenario(session: session)
        scenario.downloadBytes = bytes
        scenario.metadataRows = metadataRows ?? [row(byteCount: bytes.count)]
        CosignBackend.configuredClient = SupabaseClient(scenario: scenario)
        return scenario
    }

    private static func makeSession(sessionID: UUID, aal: String) -> Session {
        let payload = "{\"session_id\":\"\(sessionID.uuidString)\",\"aal\":\"\(aal)\"}"
        let encoded = Data(payload.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Session(
            user: ScreenshotTestUser(id: ownerID),
            accessToken: "header.\(encoded).signature",
            refreshToken: "refresh-token",
            expiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970
        )
    }

    private static func row(
        bucket: String = "private-support-attachments",
        object: String? = nil,
        contentType: String = "image/jpeg",
        byteCount: Int = jpeg().count,
        uploadedAt: String = "2026-11-27T18:00:00Z"
    ) -> [String: Any] {
        [
            "attachment_id": attachmentID.uuidString,
            "bucket_id": bucket,
            "object_name": object ?? objectName(for: ticketID),
            "content_type": contentType,
            "byte_count": byteCount,
            "uploaded_at": uploadedAt,
        ]
    }

    private static func objectName(for ticketID: UUID) -> String {
        "\(ticketID.uuidString.lowercased())/\(attachmentID.uuidString.lowercased()).jpg"
    }

    private static func jpeg() -> Data { Data([0xFF, 0xD8, 0xFF, 0xD9]) }

    private static func expectError(
        _ expected: SupportTicketServiceError,
        scenario: ScreenshotScenario,
        identity: EmailRecoverySessionPolicy.Identity
    ) async {
        CosignBackend.configuredClient = SupabaseClient(scenario: scenario)
        do {
            _ = try await SupportTicketsService.staffScreenshot(ticketID: ticketID, identity: identity)
            fail("expected screenshot failure \(expected)")
        } catch let error as SupportTicketServiceError {
            expect(error == expected, "expected \(expected), received \(error)")
        } catch {
            fail("expected \(expected), received \(error)")
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}
