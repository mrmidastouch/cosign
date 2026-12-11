import Foundation
import Security
import Supabase
import SwiftUI

enum ContentSafetyReportKind: String, Codable, Sendable {
    case profile, campaign
    case friendMessage = "friend_message"
    case dealMessage = "deal_message"
    case campaignMessage = "campaign_message"

    var isPublicContent: Bool { self == .profile || self == .campaign }

    var title: String {
        switch self {
        case .profile: "Report profile"
        case .campaign: "Report campaign"
        case .friendMessage, .dealMessage, .campaignMessage: "Report message"
        }
    }
}

struct ContentSafetyReportTarget: Codable, Equatable, Identifiable, Sendable {
    let kind: ContentSafetyReportKind
    let ownerID: UUID
    let contentID: UUID
    let contextID: UUID?
    let version: Int?

    var id: UUID { contentID }

    var isValid: Bool {
        switch kind {
        case .profile: contextID == nil && version == nil
        case .campaign: contextID == nil && (1...Int(Int32.max)).contains(version ?? 0)
        case .friendMessage, .dealMessage, .campaignMessage: contextID != nil && version == nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, ownerID, contentID, contextID, messageID, threadID, version
    }

    init(kind: ContentSafetyReportKind, ownerID: UUID, contextID: UUID, messageID: UUID) {
        self.kind = kind
        self.ownerID = ownerID
        self.contextID = contextID
        contentID = messageID
        version = nil
    }

    init(ownerID: UUID, profileID: UUID) {
        kind = .profile
        self.ownerID = ownerID
        contentID = profileID
        contextID = nil
        version = nil
    }

    init(ownerID: UUID, campaignID: UUID, publishedVersion: Int) {
        kind = .campaign
        self.ownerID = ownerID
        contentID = campaignID
        contextID = nil
        version = publishedVersion
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ownerID = try values.decode(UUID.self, forKey: .ownerID)
        if values.contains(.kind) {
            kind = try values.decode(ContentSafetyReportKind.self, forKey: .kind)
            contentID = try values.decode(UUID.self, forKey: kind.isPublicContent ? .contentID : .messageID)
            contextID = try values.decodeIfPresent(UUID.self, forKey: .contextID)
            version = try values.decodeIfPresent(Int.self, forKey: .version)
        } else {
            kind = .friendMessage
            contentID = try values.decode(UUID.self, forKey: .messageID)
            contextID = try values.decode(UUID.self, forKey: .threadID)
            version = nil
        }
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: values, debugDescription: "Invalid safety report target")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(ownerID, forKey: .ownerID)
        if kind == .friendMessage {
            // Keep previously saved reports readable across app versions.
            try values.encode(contentID, forKey: .messageID)
            try values.encode(contextID, forKey: .threadID)
        } else {
            try values.encode(kind, forKey: .kind)
            try values.encode(contentID, forKey: kind.isPublicContent ? .contentID : .messageID)
            try values.encodeIfPresent(contextID, forKey: .contextID)
            try values.encodeIfPresent(version, forKey: .version)
        }
    }
}

enum ContentSafetyReportReason: String, Codable, CaseIterable, Identifiable, Sendable {
    case harassment, spam, impersonation, other
    case unsafeContent = "unsafe_content"

    var id: Self { self }

    var title: String {
        switch self {
        case .harassment: "Harassment"
        case .spam: "Spam"
        case .impersonation: "Impersonation"
        case .unsafeContent: "Unsafe content"
        case .other: "Other"
        }
    }
}

struct ContentSafetyReportAttempt: Codable, Equatable, Sendable {
    let target: ContentSafetyReportTarget
    let requestID: UUID
    let reason: ContentSafetyReportReason
    let details: String

    var isValid: Bool {
        target.isValid && details == details.trimmingCharacters(in: .whitespacesAndNewlines)
            && (1...1_200).contains(details.unicodeScalars.count)
    }
}

enum ContentSafetyReportStoreError: Error {
    case invalidAttempt
    case unavailable(OSStatus)
}

// Scope the saved report to its backend, signed-in owner, and exact content.
@MainActor
enum ContentSafetyReportStore {
    private static func query(for target: ContentSafetyReportTarget) throws -> [String: Any] {
        guard target.isValid, let backend = CosignBackend.authBackendURL else {
            throw ContentSafetyReportStoreError.invalidAttempt
        }
        let isFriendMessage = target.kind == .friendMessage
        let service: String
        var accountParts = [backend.absoluteString, target.ownerID.uuidString]
        if target.kind.isPublicContent {
            service = "com.cosign.public-content-safety-report"
            accountParts += [target.kind.rawValue, target.contentID.uuidString]
            if let version = target.version { accountParts.append(String(version)) }
        } else {
            guard let contextID = target.contextID else { throw ContentSafetyReportStoreError.invalidAttempt }
            service = isFriendMessage ? "com.cosign.creator-friend-message-report" : "com.cosign.message-safety-report"
            accountParts += [contextID.uuidString, target.contentID.uuidString]
            if !isFriendMessage { accountParts.append(target.kind.rawValue) }
        }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: accountParts.joined(separator: "|")]
    }

    static func load(for target: ContentSafetyReportTarget) throws -> ContentSafetyReportAttempt? {
        var request = try query(for: target)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ContentSafetyReportStoreError.unavailable(status) }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(ContentSafetyReportAttempt.self, from: data),
              attempt.target == target, attempt.isValid else {
            throw ContentSafetyReportStoreError.invalidAttempt
        }
        return attempt
    }

    static func save(_ attempt: ContentSafetyReportAttempt) throws {
        guard attempt.isValid else { throw ContentSafetyReportStoreError.invalidAttempt }
        var item = try query(for: attempt.target)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess { return }
        if status == errSecDuplicateItem, try load(for: attempt.target) == attempt { return }
        throw ContentSafetyReportStoreError.unavailable(status)
    }

    static func clear(_ attempt: ContentSafetyReportAttempt) throws {
        guard let saved = try load(for: attempt.target) else { return }
        guard saved == attempt else { throw ContentSafetyReportStoreError.invalidAttempt }
        let base = try query(for: attempt.target)
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ContentSafetyReportStoreError.unavailable(status)
        }
    }
}

private enum ContentSafetyReportServiceError: Error {
    case invalidAttempt
    case ownerChanged
}

struct ContentSafetyReportSubmitParameters: Encodable {
    let p_kind: String
    let p_content_id: UUID
    let p_context_id: UUID?
    let p_version: Int?
    let p_category: String
    let p_details: String
    let p_request_id: UUID

    init(attempt: ContentSafetyReportAttempt) {
        p_kind = attempt.target.kind.rawValue
        p_content_id = attempt.target.contentID
        p_context_id = attempt.target.contextID
        p_version = attempt.target.version
        p_category = attempt.reason.rawValue
        p_details = attempt.details
        p_request_id = attempt.requestID
    }

    private enum CodingKeys: String, CodingKey {
        case p_kind, p_content_id, p_context_id, p_version, p_category, p_details, p_request_id
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(p_kind, forKey: .p_kind)
        try values.encode(p_content_id, forKey: .p_content_id)
        try values.encode(p_context_id, forKey: .p_context_id)
        try values.encode(p_version, forKey: .p_version)
        try values.encode(p_category, forKey: .p_category)
        try values.encode(p_details, forKey: .p_details)
        try values.encode(p_request_id, forKey: .p_request_id)
    }
}

enum ContentSafetyReportService {
    private struct ReceiptParameters: Encodable {
        let p_request_id: UUID
    }

    static var currentOwnerID: UUID? {
        try? CosignBackend.client.auth.currentSession?.user.id
    }

    static func reportContent(_ attempt: ContentSafetyReportAttempt) async throws -> UUID {
        guard attempt.isValid else { throw ContentSafetyReportServiceError.invalidAttempt }
        return try await request(
            "submit_content_safety_report",
            params: ContentSafetyReportSubmitParameters(attempt: attempt),
            expectedOwnerID: attempt.target.ownerID
        )
    }

    static func reportReceipt(_ attempt: ContentSafetyReportAttempt) async throws -> UUID? {
        guard attempt.isValid else { throw ContentSafetyReportServiceError.invalidAttempt }
        return try await request(
            "get_my_content_report_receipt",
            params: ReceiptParameters(p_request_id: attempt.requestID),
            expectedOwnerID: attempt.target.ownerID
        )
    }

    private static func request<Parameters: Encodable, Result: Decodable>(
        _ function: String, params: Parameters, expectedOwnerID: UUID
    ) async throws -> Result {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID, currentOwnerID == expectedOwnerID else {
            throw ContentSafetyReportServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        try Task.checkCancellation()
        let result: Result = try await requestClient.rpc(function, params: params).execute().value
        guard currentOwnerID == expectedOwnerID else {
            throw ContentSafetyReportServiceError.ownerChanged
        }
        return result
    }
}

struct MessageSafetyReportAction: ViewModifier {
    let available: Bool
    let open: () -> Void

    func body(content: Content) -> some View {
        if available {
            content
                .contextMenu {
                    Button("Report message", systemImage: "flag", action: open)
                }
                .accessibilityAction(named: Text("Report message"), open)
        } else {
            content
        }
    }
}

enum PublicSafetyReportContent: Equatable {
    case profile(UUID)
    case campaign(UUID, version: Int)

    func target(ownerID: UUID) -> ContentSafetyReportTarget {
        switch self {
        case .profile(let id): ContentSafetyReportTarget(ownerID: ownerID, profileID: id)
        case .campaign(let id, let version):
            ContentSafetyReportTarget(ownerID: ownerID, campaignID: id, publishedVersion: version)
        }
    }
}

struct PublicContentSafetyReportButton: View {
    let content: PublicSafetyReportContent

    @Environment(\.scenePhase) private var scenePhase
    @State private var ownerID: UUID?
    @State private var presentedTarget: ContentSafetyReportTarget?

    var body: some View {
        if CosignBackend.publicContentReportingEnabled {
            VStack(alignment: .leading, spacing: 0) {
                if let ownerID, ContentSafetyReportService.currentOwnerID == ownerID {
                    let target = content.target(ownerID: ownerID)
                    if target.isValid {
                        Button {
                            guard ContentSafetyReportService.currentOwnerID == ownerID else { return }
                            presentedTarget = target
                        } label: {
                            Label(target.kind.title, systemImage: "flag")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("content-safety-report.open.\(target.kind.rawValue)")
                    }
                }
            }
            .task { await observeAuth() }
            .onChange(of: content) { _, _ in presentedTarget = nil }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { presentedTarget = nil }
            }
            .sheet(item: $presentedTarget) { target in
                ContentSafetyReportSheet(target: target)
            }
        }
    }

    @MainActor private func observeAuth() async {
        guard let client = try? CosignBackend.client else { return }
        ownerID = ContentSafetyReportService.currentOwnerID
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwner = session?.user.id
            if ownerID != nextOwner { presentedTarget = nil }
            ownerID = nextOwner
        }
    }
}

struct ContentSafetyReportSheet: View {
    let target: ContentSafetyReportTarget

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var reason: ContentSafetyReportReason
    @State private var details = ""
    @State private var savedAttempt: ContentSafetyReportAttempt?
    @State private var checking = true
    @State private var sending = false
    @State private var recoveryBlocked = false
    @State private var submitted = false
    @State private var error: String?
    @State private var submissionID: UUID?
    @State private var startedSubmissionID: UUID?

    init(target: ContentSafetyReportTarget) {
        self.target = target
        _reason = State(initialValue: target.kind.isPublicContent ? .unsafeContent : .harassment)
    }

    private var identifier: String {
        switch target.kind {
        case .friendMessage: "creator.friend-message-report"
        case .profile, .campaign: "content-safety-report"
        case .dealMessage, .campaignMessage: "message-safety-report"
        }
    }
    private var trimmedDetails: String { details.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canEdit: Bool { !checking && !sending && !recoveryBlocked && savedAttempt == nil }
    private var canSend: Bool {
        !submitted && !checking && !sending && !recoveryBlocked
            && (savedAttempt != nil || (1...1_200).contains(trimmedDetails.unicodeScalars.count))
    }

    var body: some View {
        NavigationStack {
            Form {
                if submitted {
                    Label("Report sent to Cosign", systemImage: "checkmark.circle")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Report sent to Cosign")
                        .accessibilityIdentifier("\(identifier).sent")
                } else {
                    Picker("Reason", selection: $reason) {
                        ForEach(ContentSafetyReportReason.allCases) { reason in
                            Text(reason.title).tag(reason)
                        }
                    }
                    .disabled(!canEdit)
                    Section("Details") {
                        TextField("Describe the concern", text: $details, axis: .vertical)
                            .lineLimit(3...6)
                            .accessibilityIdentifier("\(identifier).details")
                            .disabled(!canEdit)
                        Text("Reports are private. Don’t include passwords or payment details.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if checking { ProgressView("Checking for a saved report…") }
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(CosignTheme.errorColor(isDark: colorScheme == .dark))
                            .accessibilityIdentifier("\(identifier).error")
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
            }
            .navigationTitle(target.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(submitted ? "Done" : "Cancel") { dismiss() }
                        .disabled(sending)
                }
                if !submitted {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(sending ? "Sending…" : savedAttempt == nil ? "Send report" : "Retry report") {
                            submissionID = UUID()
                        }
                        .disabled(!canSend)
                        .accessibilityIdentifier("\(identifier).send")
                    }
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .task { await restore() }
        .task(id: submissionID) { [submissionID] in
            guard let submissionID, submissionID != startedSubmissionID, !Task.isCancelled else { return }
            startedSubmissionID = submissionID
            await submit()
        }
    }

    @MainActor private func restore() async {
        defer { checking = false }
        guard verifyOwner() else { return }
        do {
            savedAttempt = try ContentSafetyReportStore.load(for: target)
        } catch {
            recoveryBlocked = true
            self.error = "The saved report couldn’t be read. Close this form and try again."
            return
        }
        guard let savedAttempt else { return }
        reason = savedAttempt.reason
        details = savedAttempt.details
        do {
            if try await ContentSafetyReportService.reportReceipt(savedAttempt) != nil {
                finish(savedAttempt)
            } else if verifyOwner() {
                error = "Report status is unconfirmed. Retry the saved report."
            }
        } catch {
            if verifyOwner() { self.error = "The report status couldn’t be checked. Try again." }
        }
    }

    @MainActor private func submit() async {
        guard canSend, !Task.isCancelled, verifyOwner() else { return }
        sending = true
        error = nil
        defer { sending = false }
        let attempt: ContentSafetyReportAttempt
        if let savedAttempt {
            attempt = savedAttempt
            do {
                if try await ContentSafetyReportService.reportReceipt(attempt) != nil {
                    finish(attempt)
                    return
                }
            } catch {
                if verifyOwner() { self.error = "The report status couldn’t be checked. Try again." }
                return
            }
        } else {
            attempt = ContentSafetyReportAttempt(
                target: target, requestID: UUID(), reason: reason, details: trimmedDetails
            )
            do {
                try ContentSafetyReportStore.save(attempt)
                savedAttempt = attempt
            } catch {
                recoveryBlocked = true
                self.error = "The report couldn't be saved on this device. Close this form and try again."
                return
            }
        }
        guard verifyOwner(), !Task.isCancelled else { return }
        do {
            _ = try await ContentSafetyReportService.reportContent(attempt)
            finish(attempt)
        } catch let rejection as PostgrestError
            where ["22023", "42501", "23505", "54000", "PGRST202"].contains(rejection.code)
                || (rejection.code == "40001" && rejection.message == "content_report_campaign_changed") {
            guard verifyOwner() else { return }
            do {
                try ContentSafetyReportStore.clear(attempt)
                savedAttempt = nil
                switch rejection.code {
                case "54000": error = "You’ve reached today’s report limit. Try again tomorrow."
                case "PGRST202":
                    error = target.kind == .friendMessage
                        ? "Message reporting is unavailable. Use Report Creator in Conversation options."
                        : "Reporting is unavailable. Contact Cosign Support for help."
                case "42501":
                    error = target.kind.isPublicContent
                        ? "You can only report publicly available content from another account."
                        : "This message is no longer available to report."
                case "40001":
                    recoveryBlocked = true
                    error = "The published brief changed. Close this form and reload the campaign before reporting it."
                default: error = "The report couldn’t be accepted. Check the details and try again."
                }
            } catch {
                self.error = "The device couldn’t clear this report. Close this form and try again."
            }
        } catch {
            guard verifyOwner(), !Task.isCancelled else { return }
            if (try? await ContentSafetyReportService.reportReceipt(attempt)) != nil {
                finish(attempt)
            } else if verifyOwner() {
                self.error = "Report status is unconfirmed. Retry the saved report."
            }
        }
    }

    @MainActor private func verifyOwner() -> Bool {
        guard ContentSafetyReportService.currentOwnerID == target.ownerID else {
            recoveryBlocked = true
            error = "Your account changed. Close and reopen this report."
            return false
        }
        return true
    }

    @MainActor private func finish(_ attempt: ContentSafetyReportAttempt) {
        guard verifyOwner(), !Task.isCancelled, savedAttempt == attempt else { return }
        do {
            try ContentSafetyReportStore.clear(attempt)
            savedAttempt = nil
            submitted = true
            error = nil
        } catch {
            self.error = "Report sent. Retry once to clear its saved confirmation."
        }
    }
}
