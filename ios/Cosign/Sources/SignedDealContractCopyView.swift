import CoreText
import CryptoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Supabase

struct SignedDealContractRecord: Decodable {
    let deal_id: UUID
    let contract_version: Int
    let contract_state: String
    let deal_stage: String
    let signing_policy_version: String
    let legal_template_version: String
    let legal_template: String
    let legal_template_sha256: String
    let consent_statement: String
    let consent_statement_sha256: String
    let commercial_terms_json: String
    let terms_sha256: String
    let brand_signature_kind: String
    let brand_signature_value: String
    let brand_signature_sha256: String
    let brand_signed_at: String
    let creator_signature_kind: String
    let creator_signature_value: String
    let creator_signature_sha256: String
    let creator_signed_at: String

    var isValid: Bool {
        guard contract_version > 0,
              (["signed", "completed_archive"].contains(contract_state)
                || (contract_state == "withdrawn_pre_start" && deal_stage == "read_only_archive")),
              !signing_policy_version.isEmpty,
              !legal_template_version.isEmpty,
              !legal_template.isEmpty,
              legal_template.unicodeScalars.count <= 30_000,
              !consent_statement.isEmpty,
              consent_statement.unicodeScalars.count <= 2_000,
              !commercial_terms_json.isEmpty,
              commercial_terms_json.unicodeScalars.count <= 200_000,
              validSignature(brand_signature_kind, brand_signature_value),
              validSignature(creator_signature_kind, creator_signature_value),
              Self.isHash(brand_signature_sha256),
              Self.isHash(creator_signature_sha256),
              Self.isTimestamp(brand_signed_at),
              Self.isTimestamp(creator_signed_at),
              Self.matches(legal_template, hash: legal_template_sha256),
              Self.matches(consent_statement, hash: consent_statement_sha256),
              Self.matches(commercial_terms_json, hash: terms_sha256) else {
            return false
        }
        return true
    }

    var sharingEvidence: Data {
        var digest = SHA256()
        for field in [
            deal_id.uuidString, String(contract_version), signing_policy_version, legal_template_version,
            legal_template_sha256, consent_statement_sha256, terms_sha256,
            brand_signature_kind, brand_signature_value, brand_signature_sha256, brand_signed_at,
            creator_signature_kind, creator_signature_value, creator_signature_sha256, creator_signed_at,
        ] {
            let bytes = Data(field.utf8)
            digest.update(data: Data("\(bytes.count):".utf8))
            digest.update(data: bytes)
        }
        return Data(digest.finalize())
    }

    private func validSignature(_ kind: String, _ value: String) -> Bool {
        ["typed_name", "initials"].contains(kind)
            && !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value != "[redacted after account deletion]"
            && value.unicodeScalars.count <= 120
    }

    private static func isHash(_ value: String) -> Bool {
        value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }

    private static func matches(_ value: String, hash: String) -> Bool {
        guard isHash(hash) else { return false }
        let actual = SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return actual == hash
    }

    private static func isTimestamp(_ value: String) -> Bool {
        let formatter = ISO8601DateFormatter()
        if formatter.date(from: value) != nil { return true }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) != nil
    }
}

private struct SignedDealContractRecordParameters: Encodable {
    let p_deal_id: UUID
}

private struct SignedDealContractCopyParameters: Encodable {
    let p_deal_id: UUID
    let p_contract_version: Int
}

struct SignedDealContractCopyPayload: Decodable {
    struct Assignment: Decodable {
        let deliverable_id: UUID
        let title: String
    }

    let record: SignedDealContractRecord
    let assigned_deliverables: [Assignment]

    func titles(for assignedIDs: Set<UUID>) throws -> [UUID: String] {
        guard assigned_deliverables.count <= 50,
              assigned_deliverables.count == assignedIDs.count,
              Set(assigned_deliverables.map(\.deliverable_id)) == assignedIDs,
              assigned_deliverables.allSatisfy({
                  !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0.title.unicodeScalars.count <= 120
              }) else { throw SignedDealContractCopyError.deliverablesUnavailable }
        return Dictionary(uniqueKeysWithValues: assigned_deliverables.map { ($0.deliverable_id, $0.title) })
    }
}

enum SignedDealContractRecordService {
    static func load(
        dealID: UUID,
        expectedVersion: Int,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> (record: SignedDealContractRecord, deliverableTitles: [UUID: String]) {
        let authClient = try CosignBackend.client
        try verifyActiveSession(expectedSession, client: authClient)
        let session = try await authClient.auth.session
        guard EmailAuthService.recoveryIdentity(session) == expectedSession else {
            throw SignedDealContractCopyError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        try verifyActiveSession(expectedSession, client: authClient)
        let copy: SignedDealContractCopyPayload
        do {
            copy = try await requestClient.rpc(
                "get_signed_deal_contract_copy", params: SignedDealContractCopyParameters(
                    p_deal_id: dealID, p_contract_version: expectedVersion
                )
            ).execute().value
        } catch {
            try verifyActiveSession(expectedSession, client: authClient)
            guard (error as? PostgrestError)?.code == "PGRST202" else { throw error }
            copy = try await loadLegacy(
                requestClient: requestClient, authClient: authClient, dealID: dealID,
                expectedVersion: expectedVersion, expectedSession: expectedSession
            )
        }
        try verifyActiveSession(expectedSession, client: authClient)
        let record = copy.record
        guard record.deal_id == dealID, record.contract_version == expectedVersion, record.isValid else {
            throw SignedDealContractCopyError.invalidRecord
        }
        let deliverableTitles = try copy.titles(for: assignedDeliverableIDs(in: record))
        return (record, deliverableTitles)
    }

    private static func loadLegacy(
        requestClient: SupabaseClient, authClient: SupabaseClient, dealID: UUID, expectedVersion: Int,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> SignedDealContractCopyPayload {
        try verifyActiveSession(expectedSession, client: authClient)
        let rows: [SignedDealContractRecord]
        do {
            rows = try await requestClient.rpc(
                "get_signed_deal_contract_record", params: SignedDealContractRecordParameters(p_deal_id: dealID)
            ).execute().value
        } catch {
            try verifyActiveSession(expectedSession, client: authClient)
            throw error
        }
        try verifyActiveSession(expectedSession, client: authClient)
        guard rows.count == 1, let record = rows.first,
              record.deal_id == dealID, record.contract_version == expectedVersion, record.isValid else {
            throw SignedDealContractCopyError.invalidRecord
        }
        let assignedIDs = try assignedDeliverableIDs(in: record)
        guard !assignedIDs.isEmpty else { return .init(record: record, assigned_deliverables: []) }
        let deliverables = try await DealDeliverablesService.listTitles(
            dealID: dealID, expectedUserID: expectedSession.ownerID, expectedSession: expectedSession
        )
        return .init(record: record, assigned_deliverables: deliverables.map {
            .init(deliverable_id: $0.deliverable_id, title: $0.title)
        })
    }

    private static func verifyActiveSession(
        _ expectedSession: EmailRecoverySessionPolicy.Identity, client: SupabaseClient
    ) throws {
        try Task.checkCancellation()
        guard expectedSession.sessionID != nil,
              client.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession else {
            throw SignedDealContractCopyError.accountChanged
        }
    }

    private static func assignedDeliverableIDs(in record: SignedDealContractRecord) throws -> Set<UUID> {
        let terms = try JSONDecoder().decode(DealContractCommercialTerms.self, from: Data(record.commercial_terms_json.utf8))
        return Set(terms.draft_terms?.payment_installments?.flatMap(\.deliverable_ids) ?? [])
    }
}

enum SignedDealContractCopyError: LocalizedError {
    case accountChanged
    case sharingAccessUnconfirmed
    case deliverablesUnavailable
    case invalidRecord
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .accountChanged:
            "Your sign-in changed. Reopen the agreement and try again."
        case .sharingAccessUnconfirmed:
            "Couldn’t verify access to this signed copy. Reopen the agreement and try again."
        case .deliverablesUnavailable:
            "The installment work assignments couldn’t be confirmed. Refresh the deal before preparing this copy."
        case .invalidRecord:
            "The signed agreement could not be verified. Refresh the deal and try again."
        case .exportFailed:
            "The signed copy couldn’t be prepared. Refresh the agreement and try again."
        }
    }
}

enum SignedDealContractCurrencyPolicy {
    static func requireCode(_ value: String?) throws -> String {
        guard let value,
              value.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else {
            throw SignedDealContractCopyError.invalidRecord
        }
        return value
    }
}

enum SignedDealContractPDFFileStore {
    private static let filenamePrefix = "Cosign-signed-agreement-"
    private static let filenameSuffix = ".pdf"

    static func write(
        _ data: Data,
        dealID: UUID,
        contractVersion: Int,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        guard contractVersion > 0 else { throw SignedDealContractCopyError.invalidRecord }
        let copyID = UUID().uuidString.lowercased()
        let filename = "\(filenamePrefix)\(dealID.uuidString.lowercased())-v\(contractVersion)-\(copyID)\(filenameSuffix)"
        let url = temporaryDirectory.appendingPathComponent(filename)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return url
    }

    @discardableResult
    static func remove(
        _ url: URL?,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> Bool {
        guard let url else { return false }
        let directory = temporaryDirectory.standardizedFileURL
        let candidate = url.standardizedFileURL
        guard isManagedPDF(candidate, in: directory) else { return false }
        do {
            try FileManager.default.removeItem(at: candidate)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func removeExpired(
        olderThan cutoff: Date,
        keeping activeURL: URL? = nil,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> Int {
        let directory = temporaryDirectory.standardizedFileURL
        let activeFile = activeURL?.standardizedFileURL
        guard let candidates = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        return candidates.reduce(into: 0) { removedCount, candidate in
            guard isManagedPDF(candidate, in: directory),
                  candidate.standardizedFileURL != activeFile,
                  let values = try? candidate.resourceValues(
                    forKeys: [.isRegularFileKey, .contentModificationDateKey]
                  ),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff,
                  remove(candidate, temporaryDirectory: directory) else {
                return
            }
            removedCount += 1
        }
    }

    private static func isManagedPDF(_ candidate: URL, in directory: URL) -> Bool {
        guard candidate.deletingLastPathComponent().standardizedFileURL == directory,
              candidate.pathExtension == "pdf",
              candidate.lastPathComponent.hasPrefix(filenamePrefix),
              candidate.lastPathComponent.hasSuffix(filenameSuffix) else {
            return false
        }
        let identifier = candidate.lastPathComponent
            .dropFirst(filenamePrefix.count)
            .dropLast(filenameSuffix.count)
        let parts = identifier.components(separatedBy: "-v")
        guard parts.count == 2,
              let dealID = UUID(uuidString: parts[0]),
              parts[0] == dealID.uuidString.lowercased() else {
            return false
        }
        let versionAndCopy = parts[1].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let rawVersion = versionAndCopy.first,
              let version = Int(rawVersion), version > 0, String(version) == rawVersion else { return false }
        if versionAndCopy.count == 1 { return true }
        let copyID = String(versionAndCopy[1])
        return UUID(uuidString: copyID)?.uuidString.lowercased() == copyID
    }
}

struct SignedDealContractCopyContext: Equatable {
    let dealID: UUID
    let expectedVersion: Int
    let expectedOwnerID: UUID

    func accepts(
        dealID: UUID, version: Int, session: EmailRecoverySessionPolicy.Identity,
        activeSession: EmailRecoverySessionPolicy.Identity?
    ) -> Bool {
        self.dealID == dealID && version > 0
            && expectedVersion == version && expectedOwnerID == session.ownerID
            && session.sessionID != nil && activeSession == session
    }

    func acceptsForSharing(
        _ record: SignedDealContractRecord, evidence: Data, session: EmailRecoverySessionPolicy.Identity,
        activeSession: EmailRecoverySessionPolicy.Identity?
    ) -> Bool {
        accepts(dealID: record.deal_id, version: record.contract_version, session: session, activeSession: activeSession)
            && record.isValid && record.sharingEvidence == evidence
    }
}

struct SignedDealContractCopyView: View {
    let dealID: UUID
    let expectedVersion: Int
    let expectedOwnerID: UUID

    private struct PreparedCopy: Identifiable, Equatable {
        let url: URL
        let dealID: UUID
        let version: Int
        let session: EmailRecoverySessionPolicy.Identity
        let evidence: Data
        let deliverableTitles: [UUID: String]

        var id: URL { url }
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var preparedCopy: PreparedCopy?
    @State private var preparationID: UUID?
    @State private var preparationTask: Task<Void, Never>?
    @State private var isVisible = false
    @State private var observedSession: EmailRecoverySessionPolicy.Identity?
    @State private var sharedCopy: PreparedCopy?
    @State private var errorMessage: String?

    private var dark: Bool { colorScheme == .dark }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var preparing: Bool { preparationID != nil }
    private var currentCopySession: EmailRecoverySessionPolicy.Identity? {
        guard let observedSession, observedSession.sessionID != nil, observedSession.ownerID == expectedOwnerID,
              observedSession == EmailAuthService.activeRecoveryIdentity else { return nil }
        return observedSession
    }
    private var context: SignedDealContractCopyContext {
        .init(dealID: dealID, expectedVersion: expectedVersion, expectedOwnerID: expectedOwnerID)
    }
    private var verifiedCopy: PreparedCopy? {
        guard let copy = preparedCopy,
              context.accepts(dealID: copy.dealID, version: copy.version,
                              session: copy.session, activeSession: currentCopySession) else { return nil }
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let copy = verifiedCopy {
                Button {
                    verifyAndOpenShare(copy)
                } label: {
                    Label(preparing ? "Checking access…" : "Save signed copy", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(preparing)
                .accessibilityHint("Saves or shares the verified signed agreement PDF, version \(copy.version).")
                .accessibilityIdentifier("deal.contract.signed-copy.share")
            } else {
                Button(action: prepareCopy) {
                    HStack(spacing: 8) {
                        if preparing {
                            ProgressView().controlSize(.small)
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: "arrow.down.doc")
                                .accessibilityHidden(true)
                        }
                        Text(preparing ? "Preparing signed copy…" : "Download signed copy")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(preparing || currentCopySession == nil)
                .accessibilityIdentifier("deal.contract.signed-copy.prepare")
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier("deal.contract.signed-copy.error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { isVisible = true }
        .onChange(of: context) { _, _ in resetCopy() }
        .onDisappear {
            isVisible = false
            cancelPreparation()
            if sharedCopy == nil {
                removeTemporaryCopy()
            }
        }
        .task { await watchCopySession() }
        .sheet(item: $sharedCopy) { copy in
            SignedDealContractActivitySheet(
                filename: copy.url.lastPathComponent,
                authorizeDelivery: { try verifyShareState(for: copy) },
                loadPDF: { try await loadShareData(for: copy) },
                onComplete: { finishShare(copy) }
            )
            .onDisappear { finishShare(copy) }
        }
    }

    private func prepareCopy() {
        guard !preparing, let session = currentCopySession else { return }
        removeTemporaryCopy()
        let request = UUID()
        preparationID = request
        errorMessage = nil
        preparationTask = Task { @MainActor in
            var generatedURL: URL?
            defer {
                if preparationID == request {
                    preparationTask = nil
                    preparationID = nil
                }
            }
            do {
                try Task.checkCancellation()
                SignedDealContractPDFFileStore.removeExpired(
                    olderThan: Date().addingTimeInterval(-24 * 60 * 60),
                    keeping: preparedCopy?.url
                )
                let (record, deliverableTitles) = try await SignedDealContractRecordService.load(
                    dealID: dealID,
                    expectedVersion: expectedVersion,
                    expectedSession: session
                )
                guard context.accepts(
                    dealID: record.deal_id, version: record.contract_version,
                    session: session, activeSession: currentCopySession
                ) else {
                    throw SignedDealContractCopyError.invalidRecord
                }
                try Task.checkCancellation()
                let url = try SignedDealContractPDFRenderer.write(
                    record,
                    deliverableTitles: deliverableTitles
                )
                generatedURL = url
                try Task.checkCancellation()
                guard isVisible, preparationID == request, currentCopySession == session else {
                    throw CancellationError()
                }
                preparedCopy = .init(
                    url: url, dealID: dealID, version: record.contract_version, session: session,
                    evidence: record.sharingEvidence, deliverableTitles: deliverableTitles
                )
                generatedURL = nil
            } catch {
                SignedDealContractPDFFileStore.remove(generatedURL)
                if preparationID == request, !(error is CancellationError) {
                    errorMessage = (error as? LocalizedError)?.errorDescription
                        ?? SignedDealContractCopyError.exportFailed.errorDescription
                }
            }
        }
    }

    private func verifyAndOpenShare(_ copy: PreparedCopy) {
        guard !preparing, sharedCopy == nil, verifiedCopy == copy else { return }
        let request = UUID()
        preparationID = request
        errorMessage = nil
        preparationTask = Task { @MainActor in
            defer {
                if preparationID == request {
                    preparationTask = nil
                    preparationID = nil
                }
            }
            do {
                try await confirmShareAccess(copy)
                guard isVisible, preparationID == request, !Task.isCancelled, verifiedCopy == copy else { return }
                sharedCopy = copy
            } catch {
                guard preparationID == request, !Task.isCancelled else { return }
                finishShare(copy, error: .sharingAccessUnconfirmed)
            }
        }
    }

    @MainActor private func confirmShareAccess(_ copy: PreparedCopy) async throws {
        guard verifiedCopy == copy else { throw SignedDealContractCopyError.accountChanged }
        let (record, deliverableTitles) = try await SignedDealContractRecordService.load(
            dealID: copy.dealID, expectedVersion: copy.version, expectedSession: copy.session
        )
        try Task.checkCancellation()
        guard verifiedCopy == copy, deliverableTitles == copy.deliverableTitles, context.acceptsForSharing(
            record, evidence: copy.evidence, session: copy.session, activeSession: currentCopySession
        ) else { throw SignedDealContractCopyError.sharingAccessUnconfirmed }
    }

    @MainActor private func loadShareData(for copy: PreparedCopy) async throws -> Data {
        do {
            try verifyShareState(for: copy)
            try await confirmShareAccess(copy)
            try verifyShareState(for: copy)
            return try Data(contentsOf: copy.url)
        } catch {
            if sharedCopy == copy, !(error is CancellationError) {
                finishShare(copy, error: .sharingAccessUnconfirmed)
            }
            throw error
        }
    }

    @MainActor private func verifyShareState(for copy: PreparedCopy) throws {
        try Task.checkCancellation()
        guard sharedCopy == copy, verifiedCopy == copy else { throw CancellationError() }
    }

    @MainActor private func watchCopySession() async {
        guard let client = try? CosignBackend.client else { return }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let active = EmailAuthService.activeRecoveryIdentity
            guard active != observedSession else { continue }
            observedSession = active
            resetCopy()
        }
    }

    private func resetCopy() {
        cancelPreparation()
        sharedCopy = nil
        removeTemporaryCopy()
        errorMessage = nil
    }

    private func cancelPreparation() {
        preparationID = nil
        preparationTask?.cancel()
        preparationTask = nil
    }

    private func removeTemporaryCopy() {
        SignedDealContractPDFFileStore.remove(preparedCopy?.url)
        preparedCopy = nil
    }

    private func finishShare(_ copy: PreparedCopy, error: SignedDealContractCopyError? = nil) {
        guard preparedCopy == copy else { return }
        if sharedCopy == copy { sharedCopy = nil }
        removeTemporaryCopy()
        errorMessage = error?.errorDescription
    }
}

enum DeferredShareItemProvider {
    static func make(
        filename: String, contentType: UTType,
        authorizeDelivery: @escaping @MainActor @Sendable () throws -> Void = {},
        loadData: @escaping @MainActor @Sendable () async throws -> Data
    ) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = filename
        provider.registerDataRepresentation(forTypeIdentifier: contentType.identifier, visibility: .all) { complete in
            let progress = Progress(totalUnitCount: 1)
            let task = Task { @MainActor in
                defer {
                    progress.cancellationHandler = nil
                    progress.completedUnitCount = 1
                }
                do {
                    let data = try await loadData()
                    try Task.checkCancellation()
                    try authorizeDelivery()
                    complete(data, nil)
                } catch {
                    complete(nil, error)
                }
            }
            progress.cancellationHandler = { task.cancel() }
            return progress
        }
        return provider
    }
}

private struct SignedDealContractActivitySheet: UIViewControllerRepresentable {
    let filename: String
    let authorizeDelivery: @MainActor @Sendable () throws -> Void
    let loadPDF: @MainActor @Sendable () async throws -> Data
    let onComplete: @MainActor () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let provider = DeferredShareItemProvider.make(
            filename: filename, contentType: .pdf, authorizeDelivery: authorizeDelivery, loadData: loadPDF
        )
        let items = UIActivityItemsConfiguration(itemProviders: [provider])
        let controller = UIActivityViewController(activityItemsConfiguration: items)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in onComplete() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private enum SignedDealContractPDFRenderer {
    private static let pageSize = CGRect(x: 0, y: 0, width: 612, height: 792)

    static func write(
        _ record: SignedDealContractRecord,
        deliverableTitles: [UUID: String]
    ) throws -> URL {
        guard record.isValid else { throw SignedDealContractCopyError.invalidRecord }

        let text = NSMutableAttributedString(string: "")
        append("COSIGN · SIGNED CAMPAIGN AGREEMENT\n", font: .systemFont(ofSize: 18, weight: .bold), to: text)
        append("Deal \(record.deal_id.uuidString)\nVersion \(record.contract_version) · \(record.contract_state) · \(record.deal_stage)\nPolicy \(record.signing_policy_version) · Template \(record.legal_template_version)\n\n",
               font: .systemFont(ofSize: 9), color: .darkGray, to: text)
        append("Agreement\n", font: .systemFont(ofSize: 13, weight: .bold), to: text)
        append(record.legal_template + "\n\n", font: .systemFont(ofSize: 10), to: text)
        append("Campaign and commercial terms\n", font: .systemFont(ofSize: 13, weight: .bold), to: text)
        for (label, value) in try commercialTermsFields(
            record.commercial_terms_json,
            deliverableTitles: deliverableTitles
        ) {
            append("\(label)\n", font: .systemFont(ofSize: 8, weight: .semibold), color: .darkGray, to: text)
            append("\(value)\n\n", font: .systemFont(ofSize: 10), to: text)
        }
        append("Signing consent\n", font: .systemFont(ofSize: 13, weight: .bold), to: text)
        append(record.consent_statement + "\n\n", font: .systemFont(ofSize: 10), to: text)
        append("Brand signature\n\(record.brand_signature_value) · \(record.brand_signature_kind)\nSigned at \(record.brand_signed_at)\nEvidence SHA-256 \(record.brand_signature_sha256)\n\n",
               font: .systemFont(ofSize: 10), to: text)
        append("Creator signature\n\(record.creator_signature_value) · \(record.creator_signature_kind)\nSigned at \(record.creator_signed_at)\nEvidence SHA-256 \(record.creator_signature_sha256)\n\n",
               font: .systemFont(ofSize: 10), to: text)
        append("Terms SHA-256 \(record.terms_sha256)\nLegal template SHA-256 \(record.legal_template_sha256)\nConsent SHA-256 \(record.consent_statement_sha256)\n",
               font: .systemFont(ofSize: 8, weight: .medium), color: .darkGray, to: text)

        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let renderer = UIGraphicsPDFRenderer(bounds: pageSize)
        var location = 0
        let data = renderer.pdfData { context in
            while location < text.length {
                context.beginPage()
                let graphics = context.cgContext
                graphics.saveGState()
                graphics.textMatrix = .identity
                graphics.translateBy(x: 0, y: pageSize.height)
                graphics.scaleBy(x: 1, y: -1)
                let path = CGPath(rect: CGRect(x: 48, y: 42, width: 516, height: 708), transform: nil)
                let frame = CTFramesetterCreateFrame(
                    framesetter,
                    CFRange(location: location, length: 0),
                    path,
                    nil
                )
                CTFrameDraw(frame, graphics)
                let visible = CTFrameGetVisibleStringRange(frame)
                location += visible.length
                graphics.restoreGState()
                if visible.length == 0 { break }
            }
        }
        guard location == text.length, data.count > 500 else {
            throw SignedDealContractCopyError.exportFailed
        }
        return try SignedDealContractPDFFileStore.write(
            data,
            dealID: record.deal_id,
            contractVersion: record.contract_version
        )
    }

    private static func commercialTermsFields(
        _ rawJSON: String,
        deliverableTitles: [UUID: String]
    ) throws -> [(String, String)] {
        let terms: DealContractCommercialTerms
        do {
            terms = try JSONDecoder().decode(
                DealContractCommercialTerms.self,
                from: Data(rawJSON.utf8)
            )
        } catch {
            throw SignedDealContractCopyError.invalidRecord
        }

        var fields: [(String, String)] = []
        func add(_ label: String, _ value: String?) {
            guard let value else { return }
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            fields.append((label, cleaned))
        }

        add("Campaign", terms.title)
        if let campaignID = terms.campaign_id {
            add("Campaign ID", campaignID.uuidString.lowercased())
        }
        add("Campaign format", terms.kind)
        if let version = terms.campaign_version { add("Campaign version", String(version)) }
        add("Brief", terms.brief)
        add("Requirements", terms.requirements)
        add("Deliverables", terms.deliverables_summary)
        add("Usage rights", terms.rights_summary)
        add("Creator account requirements", terms.account_requirements)
        if let amount = terms.flat_pay_minor {
            let currency = try SignedDealContractCurrencyPolicy.requireCode(terms.currency_code)
            add("Flat compensation", formattedMinorAmount(amount, currencyCode: currency)
                ?? "\(amount) minor units (\(currency))")
        } else if let currency = terms.currency_code {
            add("Campaign currency", try SignedDealContractCurrencyPolicy.requireCode(currency))
        }
        add("Commission", terms.commission_terms)
        add("Product terms", terms.product_terms)
        add("Reimbursement", terms.reimbursement_terms)
        add("Due date", terms.due_at)

        if let details = terms.category_details {
            add("Product", details.product_name)
            add("Product link", details.shop_product_url)
            add("Product video", details.product_video_url)
            add("Posting model", details.posting_model)
            add("Required platform", details.required_platform)
            add("Category usage terms", details.usage_terms)
            add("Creative scope", details.creative_scope)
            if let count = details.revision_rounds { add("Revision rounds", String(count)) }
            if let minimum = details.follower_minimum { add("Follower minimum", String(minimum)) }
            add("Minimum account age", details.account_age_minimum)
            if let budget = details.planned_ad_budget_minor {
                guard budget >= 0 else {
                    throw SignedDealContractCopyError.invalidRecord
                }
                let currency = try SignedDealContractCurrencyPolicy.requireCode(
                    details.ad_budget_currency_code
                )
                add("Planned ad budget", formattedMinorAmount(budget, currencyCode: currency)
                    ?? "\(budget) minor units (\(currency))")
            }
            add("Creator account setup", details.creator_account_setup)
        }

        if let selectedAccounts = terms.selected_accounts, !selectedAccounts.isEmpty {
            let accounts = selectedAccounts.sorted { $0.position < $1.position }.map { account in
                let handle = account.display_handle?.trimmingCharacters(in: .whitespacesAndNewlines)
                return [account.platform, handle].compactMap { $0 }.filter { !$0.isEmpty }
                    .joined(separator: " · ")
            }.filter { !$0.isEmpty }
            add("Selected Creator accounts", accounts.joined(separator: "\n"))
        }

        if let examples = terms.examples, !examples.isEmpty {
            let references = examples.sorted { $0.position < $1.position }.map { example in
                let note = example.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                let url = example.reference_url?.trimmingCharacters(in: .whitespacesAndNewlines)
                return [note, url].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
            }.filter { !$0.isEmpty }
            add("Campaign examples", references.joined(separator: "\n"))
        }

        if let imageCount = terms.shop_images?.count, imageCount > 0 {
            add("Campaign product images", "\(imageCount) image(s) are included in the pinned campaign record.")
        }

        if let draftTerms = terms.draft_terms {
            if let schedule = draftTerms.payment_schedule {
                add("Payment schedule", BrandContractPaymentSchedule(rawValue: schedule)?.title ?? schedule)
            }
            if let installments = draftTerms.payment_installments, !installments.isEmpty {
                let currency = try SignedDealContractCurrencyPolicy.requireCode(terms.currency_code)
                guard BrandContractInstallmentPlanRules.isValid(
                    installments,
                    schedule: draftTerms.payment_schedule.flatMap(BrandContractPaymentSchedule.init(rawValue:)),
                    totalMinor: terms.flat_pay_minor,
                    availableDeliverableIDs: Set(deliverableTitles.keys)
                ) else {
                    throw SignedDealContractCopyError.deliverablesUnavailable
                }
                let rows = try installments.sorted { $0.sequence < $1.sequence }.map { installment in
                    let amount = formattedMinorAmount(
                        installment.amount_minor,
                        currencyCode: currency
                    ) ?? "\(installment.amount_minor) minor units (\(currency))"
                    var line = "Installment \(installment.sequence): \(amount), due \(installment.due_on)"
                    if !installment.deliverable_ids.isEmpty {
                        let assignedTitles = installment.deliverable_ids.compactMap {
                            deliverableTitles[$0]
                        }
                        guard assignedTitles.count == installment.deliverable_ids.count else {
                            throw SignedDealContractCopyError.deliverablesUnavailable
                        }
                        line += "\nAssigned work: " + assignedTitles.joined(separator: ", ")
                    }
                    return line
                }
                add("Installment plan", rows.joined(separator: "\n\n"))
            }
            add("Additional terms", draftTerms.additional_terms)
        }

        guard !fields.isEmpty else { throw SignedDealContractCopyError.invalidRecord }
        return fields
    }

    private static func formattedMinorAmount(_ amount: Int64, currencyCode: String) -> String? {
        guard let digits = CosignCurrencyRules.fractionDigits(for: currencyCode) else { return nil }
        var divisor = Decimal(1)
        for _ in 0..<digits { divisor *= 10 }
        guard divisor != 0 else { return nil }
        let value = Decimal(amount) / divisor
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode.uppercased()
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSDecimalNumber(decimal: value))
    }

    private static func append(
        _ value: String,
        font: UIFont,
        color: UIColor = .black,
        to document: NSMutableAttributedString
    ) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacing = 6
        style.lineBreakMode = .byCharWrapping
        document.append(NSAttributedString(string: value, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ]))
    }
}
