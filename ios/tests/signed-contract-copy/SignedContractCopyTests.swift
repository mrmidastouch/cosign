import CryptoKit
import Foundation
import UniformTypeIdentifiers

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func sha256(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8))
        .map { String(format: "%02x", $0) }
        .joined()
}

private func makeRecord(
    dealID: UUID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!,
    contractVersion: Int = 1,
    contractState: String = "signed",
    dealStage: String = "in_progress",
    template: String = "Both parties agree to complete the approved campaign work.",
    templateHash: String? = nil,
    consent: String = "Both parties reviewed and accepted these agreement terms.",
    consentHash: String? = nil,
    terms: String = #"{"campaign":"Offline QA","amount_minor":12500,"currency":"USD"}"#,
    termsHash: String? = nil,
    brandSignatureKind: String = "typed_name",
    brandSignature: String = "Brand QA",
    brandSignatureHash: String? = nil,
    creatorSignatureKind: String = "typed_name",
    creatorSignature: String = "Creator QA",
    creatorSignatureHash: String? = nil,
    brandSignedAt: String = "2026-11-20T12:00:00.125Z",
    creatorSignedAt: String = "2026-11-20T12:05:00Z"
) -> SignedDealContractRecord {
    SignedDealContractRecord(
        deal_id: dealID,
        contract_version: contractVersion,
        contract_state: contractState,
        deal_stage: dealStage,
        signing_policy_version: "cosign-signing-v1",
        legal_template_version: "template-v1",
        legal_template: template,
        legal_template_sha256: templateHash ?? sha256(template),
        consent_statement: consent,
        consent_statement_sha256: consentHash ?? sha256(consent),
        commercial_terms_json: terms,
        terms_sha256: termsHash ?? sha256(terms),
        brand_signature_kind: brandSignatureKind,
        brand_signature_value: brandSignature,
        brand_signature_sha256: brandSignatureHash ?? sha256(brandSignature),
        brand_signed_at: brandSignedAt,
        creator_signature_kind: creatorSignatureKind,
        creator_signature_value: creatorSignature,
        creator_signature_sha256: creatorSignatureHash ?? sha256(creatorSignature),
        creator_signed_at: creatorSignedAt
    )
}

@MainActor
private final class DeferredDataLoader {
    let data: Data
    var calls = 0
    var permitsAccess = true

    init(data: Data) {
        self.data = data
    }

    func load() throws -> Data {
        calls += 1
        guard permitsAccess else { throw SignedDealContractCopyError.sharingAccessUnconfirmed }
        return data
    }
}

@MainActor
private final class PDFDeliverySession {
    let captured: EmailRecoverySessionPolicy.Identity
    var active: EmailRecoverySessionPolicy.Identity?
    var afterRead: EmailRecoverySessionPolicy.Identity?
    private(set) var authorizationChecks = 0

    init(captured: EmailRecoverySessionPolicy.Identity) {
        self.captured = captured
        active = captured
        afterRead = captured
    }

    func read(_ bytes: Data) -> Data {
        active = afterRead
        return bytes
    }

    func authorize(context: SignedDealContractCopyContext, record: SignedDealContractRecord) throws {
        authorizationChecks += 1
        guard context.acceptsForSharing(record, evidence: record.sharingEvidence, session: captured, activeSession: active) else {
            throw SignedDealContractCopyError.accountChanged
        }
    }
}

@main
private struct SignedContractCopyTests {
    static func main() async throws {
        let record = makeRecord()
        expect(record.isValid, "A complete signed record with matching content hashes is valid")
        expect(makeRecord(contractState: "withdrawn_pre_start", dealStage: "read_only_archive").isValid,
               "A withdrawn agreement retains both parties’ signed record")
        expect(!makeRecord(contractState: "withdrawn_pre_start").isValid,
               "A withdrawn copy requires the exact archived deal state")
        expect(!makeRecord(contractState: "withdrawn_pre_start", dealStage: "read_only_archive",
                           creatorSignature: "").isValid,
               "A withdrawn offer without the Creator signature cannot export a signed copy")
        expect(makeRecord(contractVersion: 0).isValid == false, "Contract versions must be positive")
        expect(makeRecord(contractState: "draft").isValid == false, "Unsigned draft records are not exportable")
        expect(
            makeRecord(templateHash: String(repeating: "0", count: 64)).isValid == false,
            "A modified agreement template must fail its pinned hash"
        )
        expect(
            makeRecord(consentHash: String(repeating: "0", count: 64)).isValid == false,
            "Modified consent copy must fail its pinned hash"
        )
        expect(
            makeRecord(termsHash: String(repeating: "0", count: 64)).isValid == false,
            "Modified commercial terms must fail their pinned hash"
        )
        expect(
            makeRecord(brandSignatureKind: "provider_token").isValid == false,
            "Only supported typed-name signature evidence is exportable"
        )
        expect(
            makeRecord(creatorSignature: "[redacted after account deletion]").isValid == false,
            "A redacted party signature cannot produce a signed-copy export"
        )
        expect(
            makeRecord(creatorSignedAt: "not-a-timestamp").isValid == false,
            "Both signature timestamps must be valid"
        )
        verifyCurrencyCodePolicy()
        verifyWithdrawalAttempt()

        verifyExactCopyContext()
        verifySharingEvidence()
        try verifyAssignedWorkTitles()
        try verifyTemporaryFileLifecycle()
        await verifyDeferredShareProviders()
        try await verifyFinalPDFDelivery()
        let deliverableID = UUID()
        let assigned = makeRecord(contractVersion: 7, terms: """
            {"draft_terms":{"payment_installments":[{"sequence":1,"amount_minor":12500,
              "due_on":"2026-12-31","deliverable_ids":["\(deliverableID.uuidString)"]}]}}
            """)
        try await SignedContractCopySessionTests.run(record: assigned, deliverableID: deliverableID)
        print("SignedContractCopyTests PASS (record integrity, exact share evidence, temporary-file lifecycle, deferred PDF and JSON access)")
    }

    private static func verifyWithdrawalAttempt() {
        let deal = UUID()
        let token = "signed_pre_start:signed:accepted_signed:accepted"
        let attempt = BrandPreStartWithdrawalAttempt(
            actorID: UUID(), workspaceID: UUID(), dealID: deal, version: 2,
            stateToken: token, requestID: UUID()
        )
        func snapshot(
            id: UUID? = nil, version: Int = 2, state: DealContractLifecycleState = .signed,
            stateToken: String? = nil, withdrawn: Bool = false
        ) -> BrandPreStartWithdrawalState {
            BrandPreStartWithdrawalState(
                deal_id: id ?? deal, contract_version: version, contract_state: state,
                state_token: stateToken, withdrawn: withdrawn
            )
        }
        let confirmed = snapshot(stateToken: token)
        expect(confirmed.isValid && attempt.isValid && attempt.matches(confirmed), "An exact signed version can be retried")
        expect(!attempt.matches(snapshot(id: UUID(), stateToken: token)), "A different deal cannot replay this attempt")
        expect(!attempt.matches(snapshot(version: 3, stateToken: token)), "A changed version requires confirmation again")
        expect(!snapshot(state: .sent, stateToken: token).isValid, "The status and compare token must describe the same state")
        expect(!snapshot(stateToken: token + "\n").isValid, "A token with invalid trailing bytes is rejected")
        expect(!snapshot(stateToken: "in_progress:signed").isValid, "Work in progress is outside this action")
        expect(snapshot(withdrawn: true).isValid && !attempt.matches(snapshot(withdrawn: true)),
               "A confirmed archive cannot be withdrawn again")
    }

    private static func verifyCurrencyCodePolicy() {
        expect(
            (try? SignedDealContractCurrencyPolicy.requireCode("USD")) == "USD",
            "An uppercase three-letter currency code is accepted"
        )
        for invalid in [nil, "", "usd", "US", "USDD", "U$D"] as [String?] {
            do {
                _ = try SignedDealContractCurrencyPolicy.requireCode(invalid)
                expect(false, "A missing or malformed currency code must fail closed")
            } catch SignedDealContractCopyError.invalidRecord {
                // Expected fail-closed result.
            } catch {
                expect(false, "Malformed currency codes must use the invalid-record error")
            }
        }
    }

    private static func verifyExactCopyContext() {
        let dealID = UUID()
        let actorID = UUID()
        let session = EmailRecoverySessionPolicy.Identity(ownerID: actorID, sessionID: UUID())
        let otherActor = EmailRecoverySessionPolicy.Identity(ownerID: UUID(), sessionID: UUID())
        let replacement = EmailRecoverySessionPolicy.Identity(ownerID: actorID, sessionID: UUID())
        let missing = EmailRecoverySessionPolicy.Identity(ownerID: actorID, sessionID: nil)
        let context = SignedDealContractCopyContext(dealID: dealID, expectedVersion: 7, expectedOwnerID: actorID)
        func accepts(deal: UUID = dealID, version: Int = 7, viewer: EmailRecoverySessionPolicy.Identity = session,
                     active: EmailRecoverySessionPolicy.Identity? = session) -> Bool {
            context.accepts(dealID: deal, version: version, session: viewer, activeSession: active)
        }
        expect(accepts(), "Current party can export the exact displayed agreement")
        expect(!accepts(deal: UUID()) && !accepts(version: 6) && !accepts(version: 8),
               "A different deal or version cannot be exported from the displayed agreement")
        expect(!accepts(viewer: otherActor, active: otherActor), "Another party cannot reuse the previous party's action")
        expect(!accepts(active: otherActor) && !accepts(active: nil), "Account switches and sign-out invalidate a prepared copy")
        expect(!accepts(active: replacement) && !accepts(viewer: missing, active: missing),
               "A same-owner sign-in or missing session identifier invalidates the old prepared copy")
    }

    private static func verifySharingEvidence() {
        let record = makeRecord(contractVersion: 7, dealStage: "accepted_signed")
        let ownerID = UUID()
        let session = EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: UUID())
        let other = EmailRecoverySessionPolicy.Identity(ownerID: UUID(), sessionID: UUID())
        let replacement = EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: UUID())
        let context = SignedDealContractCopyContext(dealID: record.deal_id, expectedVersion: 7, expectedOwnerID: ownerID)
        let evidence = record.sharingEvidence
        func accepts(_ updated: SignedDealContractRecord, viewer: EmailRecoverySessionPolicy.Identity = session,
                     active: EmailRecoverySessionPolicy.Identity? = session) -> Bool {
            context.acceptsForSharing(updated, evidence: evidence, session: viewer, activeSession: active)
        }
        expect(accepts(record), "Unchanged signed evidence can be shared by the signed-in party")
        for progressed in [
            makeRecord(contractVersion: 7, dealStage: "in_progress"),
            makeRecord(contractVersion: 7, contractState: "completed_archive", dealStage: "read_only_archive"),
            makeRecord(contractVersion: 7, contractState: "withdrawn_pre_start", dealStage: "read_only_archive")
        ] {
            expect(progressed.sharingEvidence == evidence && accepts(progressed),
                   "A still-readable stage change must retain evidence for the same signed agreement")
        }
        expect(!accepts(record, viewer: other, active: other), "Another signed-in party cannot share this prepared copy")
        expect(!accepts(record, active: other) && !accepts(record, active: nil) && !accepts(record, active: replacement),
               "An account switch, same-owner sign-in or sign-out denies share")
        expect(!accepts(makeRecord(dealID: UUID(), contractVersion: 7)), "A different deal denies share")
        expect(!accepts(makeRecord(contractVersion: 6)) && !accepts(makeRecord(contractVersion: 8)), "A different version denies share")

        for changed in [
            makeRecord(contractVersion: 7, template: "A different signed agreement template."),
            makeRecord(contractVersion: 7, consent: "Different signing consent."),
            makeRecord(contractVersion: 7, terms: #"{"campaign":"Offline QA","amount_minor":13000,"currency":"USD"}"#),
            makeRecord(contractVersion: 7, brandSignature: "New Brand Signer"),
            makeRecord(contractVersion: 7, creatorSignature: "New Creator Signer"),
            makeRecord(contractVersion: 7, creatorSignedAt: "2026-11-20T12:06:00Z")
        ] {
            expect(changed.isValid, "The changed fixture should still have internally valid signing evidence")
            expect(changed.sharingEvidence != evidence && !accepts(changed), "Changed signing evidence denies reuse of earlier PDF bytes")
        }
        let noLongerSigned = makeRecord(contractVersion: 7, contractState: "draft")
        expect(noLongerSigned.sharingEvidence == evidence && !accepts(noLongerSigned), "A withdrawn authorization denies share even if evidence hashes match")
        let redacted = makeRecord(contractVersion: 7, creatorSignature: "[redacted after account deletion]")
        expect(!context.acceptsForSharing(redacted, evidence: redacted.sharingEvidence, session: session, activeSession: session),
               "Redacted signer evidence fails even when supplied with its own matching fingerprint")
    }

    private static func verifyAssignedWorkTitles() throws {
        let first = UUID()
        let second = UUID()
        let extra = UUID()
        let record = makeRecord()
        let work1 = SignedDealContractCopyPayload.Assignment(deliverable_id: first, title: "Pinned demo")
        let work2 = SignedDealContractCopyPayload.Assignment(deliverable_id: second, title: "Pinned edit")
        let projected = SignedDealContractCopyPayload(record: record, assigned_deliverables: [work2, work1])
        let titles = try projected.titles(for: [first, second])
        expect(titles == [first: "Pinned demo", second: "Pinned edit"], "Both exact pinned titles are keyed by work ID")
        let noInstallments = SignedDealContractCopyPayload(record: record, assigned_deliverables: [])
        let emptyTitles = try noInstallments.titles(for: [])
        expect(emptyTitles.isEmpty, "Unscheduled agreements have no installment-work projection")

        for malformed: [SignedDealContractCopyPayload.Assignment] in [
            [work1],
            [work1, work1],
            [work1, .init(deliverable_id: extra, title: "Another deal’s work")],
            [work1, .init(deliverable_id: second, title: " \n ")],
            [work1, .init(deliverable_id: second, title: String(repeating: "X", count: 121))],
        ] {
            let copy = SignedDealContractCopyPayload(record: record, assigned_deliverables: malformed)
            do {
                _ = try copy.titles(for: [first, second])
                expect(false, "A malformed installment projection must fail before PDF rendering")
            } catch SignedDealContractCopyError.deliverablesUnavailable { }
        }
    }

    @MainActor
    private static func verifyDeferredShareProviders() async {
        let fixtures: [(UTType, String, Data)] = [
            (.pdf, "Synthetic agreement.pdf", Data("%PDF-1.4\n% Synthetic signed agreement test\n".utf8)),
            (.json, "Synthetic account data.json", Data(#"{"fixture":true}"#.utf8))
        ]
        for (contentType, filename, data) in fixtures {
            let loader = DeferredDataLoader(data: data)
            let provider = DeferredShareItemProvider.make(filename: filename, contentType: contentType) {
                try loader.load()
            }
            expect(provider.suggestedName == filename, "Preserve the name for the receiving share activity")
            expect(provider.hasItemConformingToTypeIdentifier(contentType.identifier), "Advertise the data representation")
            expect(loader.calls == 0, "Building the provider must not read the data")

            let allowed = await loadShareData(from: provider, contentType: contentType)
            expect(allowed.data == data && !allowed.failed && loader.calls == 1,
                   "The first authorized load should deliver the synthetic bytes through Foundation")

            let fileBytes = await loadShareFile(from: provider, contentType: contentType)
            expect(fileBytes == data && loader.calls == 2,
                   "A Files-style request should receive the authorized bytes in its temporary copy")

            loader.permitsAccess = false
            let denied = await loadShareData(from: provider, contentType: contentType)
            expect(denied.data == nil && denied.failed && loader.calls == 3,
                   "Foundation must make a new authorization check for every request")
            let deniedFile = await loadShareFile(from: provider, contentType: contentType)
            expect(deniedFile == nil && loader.calls == 4,
                   "An unauthorized Files-style request must not receive a temporary copy")
        }
    }

    @MainActor
    private static func verifyFinalPDFDelivery() async throws {
        let ownerID = UUID()
        let id = UUID()
        let original = try Session(ownerID: ownerID, sessionID: id)
        let refreshed = try Session(ownerID: ownerID, sessionID: id, revision: 2)
        let active = PDFDeliverySession(captured: EmailAuthService.recoveryIdentity(original))
        let record = makeRecord()
        let bytes = Data("%PDF-1.4\nSynthetic session-protected agreement\n".utf8)
        let context = SignedDealContractCopyContext(
            dealID: record.deal_id, expectedVersion: record.contract_version, expectedOwnerID: ownerID
        )
        let provider = DeferredShareItemProvider.make(filename: "Signed synthetic agreement.pdf", contentType: .pdf) {
            try active.authorize(context: context, record: record)
        } loadData: {
            active.read(bytes)
        }
        active.afterRead = EmailAuthService.recoveryIdentity(refreshed)
        let rotated = await loadShareData(from: provider, contentType: .pdf)
        expect(rotated.data == bytes && !rotated.failed, "Same-session token refresh keeps the prepared PDF eligible for delivery")

        for afterRead in [EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: UUID()),
                          EmailRecoverySessionPolicy.Identity(ownerID: ownerID, sessionID: nil), nil] {
            active.active = active.captured
            active.afterRead = afterRead
            let denied = await loadShareData(from: provider, contentType: .pdf)
            expect(denied.data == nil && denied.failed, "Changing the session after reading the PDF must deny byte delivery")
        }
        let deniedFile = await loadShareFile(from: provider, contentType: .pdf)
        expect(deniedFile == nil && active.authorizationChecks == 5,
               "The final session guard must also deny a retained provider's file representation")
    }

    private static func loadShareData(from provider: NSItemProvider, contentType: UTType) async -> (data: Data?, failed: Bool) {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: contentType.identifier) { data, error in
                continuation.resume(returning: (data, error != nil))
            }
        }
    }

    private static func loadShareFile(from provider: NSItemProvider, contentType: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: contentType.identifier) { url, _ in
                let data = url.flatMap { try? Data(contentsOf: $0) }
                continuation.resume(returning: data)
            }
        }
    }

    private static func verifyTemporaryFileLifecycle() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let directory = root.appendingPathComponent("signed-copy-files", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dealA = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let dealB = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let now = Date()

        let expired = try SignedDealContractPDFFileStore.write(
            Data("expired".utf8), dealID: dealA, contractVersion: 1, temporaryDirectory: directory
        )
        let active = try SignedDealContractPDFFileStore.write(
            Data("active".utf8), dealID: dealB, contractVersion: 2, temporaryDirectory: directory
        )
        let recent = try SignedDealContractPDFFileStore.write(
            Data("recent".utf8), dealID: dealA, contractVersion: 3, temporaryDirectory: directory
        )
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-25 * 60 * 60)],
            ofItemAtPath: expired.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-25 * 60 * 60)],
            ofItemAtPath: active.path
        )

        let malformed = directory.appendingPathComponent("Cosign-signed-agreement-not-a-uuid-v1.pdf")
        try Data("keep".utf8).write(to: malformed)
        let outside = try SignedDealContractPDFFileStore.write(
            Data("outside".utf8), dealID: dealA, contractVersion: 4, temporaryDirectory: root
        )

        let removed = SignedDealContractPDFFileStore.removeExpired(
            olderThan: now.addingTimeInterval(-24 * 60 * 60),
            keeping: active,
            temporaryDirectory: directory
        )
        expect(removed == 1, "Expiry cleanup removes only old managed files other than the active copy")
        expect(!FileManager.default.fileExists(atPath: expired.path), "The expired managed file is removed")
        expect(FileManager.default.fileExists(atPath: active.path), "The active share file is preserved")
        expect(FileManager.default.fileExists(atPath: recent.path), "A recent managed file is preserved")
        expect(FileManager.default.fileExists(atPath: malformed.path), "Malformed lookalike files are preserved")
        expect(
            !SignedDealContractPDFFileStore.remove(outside, temporaryDirectory: directory),
            "Cleanup is confined to the supplied temporary directory"
        )
        expect(FileManager.default.fileExists(atPath: outside.path), "An outside file is not removed")
        expect(SignedDealContractPDFFileStore.remove(active, temporaryDirectory: directory), "A managed copy can be removed")
        expect(!FileManager.default.fileExists(atPath: active.path), "Explicit removal deletes the managed copy")

        let firstCopy = try SignedDealContractPDFFileStore.write(
            Data("first preparation".utf8), dealID: dealA, contractVersion: 7, temporaryDirectory: directory
        )
        let secondCopy = try SignedDealContractPDFFileStore.write(
            Data("second preparation".utf8), dealID: dealA, contractVersion: 7, temporaryDirectory: directory
        )
        expect(firstCopy != secondCopy, "Preparing the same agreement twice must create separate files")
        expect(SignedDealContractPDFFileStore.remove(firstCopy, temporaryDirectory: directory),
               "Cleanup still removes the exact first preparation")
        let remainingData = try Data(contentsOf: secondCopy)
        expect(remainingData == Data("second preparation".utf8), "An earlier cleanup cannot erase or replace a newer file")

        let legacy = directory.appendingPathComponent("Cosign-signed-agreement-\(dealA.uuidString.lowercased())-v7.pdf")
        try Data("legacy export".utf8).write(to: legacy)
        expect(SignedDealContractPDFFileStore.remove(legacy, temporaryDirectory: directory),
               "Cleanup continues to recognize older temporary agreement exports")

        do {
            _ = try SignedDealContractPDFFileStore.write(
                Data("invalid".utf8), dealID: dealA, contractVersion: 0, temporaryDirectory: directory
            )
            expect(false, "A non-positive contract version must not create an export")
        } catch SignedDealContractCopyError.invalidRecord {
            // Expected fail-closed result.
        }
    }
}
