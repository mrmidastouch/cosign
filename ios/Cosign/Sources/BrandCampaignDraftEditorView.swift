import Foundation
import PhotosUI
import Supabase
import SwiftUI
import UIKit

enum CampaignEditorURLRules {
    static func isValidHTTPURL(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              URL(string: value) != nil else { return false }
        return true
    }

    static func optionalHTTPURLIssue(_ raw: String, label: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard isValidHTTPURL(value) else {
            return "\(label) must be an HTTP or HTTPS link."
        }
        return nil
    }
}

enum UGCCampaignPostingModelSuggestion: String, CaseIterable, Identifiable {
    case existingCreatorAccount = "Creator posts to an existing account"
    case newCampaignAccount = "Creator creates a new account for this campaign"
    case brandAuthorizedAccount = "Creator posts from a Brand-authorized account"
    case contentDeliveryOnly = "Creator delivers content without posting"

    var id: Self { self }
}

enum CampaignEditorAuthContextPolicy {
    static func didChangeIdentity(previousOwnerID: UUID?, nextOwnerID: UUID?) -> Bool {
        previousOwnerID != nextOwnerID
    }
}

enum CampaignEditorAmountRules {
    static func minorAmount(_ raw: String, currency: String, label: String) throws -> Int? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        guard let digits = CosignCurrencyRules.fractionDigits(for: currency) else {
            throw CampaignEditorError.invalid(
                "Enter a supported ISO currency code for \(label.lowercased())."
            )
        }
        let pattern = digits == 0 ? "^[0-9]+$" : "^[0-9]+(\\.[0-9]{1,\(digits)})?$"
        guard value.range(of: pattern, options: .regularExpression) != nil else {
            throw CampaignEditorError.invalid(
                "\(label) must use at most \(digits) decimal places."
            )
        }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = Int(parts[0]) else {
            throw CampaignEditorError.invalid("\(label) is too large.")
        }
        let factor = Int(pow(10.0, Double(digits)))
        let (scaled, overflow) = whole.multipliedReportingOverflow(by: factor)
        let fraction = parts.count == 2
            ? Int(String(parts[1]).padding(toLength: digits, withPad: "0", startingAt: 0)) ?? 0
            : 0
        let (result, addedOverflow) = scaled.addingReportingOverflow(fraction)
        guard !overflow, !addedOverflow else {
            throw CampaignEditorError.invalid("\(label) is too large.")
        }
        return result
    }

    static func readinessIssue(amount: String, currencyCode: String) -> String? {
        let currency = currencyCode.trimmingCharacters(in: .whitespaces).uppercased()
        guard CosignCurrencyRules.fractionDigits(for: currency) != nil else {
            return "Enter a supported ISO payout currency, such as USD."
        }
        do {
            _ = try minorAmount(amount, currency: currency, label: "Flat payout")
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

enum CampaignMetaAdsBudgetRules {
    static func readinessIssue(amount: String, currencyCode: String) -> String? {
        let currency = currencyCode.trimmingCharacters(in: .whitespaces).uppercased()
        guard CosignCurrencyRules.fractionDigits(for: currency) != nil else {
            return "Enter a supported ISO ad budget currency, such as USD."
        }
        do {
            _ = try CampaignEditorAmountRules.minorAmount(
                amount, currency: currency, label: "Planned ad budget"
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

enum CampaignMetaAdsGoalRules {
    static func readinessIssue(goal: String) -> String? {
        guard !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Describe the campaign goal."
        }
        return nil
    }
}

enum UGCCreatorAccountRequirementRules {
    private static let accountAgeOptions: Set<String> = [
        "none", "3_months", "6_months", "1_year"
    ]

    static func issue(
        accountSetup: String,
        followerMinimum: String,
        accountAgeMinimum: String,
        requireComplete: Bool = true
    ) -> String? {
        let knownSetup = accountSetup == "new_account" || accountSetup == "existing_account"
        if !knownSetup && (requireComplete || !accountSetup.isEmpty) {
            return "Choose whether the Creator uses a new or existing account."
        }
        let followers = followerMinimum.trimmingCharacters(in: .whitespacesAndNewlines)
        if !followers.isEmpty {
            guard followers.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let count = Int(followers), (0...100_000_000).contains(count) else {
                return "Follower minimum must be a whole number from 0 to 100,000,000."
            }
        }
        if accountSetup == "existing_account" {
            guard accountAgeMinimum.isEmpty && !requireComplete ||
                    accountAgeOptions.contains(accountAgeMinimum) else {
                return "Choose the minimum age for an existing account."
            }
        } else if !accountAgeMinimum.isEmpty {
            return "Account age applies only when the Creator uses an existing account."
        }
        return nil
    }
}

enum CampaignPublicationReconciliation {
    enum Resolution: Equatable {
        case sameVersionAlreadyLive
        case newerVersionAlreadyLive
        case notConfirmed
    }

    static func resolve(
        expectedVersion: Int,
        state: String?,
        publishedVersion: Int?
    ) -> Resolution {
        guard expectedVersion > 0, state == "published",
              let publishedVersion, publishedVersion > 0 else {
            return .notConfirmed
        }
        if publishedVersion == expectedVersion { return .sameVersionAlreadyLive }
        if publishedVersion > expectedVersion { return .newerVersionAlreadyLive }
        return .notConfirmed
    }

    static func acceptsReceiptReadback(
        receiptVersion: Int, displayedVersion: Int?, state: String, publishedVersion: Int?
    ) -> Bool {
        guard receiptVersion > 0, let publishedVersion else { return false }
        return (state == "published" || state == "paused" || isEnded(state))
            && publishedVersion >= max(receiptVersion, displayedVersion ?? 0)
    }

    static func isEnded(_ state: String) -> Bool {
        ["filled_or_closed", "archived", "removed"].contains(state)
    }

    static func receiptMessage(
        receiptVersion: Int, state: String, publishedVersion: Int, inviteOnly: Bool
    ) -> String {
        if state == "paused" {
            return "Version \(receiptVersion) was published. The listing is now paused at version \(publishedVersion)."
        }
        if state != "published" {
            return "Version \(receiptVersion) was published. This listing has ended and can’t be edited."
        }
        if publishedVersion > receiptVersion {
            return "Version \(receiptVersion) was published. Version \(publishedVersion) is now live."
        }
        return inviteOnly
            ? "Version \(receiptVersion) is live for invitations. Existing invitations and deals keep their saved version."
            : "Version \(receiptVersion) is live."
    }
}

private enum CampaignListingReceipt {
    case publication(Int)
    case intake(Int)

    var version: Int {
        switch self {
        case .publication(let version), .intake(let version): version
        }
    }

    func message(state: String, currentVersion: Int, intake: CosignApplicationIntake?, inviteOnly: Bool) -> String {
        switch self {
        case .publication:
            CampaignPublicationReconciliation.receiptMessage(
                receiptVersion: version, state: state, publishedVersion: currentVersion, inviteOnly: inviteOnly
            )
        case .intake:
            CampaignIntakeReceiptPresentation.message(
                version: version, currentVersion: currentVersion, state: state, intake: intake
            )
        }
    }
}

private struct CampaignEditorExample: Codable, Equatable {
    var url = ""
    var note = ""
}

private struct CampaignEditorForm: Codable, Equatable {
    var title = ""
    var brief = ""
    var requirements = ""
    var deliverablesSummary = ""
    var rightsSummary = ""
    var accountRequirements = ""
    var flatPay = ""
    var currencyCode = "USD"
    var commissionTerms = ""
    var productTerms = ""
    var reimbursementTerms = ""
    var deliverableItems: [CampaignDeliverableDefinition] = []
    var requiredTwoAccountPlatforms: [CosignSocialPlatform] = []
    var hasDueDate = false
    var dueDate = Date()
    var examples = Array(repeating: CampaignEditorExample(), count: 3)
    var productName = ""
    var shopProductURL = ""
    var productVideoURL = ""
    var productImagePaths: [String] = []
    var postingModel = ""
    var requiredPlatform = ""
    var usageTerms = ""
    var revisionRounds = ""
    var creatorAccountSetup = ""
    var followerMinimum = ""
    var accountAgeMinimum = ""
    var creativeScope = ""
    var plannedAdBudget = ""
    var adBudgetCurrencyCode = "USD"

    init() {}

    init(snapshot: CampaignSnapshot, financialTerms: CampaignFinancialTerms) {
        self.init()
        let version = snapshot.version
        title = version.title ?? ""
        brief = version.brief ?? ""
        requirements = version.requirements ?? ""
        deliverablesSummary = version.deliverables_summary ?? ""
        deliverableItems = version.deliverable_items
        requiredTwoAccountPlatforms = version.required_two_account_platforms ?? []
        rightsSummary = version.rights_summary ?? ""
        accountRequirements = version.account_requirements ?? ""
        currencyCode = financialTerms.currency_code ?? "USD"
        flatPay = Self.majorAmount(financialTerms.flat_pay_minor, currency: currencyCode)
        commissionTerms = financialTerms.commission_terms ?? ""
        productTerms = financialTerms.product_terms ?? ""
        reimbursementTerms = financialTerms.reimbursement_terms ?? ""
        if let value = version.due_at,
           let parsed = Self.parseDate(value) {
            hasDueDate = true
            dueDate = parsed
        }
        for index in 0..<3 {
            if let example = snapshot.examples.first(where: { $0.position == index + 1 }) {
                examples[index] = CampaignEditorExample(
                    url: example.reference_url ?? "", note: example.note ?? ""
                )
            }
        }
        switch snapshot.details {
        case let .shop(details, images):
            productName = details?.product_name ?? ""
            shopProductURL = details?.shop_product_url ?? ""
            productVideoURL = details?.product_video_url ?? ""
            productImagePaths = images.sorted { $0.position < $1.position }.map(\.storage_path)
        case let .ugc(details):
            postingModel = details?.posting_model ?? ""
            requiredPlatform = details?.required_platform ?? ""
            usageTerms = details?.usage_terms ?? ""
            revisionRounds = details?.revision_rounds.map(String.init) ?? ""
            creatorAccountSetup = details?.creator_account_setup ?? ""
            followerMinimum = details?.follower_minimum.map(String.init) ?? ""
            accountAgeMinimum = details?.account_age_minimum ?? ""
        case let .metaAds(details):
            creativeScope = details?.creative_scope ?? ""
            adBudgetCurrencyCode = financialTerms.ad_budget_currency_code ?? "USD"
            plannedAdBudget = Self.majorAmount(financialTerms.planned_ad_budget_minor,
                                               currency: adBudgetCurrencyCode)
            usageTerms = details?.usage_terms ?? ""
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func majorAmount(_ minor: Int?, currency: String) -> String {
        guard let minor else { return "" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = CosignCurrencyRules.fractionDigits(for: currency) ?? 2
        let factor = Int(pow(10.0, Double(digits)))
        if digits == 0 { return String(minor) }
        return "\(minor / factor).\(String(format: "%0*d", digits, minor % factor))"
    }
}

private enum CampaignEditorError: LocalizedError {
    case invalid(String)
    case unexpectedVersion
    case accountChanged

    var errorDescription: String? {
        switch self {
        case let .invalid(message): message
        case .unexpectedVersion: "The server returned an unexpected campaign version."
        case .accountChanged: "Sign in with the Brand account that started this action to retry it."
        }
    }
}

enum CampaignEditorLoadErrorPresentation {
    static func message(for error: Error) -> String {
        if let campaignError = error as? CampaignEditorError {
            return campaignError.localizedDescription
        }
        if let snapshotError = error as? CampaignSnapshotServiceError {
            return snapshotError.localizedDescription
        }
        return "Campaign details couldn’t load. Try again."
    }
}

private enum CampaignEditorPayload {
    case shop(CampaignDraftContent, ShopCampaignDraftFields)
    case ugc(CampaignDraftContent, UGCCampaignDraftFields)
    case metaAds(CampaignDraftContent, MetaAdsCampaignDraftFields)
}

private enum CampaignEditorSection: Int, CaseIterable, Identifiable {
    case campaign
    case format
    case terms
    case creators
    case examples
    case review

    var id: Self { self }

    var title: String {
        switch self {
        case .campaign: "Details"
        case .format: "Production"
        case .terms: "Pay & deliverables"
        case .creators: "Creator requirements"
        case .examples: "References"
        case .review: "Review"
        }
    }
}

private struct CampaignEditorReadinessIssue: Identifiable {
    let message: String
    let section: CampaignEditorSection

    var id: String { message }
}

private struct CampaignEditorSaveAttempt {
    let actorID: UUID
    let campaignID: UUID
    let workspaceID: UUID
    let form: CampaignEditorForm
    let payload: CampaignEditorPayload
    let expectedVersion: Int
    let requestID: UUID
}

private struct PendingShopPhoto {
    let data: Data
    let plan: ShopMediaUploadPlan
    let actorID: UUID
    let workspaceID: UUID
    let replaceIndex: Int?
}

private struct CampaignPublicationAttempt {
    let actorID: UUID
    let campaignID: UUID
    let workspaceID: UUID
    let expectedVersion: Int
    let requestID: UUID
}

private struct CampaignIntakeAttempt {
    let actorID: UUID
    let campaignID: UUID
    let workspaceID: UUID
    let expectedPublishedVersion: Int
    let expectedIntake: CosignApplicationIntake
    let requestID: UUID
}

private enum CampaignEditorAttemptOperation: String, Codable, CaseIterable {
    case save
    case publication
    case intake
}

private struct StoredCampaignEditorAttempt: Codable, Equatable {
    let actorID: UUID
    let workspaceID: UUID
    let campaignID: UUID
    let kind: CosignCampaignType
    let operation: CampaignEditorAttemptOperation
    let requestID: UUID
    let expectedVersion: Int?
    let expectedPublishedVersion: Int?
    let expectedIntake: CosignApplicationIntake?
    let form: CampaignEditorForm?
}

private enum CampaignEditorAttemptStoreError: LocalizedError {
    case unavailable
    case differentAttempt

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "A previous campaign action couldn’t be recovered on this device. Retry loading this campaign."
        case .differentAttempt:
            "A different campaign action is still waiting for confirmation. Retry it before starting another."
        }
    }
}

private enum CampaignEditorAttemptStore {
    private static let directoryName = "CampaignEditorAttempts"

    private static func fileURL(
        actorID: UUID, workspaceID: UUID, campaignID: UUID,
        operation: CampaignEditorAttemptOperation, createDirectory: Bool
    ) throws -> URL {
        guard let root = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { throw CampaignEditorAttemptStoreError.unavailable }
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
        return folder.appendingPathComponent(operation.rawValue + ".json")
    }

    static func loadAll(
        actorID: UUID, workspaceID: UUID, campaignID: UUID
    ) throws -> [StoredCampaignEditorAttempt] {
        try CampaignEditorAttemptOperation.allCases.compactMap { operation in
            let url = try fileURL(
                actorID: actorID, workspaceID: workspaceID,
                campaignID: campaignID, operation: operation,
                createDirectory: false
            )
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            guard let data = try? Data(contentsOf: url),
                  let attempt = try? JSONDecoder().decode(StoredCampaignEditorAttempt.self, from: data),
                  attempt.actorID == actorID, attempt.workspaceID == workspaceID,
                  attempt.campaignID == campaignID, attempt.operation == operation else {
                throw CampaignEditorAttemptStoreError.unavailable
            }
            return attempt
        }
    }

    static func save(_ attempt: StoredCampaignEditorAttempt) throws {
        let url = try fileURL(
            actorID: attempt.actorID, workspaceID: attempt.workspaceID,
            campaignID: attempt.campaignID, operation: attempt.operation,
            createDirectory: true
        )
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url),
                  let existing = try? JSONDecoder().decode(StoredCampaignEditorAttempt.self, from: data),
                  existing == attempt else {
                throw CampaignEditorAttemptStoreError.differentAttempt
            }
            return
        }
        try JSONEncoder().encode(attempt).write(to: url, options: .atomic)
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
            try? FileManager.default.removeItem(at: url)
            throw CampaignEditorAttemptStoreError.unavailable
        }
    }

    static func clear(
        actorID: UUID, workspaceID: UUID, campaignID: UUID,
        operation: CampaignEditorAttemptOperation, requestID: UUID
    ) throws {
        let url = try fileURL(
            actorID: actorID, workspaceID: workspaceID,
            campaignID: campaignID, operation: operation,
            createDirectory: false
        )
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url),
                  let existing = try? JSONDecoder().decode(StoredCampaignEditorAttempt.self, from: data),
                  existing.requestID == requestID else {
                throw CampaignEditorAttemptStoreError.differentAttempt
            }
        }
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { /* already clear */ }
        catch { throw CampaignEditorAttemptStoreError.unavailable }
    }
}

private struct StoredCampaignEditorLocalDraft: Codable, Equatable {
    let actorID: UUID
    let workspaceID: UUID
    let campaignID: UUID
    let kind: CosignCampaignType
    let baseVersion: Int
    let form: CampaignEditorForm
}

enum CampaignEditorDraftRecoveryPolicy {
    static func acceptsLatestVersion(_ latest: Int, displayed: Int, saved: Int?) -> Bool {
        latest > 0 && latest >= max(displayed, saved ?? 0)
    }

    static func shouldKeepLocalForm(differsFromConfirmed: Bool, matchesSavedAttempt: Bool) -> Bool {
        differsFromConfirmed && !matchesSavedAttempt
    }

    static func shouldDeferLocalDraftDuringSaveRetry(
        hasPendingSave: Bool,
        localFormMatchesPendingSave: Bool,
        localFormDiffersFromConfirmedForm: Bool
    ) -> Bool {
        hasPendingSave && !localFormMatchesPendingSave && localFormDiffersFromConfirmedForm
    }

    static func shouldOfferOlderVersionRecovery(
        localFormMatchesConfirmedForm: Bool,
        localFormMatchesPendingSave: Bool
    ) -> Bool {
        !localFormMatchesConfirmedForm && !localFormMatchesPendingSave
    }

    static func matchesCurrentVersion(
        savedActorID: UUID, savedWorkspaceID: UUID, savedCampaignID: UUID,
        savedKind: CosignCampaignType, savedVersion: Int,
        actorID: UUID, workspaceID: UUID, campaignID: UUID,
        kind: CosignCampaignType, currentVersion: Int
    ) -> Bool {
        savedActorID == actorID && savedWorkspaceID == workspaceID &&
        savedCampaignID == campaignID && savedKind == kind &&
        savedVersion > 0 && savedVersion == currentVersion
    }

    static func belongsToCurrentCampaign(
        savedActorID: UUID, savedWorkspaceID: UUID, savedCampaignID: UUID,
        savedKind: CosignCampaignType, savedVersion: Int,
        actorID: UUID, workspaceID: UUID, campaignID: UUID,
        kind: CosignCampaignType
    ) -> Bool {
        savedActorID == actorID && savedWorkspaceID == workspaceID &&
        savedCampaignID == campaignID && savedKind == kind && savedVersion > 0
    }
}

private enum CampaignEditorLocalDraftStore {
    private static func fileURL(
        actorID: UUID, workspaceID: UUID, campaignID: UUID, createDirectory: Bool
    ) throws -> URL {
        guard let root = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { throw CampaignEditorAttemptStoreError.unavailable }
        let folder = root
            .appendingPathComponent("CampaignEditorLocalDrafts", isDirectory: true)
            .appendingPathComponent(actorID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(workspaceID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(campaignID.uuidString.lowercased(), isDirectory: true)
        if createDirectory {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true
            )
        }
        return folder.appendingPathComponent("draft.json")
    }

    static func load(
        actorID: UUID, workspaceID: UUID, campaignID: UUID
    ) throws -> StoredCampaignEditorLocalDraft? {
        let url = try fileURL(
            actorID: actorID, workspaceID: workspaceID,
            campaignID: campaignID, createDirectory: false
        )
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(StoredCampaignEditorLocalDraft.self, from: data),
              draft.actorID == actorID, draft.workspaceID == workspaceID,
              draft.campaignID == campaignID else {
            throw CampaignEditorAttemptStoreError.unavailable
        }
        return draft
    }

    static func save(_ draft: StoredCampaignEditorLocalDraft) throws {
        let url = try fileURL(
            actorID: draft.actorID, workspaceID: draft.workspaceID,
            campaignID: draft.campaignID, createDirectory: true
        )
        try JSONEncoder().encode(draft).write(to: url, options: .atomic)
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
            throw CampaignEditorAttemptStoreError.unavailable
        }
    }

    static func clear(actorID: UUID, workspaceID: UUID, campaignID: UUID) throws {
        let url = try fileURL(
            actorID: actorID, workspaceID: workspaceID,
            campaignID: campaignID, createDirectory: false
        )
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { try FileManager.default.removeItem(at: url) }
        catch { throw CampaignEditorAttemptStoreError.unavailable }
    }
}

private struct ShopPhotoPicker: View {
    let label: String
    let onSelect: (PhotosPickerItem) -> Void
    @State private var selected: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $selected, matching: .images) {
            Text(label)
        }
        .onChange(of: selected) { _, value in
            guard let value else { return }
            selected = nil
            onSelect(value)
        }
    }
}

private struct CampaignEditorLoadIdentity: Hashable {
    let campaignID: UUID
    let workspaceID: UUID
}

private struct CampaignEditorPhotoPreviewIdentity: Hashable {
    let campaignID: UUID
    let paths: [String]
}

// REF-055–062 campaign draft editor.
struct BrandCampaignDraftEditorView: View {
    let campaignID: UUID
    let workspaceID: UUID
    var onSaved: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var editorKeyboardFocused: Bool
    @State private var activeSection: CampaignEditorSection = .campaign
    @State private var kind: CosignCampaignType = .tiktokShop
    @State private var form = CampaignEditorForm()
    @State private var confirmedForm = CampaignEditorForm()
    @State private var version = 1
    @State private var loading = true
    @State private var activeLoadRequestID: UUID?
    @State private var loadError: String?
    @State private var actorID: UUID?
    @State private var observedAuthOwnerID: UUID?
    @State private var pendingLocalDraftRecovery: StoredCampaignEditorLocalDraft?
    @State private var localDraftRecoveryMessage: String?
    @State private var localDraftRecoveryError: String?
    @State private var saveError: String?
    @State private var saveMessage: String?
    @State private var saving = false
    @State private var pending: CampaignEditorSaveAttempt?
    @State private var photoPreviews: [String: URL] = [:]
    @State private var pendingPhoto: PendingShopPhoto?
    @State private var photoRecoveryNeedsDiscard = false
    @State private var uploadingPhoto = false
    @State private var photoPreparationRequestID: UUID?
    @State private var activePhotoUploadRequestID: UUID?
    @State private var photoError: String?
    @State private var firstPublishableDraft = false
    @State private var published = false
    @State private var inviteOnly = false
    @State private var campaignState = "draft"
    @State private var publishedVersion: Int?
    @State private var confirmPublication = false
    @State private var confirmingIntake: CosignApplicationIntake?
    @State private var publishing = false
    @State private var pendingPublication: CampaignPublicationAttempt?
    @State private var publicationError: String?
    @State private var publicationMessage: String?
    @State private var intake: CosignApplicationIntake?
    @State private var intakePublishedVersion: Int?
    @State private var loadingIntake = false
    @State private var changingIntake = false
    @State private var pendingIntake: CampaignIntakeAttempt?
    @State private var intakeError: String?
    @State private var intakeMessage: String?
    @State private var accountRequirementNotice: String?
    @State private var needsResumeValidation = false
    @State private var validatingResume = false
    @State private var resumeValidationError: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var photoThresholdText: String {
        let count = form.productImagePaths.count
        if count < 3 { return "\(count) of 3 minimum" }
        if count <= 10 { return "\(count) of 10 max" }
        return "\(count) photos · above 10 max"
    }
    private var canUpdateListing: Bool {
        guard published, let publishedVersion else { return false }
        return version > publishedVersion
    }
    private var publishReadinessIssues: [CampaignEditorReadinessIssue] {
        var issues: [CampaignEditorReadinessIssue] = []
        let trimmed: (String) -> String = {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if trimmed(form.title).isEmpty {
            issues.append(.init(message: "Add a campaign name.", section: .campaign))
        }
        if trimmed(form.brief).isEmpty {
            issues.append(.init(message: "Write the campaign brief.", section: .campaign))
        }
        if trimmed(form.deliverablesSummary).isEmpty {
            issues.append(.init(message: "Describe the deliverables.", section: .terms))
        }

        let currency = trimmed(form.currencyCode).uppercased()
        let validCurrency = CosignCurrencyRules.fractionDigits(for: currency) != nil
        if !validCurrency {
            issues.append(.init(
                message: "Enter a supported ISO currency code, such as USD.", section: .terms
            ))
        }
        let flatPayIssue = validCurrency
            ? CampaignEditorAmountRules.readinessIssue(
                amount: form.flatPay, currencyCode: currency
            )
            : nil
        if let flatPayIssue {
            issues.append(.init(message: flatPayIssue, section: .terms))
        }
        let flatPay: Int? = validCurrency && flatPayIssue == nil
            ? ((try? CampaignEditorAmountRules.minorAmount(
                form.flatPay, currency: currency, label: "Flat payout"
            )) ?? nil)
            : nil
        let hasCompensationTerms = [form.commissionTerms, form.productTerms,
                                    form.reimbursementTerms].contains { !trimmed($0).isEmpty }
        if flatPayIssue == nil && (flatPay ?? 0) <= 0 && !hasCompensationTerms {
            issues.append(.init(
                message: "Add a positive flat payout or compensation terms.", section: .terms
            ))
        }
        if form.hasDueDate && form.dueDate <= Date() {
            issues.append(.init(
                message: "Choose a future due date or remove the due date.", section: .terms
            ))
        }
        for (index, example) in form.examples.enumerated() {
            if let message = CampaignEditorURLRules.optionalHTTPURLIssue(
                example.url, label: "Video example \(index + 1)"
            ) {
                issues.append(.init(message: message, section: .examples))
            }
        }

        switch kind {
        case .tiktokShop:
            if trimmed(form.productName).isEmpty {
                issues.append(.init(message: "Add the product name.", section: .format))
            }
            if !isValidShopProductURL(form.shopProductURL) {
                issues.append(.init(
                    message: "Add a valid HTTP or HTTPS shop product URL.", section: .format
                ))
            }
            if let message = CampaignEditorURLRules.optionalHTTPURLIssue(
                form.productVideoURL, label: "Product video URL"
            ) {
                issues.append(.init(message: message, section: .format))
            }
            let paths = form.productImagePaths
            if !(3...10).contains(paths.count) || Set(paths).count != paths.count ||
                paths.contains(where: { trimmed($0).isEmpty }) {
                issues.append(.init(message: "Add 3–10 distinct product photos.", section: .format))
            }
            if pendingPhoto != nil || photoRecoveryNeedsDiscard || uploadingPhoto ||
                photoPreparationRequestID != nil {
                issues.append(.init(
                    message: "Finish the selected product photo upload.", section: .format
                ))
            }
        case .ugc:
            if trimmed(form.postingModel).isEmpty {
                issues.append(.init(message: "Set the posting model.", section: .format))
            }
            if let message = UGCCreatorAccountRequirementRules.issue(
                accountSetup: form.creatorAccountSetup,
                followerMinimum: form.followerMinimum,
                accountAgeMinimum: form.accountAgeMinimum
            ) {
                issues.append(.init(message: message, section: .format))
            }
            if trimmed(form.usageTerms).isEmpty {
                issues.append(.init(message: "Add usage terms.", section: .format))
            }
        case .metaAds:
            if trimmed(form.creativeScope).isEmpty {
                issues.append(.init(message: "Describe the creative scope.", section: .format))
            }
            if let message = CampaignMetaAdsGoalRules.readinessIssue(goal: form.requirements) {
                issues.append(.init(message: message, section: .campaign))
            }
            if trimmed(form.usageTerms).isEmpty {
                issues.append(.init(message: "Add ad usage terms.", section: .format))
            }
            if let message = CampaignMetaAdsBudgetRules.readinessIssue(
                amount: form.plannedAdBudget,
                currencyCode: form.adBudgetCurrencyCode
            ) {
                issues.append(.init(message: message, section: .format))
            }
        }
        if kind == .ugc, !trimmed(form.requiredPlatform).isEmpty,
           normalizedRequiredPlatform(form.requiredPlatform) == nil {
            issues.append(.init(
                message: "Choose a supported creator platform.", section: .format
            ))
        }
        return issues
    }
    private var canPublish: Bool {
        ((firstPublishableDraft && !published) || canUpdateListing) &&
        form == confirmedForm && version > 1 && publishReadinessIssues.isEmpty &&
        pending == nil && pendingPublication == nil && pendingIntake == nil && pendingPhoto == nil &&
        !uploadingPhoto && photoPreparationRequestID == nil && activePhotoUploadRequestID == nil &&
        !saving && !publishing && !loadingIntake && !changingIntake && !needsResumeValidation && !validatingResume
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            if loading {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(CosignTheme.selectionAccent(isDark: dark))
                    Text("Opening campaign")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("Loading saved details and checking access.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 320)
                .padding(22)
                .campaignEditorCard(isDark: dark, padding: 0, cornerRadius: 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                let endedListing = CampaignPublicationReconciliation.isEnded(campaignState)
                VStack(spacing: 13) {
                    Image(systemName: endedListing ? "archivebox" : "doc.text.magnifyingglass")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                    Text(endedListing ? "Listing ended" : "Campaign unavailable")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(loadError)
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if endedListing {
                        if pendingPublication != nil || pendingIntake != nil { resumeValidationNotice }
                        if let attempt = pendingPublication, isCurrentEditorContext(attempt) {
                            if let publicationError { feedbackPanel(publicationError, isError: true) }
                            Button(publishing ? "Checking…" : "Retry publication") {
                                Task { await sendPublication() }
                            }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                            .disabled(publishing || changingIntake || needsResumeValidation || validatingResume)
                        }
                        if let attempt = pendingIntake, isCurrentEditorContext(attempt) {
                            if let intakeError { feedbackPanel(intakeError, isError: true) }
                            intakeRetryButton(attempt)
                        }
                    } else {
                        Button("Retry") { Task { await load() } }
                            .buttonStyle(.bordered)
                            .tint(CosignTheme.selectionAccent(isDark: dark))
                            .frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: 420)
                .padding(22)
                .campaignEditorCard(isDark: dark, padding: 0, cornerRadius: 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            editorHero
                            localDraftRecoveryPanel
                            resumeValidationNotice
                            sectionProgress.id("campaign-editor-section-progress")
                            activeSectionContent
                                .disabled(pendingLocalDraftRecovery != nil ||
                                          photoPreparationRequestID != nil ||
                                          activePhotoUploadRequestID != nil)
                            if let publicationMessage {
                                feedbackPanel(publicationMessage + (form != confirmedForm ?
                                    " Newer edits remain an unpublished draft." : ""))
                            }
                        }
                        .frame(maxWidth: 700, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 16)
                        .padding(.top, 18)
                        .padding(.bottom, 34)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) { saveFooter }
                    .onChange(of: activeSection) { _, _ in
                        // A section transition replaces the focused input. Clear
                        // focus before the new fields appear so the keyboard and
                        // its accessory cannot remain over the next step.
                        editorKeyboardFocused = false
                        withAnimation(.easeInOut(duration: 0.22)) {
                            scrollProxy.scrollTo("campaign-editor-section-progress", anchor: .top)
                        }
                    }
                    .onChange(of: confirmPublication) { _, confirming in
                        guard confirming else { return }
                        // Expanding the publication review adds its final actions
                        // at the bottom of this scroll view. Bring them fully
                        // above the persistent editor footer so it cannot steal
                        // a tap intended for Publish or Cancel.
                        Task { @MainActor in
                            await Task.yield()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                scrollProxy.scrollTo("campaign-publication-controls", anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Edit campaign")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editorKeyboardFocused = false }
                    .accessibilityIdentifier("brand-campaign-editor-keyboard-done")
            }
        }
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandCampaignEditor, expectedActorID: analyticsOwnerID) }
        }
        .task(id: CampaignEditorLoadIdentity(campaignID: campaignID, workspaceID: workspaceID)) {
            await load()
        }
        .task { await watchAuthChanges() }
        .task(id: CampaignEditorPhotoPreviewIdentity(
            campaignID: campaignID, paths: form.productImagePaths
        )) {
            await loadPhotoPreviews()
        }
        .onChange(of: form) { _, _ in
            confirmPublication = false
            persistLocalDraftRecovery()
        }
        .onChange(of: form.requiredPlatform) { oldValue, newValue in
            reconcileAccountRequirements(oldPlatform: oldValue, newPlatform: newValue)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                needsResumeValidation = true
                resumeValidationError = nil
            } else if phase == .active {
                requestResumeValidationIfNeeded()
            }
        }
        .onChange(of: loading) { _, isLoading in
            if !isLoading { requestResumeValidationIfNeeded() }
        }
        .onChange(of: saving) { _, isSaving in
            if !isSaving { requestResumeValidationIfNeeded() }
        }
        .onChange(of: publishing) { _, isPublishing in
            if !isPublishing { requestResumeValidationIfNeeded() }
        }
        .onChange(of: changingIntake) { _, isChanging in
            if !isChanging { requestResumeValidationIfNeeded() }
        }
        .onChange(of: loadingIntake) { _, isLoadingIntake in
            if !isLoadingIntake { requestResumeValidationIfNeeded() }
        }
        .onChange(of: uploadingPhoto) { _, isUploadingPhoto in
            if !isUploadingPhoto { requestResumeValidationIfNeeded() }
        }
    }

    @ViewBuilder private var localDraftRecoveryPanel: some View {
        if let pendingLocalDraftRecovery {
            VStack(alignment: .leading, spacing: 9) {
                Label(
                    pending == nil
                        ? "Local edits from version \(pendingLocalDraftRecovery.baseVersion) are available."
                        : "Later local edits are available.",
                    systemImage: "arrow.uturn.backward.circle"
                )
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ink)
                Text(pending == nil
                     ? "The saved campaign is now version \(version)."
                     : "Retry the original save before restoring these edits.")
                    .font(.caption)
                    .foregroundStyle(muted)
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        restoreLocalDraftRecoveryButton
                        discardLocalDraftRecoveryButton
                    }
                } else {
                    HStack(spacing: 10) {
                        restoreLocalDraftRecoveryButton
                        discardLocalDraftRecoveryButton
                    }
                }
            }
            .padding(13)
            .campaignEditorCard(isDark: dark, padding: 0, cornerRadius: 15)
        } else if let localDraftRecoveryError {
            feedbackPanel(localDraftRecoveryError, isError: true)
        } else if let localDraftRecoveryMessage {
            Label(localDraftRecoveryMessage, systemImage: "checkmark.circle")
                .font(.footnote.weight(.medium))
                .foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .campaignEditorCard(isDark: dark, padding: 0, cornerRadius: 15)
        }
    }

    private var restoreLocalDraftRecoveryButton: some View {
        Button("Restore local edits") { restoreLocalDraftRecovery() }
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.purple)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
            .disabled(pending != nil)
    }

    private var discardLocalDraftRecoveryButton: some View {
        Button("Discard") { discardLocalDraftRecovery() }
            .buttonStyle(.bordered)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
    }

    @MainActor private func persistLocalDraftRecovery() {
        guard !loading, loadError == nil, let actorID, version > 0,
              pendingLocalDraftRecovery == nil else { return }
        do {
            if form == confirmedForm {
                guard localDraftRecoveryError == nil else { return }
                try CampaignEditorLocalDraftStore.clear(
                    actorID: actorID, workspaceID: workspaceID, campaignID: campaignID
                )
                localDraftRecoveryMessage = nil
            } else {
                try CampaignEditorLocalDraftStore.save(StoredCampaignEditorLocalDraft(
                    actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
                    kind: kind, baseVersion: version, form: form
                ))
            }
            localDraftRecoveryError = nil
        } catch {
            localDraftRecoveryError = "Couldn’t save a local recovery copy. Save the draft before leaving this screen."
        }
    }

    @MainActor private func restoreLocalDraftRecovery() {
        guard let saved = pendingLocalDraftRecovery, let actorID,
              CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
                  savedActorID: saved.actorID, savedWorkspaceID: saved.workspaceID,
                  savedCampaignID: saved.campaignID, savedKind: saved.kind,
                  savedVersion: saved.baseVersion, actorID: actorID,
                  workspaceID: workspaceID, campaignID: campaignID, kind: kind
              ) else { return }
        pendingLocalDraftRecovery = nil
        localDraftRecoveryError = nil
        localDraftRecoveryMessage = "Restored local edits. Save to create a new version."
        form = saved.form
        persistLocalDraftRecovery()
    }

    @MainActor private func discardLocalDraftRecovery() {
        guard let actorID else { return }
        do {
            try CampaignEditorLocalDraftStore.clear(
                actorID: actorID, workspaceID: workspaceID, campaignID: campaignID
            )
            pendingLocalDraftRecovery = nil
            localDraftRecoveryMessage = nil
            localDraftRecoveryError = nil
        } catch {
            localDraftRecoveryError = "The local edit copy couldn’t be removed. Try again."
        }
    }

    @ViewBuilder private var resumeValidationNotice: some View {
        if validatingResume {
            Label("Checking the latest campaign status…", systemImage: "arrow.triangle.2.circlepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .campaignEditorCard(isDark: dark, padding: 0, cornerRadius: 15)
        } else if let resumeValidationError {
            VStack(alignment: .leading, spacing: 9) {
                feedbackPanel(resumeValidationError, isError: true)
                Button("Retry status check") {
                    requestResumeValidationIfNeeded(force: true)
                }
                .buttonStyle(.bordered)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
        } else if needsResumeValidation {
            Label("Check the latest campaign status before saving or publishing.",
                  systemImage: "exclamationmark.arrow.circlepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .campaignEditorCard(isDark: dark, padding: 0, cornerRadius: 15)
        }
    }

    private var editorHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 7) {
                        editorVersionLabel
                        editorSaveStateLabel
                    }
                } else {
                    HStack(spacing: 8) {
                        editorVersionLabel
                        Spacer(minLength: 8)
                        editorSaveStateLabel
                    }
                }
            }
            Text(form.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "Campaign draft" : form.title)
                .font(.system(.title, design: .rounded, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(editorContextMessage)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            campaignTypeLabel
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var editorContextMessage: String {
        if published { return "The live listing stays up until you publish this version." }
        if inviteOnly { return "Changes save as new invite-only draft versions." }
        if campaignState == "paused" { return "Changes save as drafts while the campaign is paused." }
        return "Save changes before publishing to Creator Board."
    }

    private var editorVersionLabel: some View {
        Label("Version \(version)", systemImage: "doc.text")
            .font(.caption.weight(.bold))
            .foregroundStyle(accent)
    }

    private var editorSaveStateLabel: some View {
        Label(editorSaveStateTitle, systemImage: editorSaveStateSymbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(form == confirmedForm && pending == nil &&
                             pendingPublication == nil && !publishing ?
                             (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk) : accent)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var editorSaveStateTitle: String {
        if publishing { return published ? "Publishing update" : "Publishing" }
        if pendingPublication != nil { return "Publish needs retry" }
        if saving { return "Saving draft" }
        if pending != nil { return "Save needs retry" }
        if form != confirmedForm { return "Unsaved edits" }
        return published && !canUpdateListing ? "Listing live" : "Draft saved"
    }

    private var editorSaveStateSymbol: String {
        if publishing || pendingPublication != nil { return "paperplane" }
        if saving { return "arrow.triangle.2.circlepath" }
        if pending != nil { return "arrow.clockwise.circle" }
        if form != confirmedForm { return "pencil.circle" }
        return published && !canUpdateListing ? "checkmark.seal.fill" : "checkmark.circle.fill"
    }

    private var nextEditorSection: CampaignEditorSection? {
        CampaignEditorSection(rawValue: activeSection.rawValue + 1)
    }

    private var previousEditorSection: CampaignEditorSection? {
        CampaignEditorSection(rawValue: activeSection.rawValue - 1)
    }

    private var reviewBackOnly: Bool {
        activeSection == .review && form == confirmedForm && pending == nil &&
        pendingPhoto == nil && !photoRecoveryNeedsDiscard && !uploadingPhoto &&
        photoPreparationRequestID == nil &&
        activePhotoUploadRequestID == nil && !saving
    }

    private var showsEditorFooter: Bool {
        activeSection == .review || nextEditorSection != nil ||
        form != confirmedForm || pending != nil ||
        pendingPhoto != nil || photoRecoveryNeedsDiscard || uploadingPhoto ||
        photoPreparationRequestID != nil
    }

    private var editorFooterTitle: String {
        if saving { return "Saving…" }
        if uploadingPhoto { return "Adding photo…" }
        if photoPreparationRequestID != nil { return "Preparing photo…" }
        if photoRecoveryNeedsDiscard { return "Clear interrupted photo retry" }
        if pendingPhoto != nil { return "Photo upload pending" }
        if pending != nil { return "Retry save" }
        if form != confirmedForm { return "Save draft" }
        if let nextEditorSection { return "Continue to \(nextEditorSection.title)" }
        return "Saved"
    }

    private var saveFooter: some View {
        Group {
            if showsEditorFooter {
                VStack(spacing: 7) {
                    if reviewBackOnly {
                        editorBackButton
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 7) {
                                    editorBackButton
                                    editorFooterAction.frame(maxWidth: .infinity)
                                }
                            } else {
                                HStack(spacing: 10) {
                                    editorBackButton
                                    editorFooterAction
                                }
                            }
                        }
                    }
                    if let saveError {
                        feedbackPanel(saveError, isError: true)
                    } else if let saveMessage, form != confirmedForm {
                        feedbackPanel(saveMessage + " Newer edits remain unsaved.")
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .brandSetupSurface(isDark: dark, accent: accent, padding: 11, cornerRadius: 23)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .cosignStickyActionBarSurface(isDark: dark)
            }
        }
    }

    @ViewBuilder private var editorBackButton: some View {
        if let previousEditorSection {
            Button {
                activeSection = previousEditorSection
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .frame(minHeight: 46)
            }
            .buttonStyle(.plain)
            .foregroundStyle(muted)
            .accessibilityHint("Return to \(previousEditorSection.title).")
        }
    }

    private var editorFooterAction: some View {
        Button {
            Task {
                if pending != nil {
                    await sendPending()
                    advanceAfterConfirmedSave()
                } else if form != confirmedForm {
                    await beginSave()
                    advanceAfterConfirmedSave()
                } else if let nextEditorSection {
                    activeSection = nextEditorSection
                }
            }
        } label: {
            HStack(spacing: 9) {
                if saving || uploadingPhoto || photoPreparationRequestID != nil {
                    ProgressView().tint(.white)
                }
                Text(editorFooterTitle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.bold))
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(CosignTheme.purple)
        .disabled(saving || publishing || uploadingPhoto || photoPreparationRequestID != nil ||
                  activePhotoUploadRequestID != nil || pendingPhoto != nil ||
                  photoRecoveryNeedsDiscard || pendingPublication != nil ||
                  ((pending != nil || form != confirmedForm) &&
                   (needsResumeValidation || validatingResume)))
        .accessibilityHint(photoPreparationRequestID != nil
            ? "Wait for the selected photo to finish preparing."
            : photoRecoveryNeedsDiscard
            ? "Clear the unreadable saved photo retry in the product photos section."
            : pendingPhoto != nil
            ? "Retry or discard the pending photo above to continue."
            : uploadingPhoto ? "Wait for the photo upload to finish before continuing."
            : pending != nil
            ? "Retries the same draft save."
            : form != confirmedForm
            ? nextEditorSection.map { "Saves this draft and continues to \($0.title)." }
                ?? "Saves a new draft version."
            : nextEditorSection.map { "Continue to \($0.title)." } ?? "")
    }

    @MainActor private func advanceAfterConfirmedSave() {
        guard form == confirmedForm, pending == nil,
              let nextEditorSection else { return }
        activeSection = nextEditorSection
    }

    private func feedbackPanel(_ text: String, isError: Bool = false) -> some View {
        let tint = isError ? errorInk : CosignTheme.selectionAccent(isDark: dark)
        let fill = isError
            ? (dark ? errorInk.opacity(0.14) : CosignTheme.errorInk.opacity(0.08))
            : CosignTheme.selectionSurface(isDark: dark)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(isError ? errorInk : ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(tint.opacity(dark ? 0.36 : 0.22), lineWidth: 1))
    }

    private var campaignTypeLabel: some View {
        let title: String
        switch kind {
        case .tiktokShop:
            title = "TikTok Shop"
        case .ugc:
            title = "UGC"
        case .metaAds:
            title = "Meta Ads"
        }
        return HStack(spacing: 7) {
            Capsule()
                .fill(accent)
                .frame(width: 3, height: 14)
                .accessibilityHidden(true)
            Text("\(title) campaign")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Campaign type: \(title)")
    }

    private var sectionProgress: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        sectionPicker
                        sectionCountLabel
                    }
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        sectionPicker
                        Spacer(minLength: 8)
                        sectionCountLabel
                    }
                }
            }
            HStack(spacing: 5) {
                ForEach(CampaignEditorSection.allCases) { section in
                    Capsule()
                        .fill(section.rawValue <= activeSection.rawValue
                              ? accent : CosignTheme.controlBorder(isDark: dark))
                        .frame(maxWidth: .infinity)
                        .frame(height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Progress: section \(activeSection.rawValue + 1) of \(CampaignEditorSection.allCases.count), \(activeSection.title)")
            Text(activeSectionGuidance)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
    }

    private var sectionPicker: some View {
        Menu {
            ForEach(CampaignEditorSection.allCases) { section in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        activeSection = section
                    }
                } label: {
                    if activeSection == section {
                        Label(section.title, systemImage: "checkmark")
                    } else {
                        Text(section.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Text(activeSection.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Campaign section")
        .accessibilityValue("\(activeSection.title), section \(activeSection.rawValue + 1) of \(CampaignEditorSection.allCases.count)")
        .accessibilityHint("Choose any section. Unsaved edits remain in this editor until saved.")
        .accessibilityIdentifier("brand.campaign-editor.section-picker")
    }

    private var activeSectionGuidance: String {
        switch activeSection {
        case .campaign:
            "Set the brief creators will review."
        case .format:
            "Add the production details for this campaign."
        case .terms:
            "Set compensation, deliverables, and the due date."
        case .creators:
            "Choose the account and rights requirements for applicants."
        case .examples:
            "Add reference links if they help explain the work."
        case .review:
            published ? "Review the saved changes before updating the listing."
                : "Review the saved campaign before publishing it."
        }
    }

    private var sectionCountLabel: some View {
        Text("\(activeSection.rawValue + 1) of \(CampaignEditorSection.allCases.count)")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(muted)
            .accessibilityLabel("Section \(activeSection.rawValue + 1) of \(CampaignEditorSection.allCases.count)")
    }

    @ViewBuilder private var activeSectionContent: some View {
        switch activeSection {
        case .campaign:
            campaignOverview
        case .format:
            campaignTypeFields
        case .terms:
            compensationAndDeliverables
        case .creators:
            creatorRequirements
        case .examples:
            examples
        case .review:
            VStack(alignment: .leading, spacing: 13) {
                if pendingPublication != nil || (firstPublishableDraft && !published) || canUpdateListing {
                    publicationControls
                } else if !published {
                    VStack(alignment: .leading, spacing: 9) {
                        subsectionHeading(reviewBlockTitle, symbol: reviewBlockSymbol)
                        Text(reviewBlockMessage)
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1)
                    }
                }
                if published {
                    if pendingPublication != nil || canUpdateListing {
                        Rectangle()
                            .fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1)
                    }
                    if inviteOnly {
                        Label("Invite-only campaigns never accept public applications. Send invitations to eligible Featured or Icon Creators from Creator discovery.",
                              systemImage: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        intakeControls
                    }
                } else if pendingIntake != nil || intakeMessage != nil {
                    intakeControls
                }
            }
            .campaignEditorCard(isDark: dark, padding: 18, cornerRadius: 22)
        }
    }

    private var reviewBlockTitle: String {
        if inviteOnly { return "Invite-only campaign" }
        if campaignState == "paused" { return "Campaign paused" }
        return "Campaign status"
    }

    private var reviewBlockSymbol: String {
        inviteOnly ? "lock" : "info.circle"
    }

    private var reviewBlockMessage: String {
        if inviteOnly {
            return published
                ? "This campaign stays off Creator Board. Only Featured and Icon Creators can receive its private invitation."
                : "Publishing keeps this campaign off Creator Board. You can invite Featured and Icon Creators from Creator discovery."
        }
        if campaignState == "paused" {
            return "You can save draft versions while paused. Public listing updates require an active campaign."
        }
        return "This campaign can’t be published from its current status."
    }

    @ViewBuilder private var publicationControls: some View {
        if pendingPublication != nil || (firstPublishableDraft && !published) || canUpdateListing {
            VStack(alignment: .leading, spacing: 13) {
                subsectionHeading(
                    inviteOnly
                        ? (published ? "Publish private update" : "Publish invite-only campaign")
                        : (published ? "Update listing" : "Publish campaign"),
                    symbol: inviteOnly ? "lock" : "paperplane"
                )
                Text(published
                     ? (inviteOnly
                        ? "Review the saved update. Existing invitations and deals keep their saved version."
                        : "Review the saved update. Existing applications and deals keep their version.")
                     : (inviteOnly
                        ? "Review this saved version. It will stay off Creator Board and be available for private invitations to eligible Creators."
                        : "Review this saved version before it appears on Creator Board."))
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let publicationError {
                    feedbackPanel(publicationError, isError: true)
                }
                if !publishReadinessIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Complete before publishing")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(ink)
                        ForEach(publishReadinessIssues) { issue in
                            Button {
                                activeSection = issue.section
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "arrow.up.right.circle")
                                        .font(.caption.weight(.semibold))
                                        .accessibilityHidden(true)
                                    Text(issue.message)
                                        .font(.caption)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Go to \(issue.section.title) to complete this requirement.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(accent.opacity(dark ? 0.58 : 0.4))
                            .frame(width: 2)
                    }
                } else if pending != nil {
                    Label("Retry the original draft save before publishing.",
                          systemImage: "arrow.clockwise.circle")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if form != confirmedForm || version <= 1 {
                    Label("Save this draft version to enable review.",
                          systemImage: "square.and.arrow.down")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if pendingPublication != nil {
                    Label("Publication result is uncertain. Retry the same request to check its status.",
                          systemImage: "arrow.clockwise.circle")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(publishing ? "Checking…" : "Retry publication") {
                        Task { await sendPublication() }
                    }
                    .disabled(publishing || loadingIntake || changingIntake || needsResumeValidation || validatingResume)
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                } else if confirmPublication {
                    publicationReviewSummary
                    Text(published
                         ? (inviteOnly
                            ? "This replaces the private campaign version. Existing invitations and active deals keep their original terms."
                            : "This replaces the public version. Existing applications and active deals keep their original terms.")
                         : (inviteOnly
                            ? "This keeps the campaign off Creator Board. Only Featured and Icon Creators can receive a private invitation."
                            : "This adds the campaign to Creator Board and opens applications."))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            publicationActionButton.frame(maxWidth: .infinity, alignment: .leading)
                            publicationCancelButton.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        HStack(spacing: 9) {
                            publicationActionButton
                            publicationCancelButton
                        }
                    }
                } else {
                    Button(published ? "Preview update" : "Preview campaign") {
                        confirmPublication = true
                    }
                        .disabled(!canPublish)
                        .buttonStyle(.bordered)
                        .tint(CosignTheme.selectionAccent(isDark: dark))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id("campaign-publication-controls")
        }
    }

    private var publicationActionButton: some View {
        Button(publishing ? (published ? "Updating…" : "Publishing…")
               : (published ? "Publish update" : "Publish")) {
            Task { await beginPublication() }
        }
        .disabled(!canPublish)
        .buttonStyle(.borderedProminent)
        .tint(CosignTheme.purple)
        .frame(minHeight: 44)
    }

    private var publicationReviewSummary: some View {
        let saved = confirmedForm
        let twoAccountPlatforms = saved.requiredTwoAccountPlatforms.map { platformLabel($0) }
        let references = Array(saved.examples.enumerated()).filter { _, example in
            !example.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !example.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return VStack(alignment: .leading, spacing: 14) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 5) {
                        savedVersionLabel
                        publicationKindLabel
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        savedVersionLabel
                        Spacer(minLength: 8)
                        publicationKindLabel
                    }
                }
            }
            Text(saved.title)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            previewGroup("Brief") {
                reviewItem("Overview", saved.brief)
                reviewItem(requirementsFieldLabel, saved.requirements)
            }
            previewGroup("Compensation and deliverables") {
                reviewItem("Compensation", compensationReview(for: saved))
                reviewItem("Deliverables", saved.deliverablesSummary)
                if !saved.deliverableItems.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Checklist")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                        ForEach(Array(saved.deliverableItems.enumerated()), id: \.element.id) { index, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(index + 1). \(item.title)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ink)
                                if let instructions = item.instructions?.trimmingCharacters(in: .whitespacesAndNewlines),
                                   !instructions.isEmpty {
                                    Text(instructions)
                                        .font(.footnote)
                                        .foregroundStyle(muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                if saved.hasDueDate {
                    reviewItem("Due date", saved.dueDate.formatted(date: .abbreviated, time: .shortened))
                }
            }
            switch kind {
            case .tiktokShop:
                previewGroup("TikTok Shop") {
                    reviewItem("Product", saved.productName)
                    reviewItem("Shop product URL", saved.shopProductURL)
                    reviewItem("Product video URL", saved.productVideoURL)
                    shopPhotoReview(paths: saved.productImagePaths)
                }
            case .ugc:
                previewGroup("UGC") {
                    reviewItem("Posting model", saved.postingModel)
                    reviewItem("Required platform", saved.requiredPlatform)
                    reviewItem("Creator account", creatorAccountSetupLabel(saved.creatorAccountSetup))
                    reviewItem("Minimum followers", saved.followerMinimum)
                    reviewItem("Minimum account age", accountAgeLabel(saved.accountAgeMinimum))
                    reviewItem("Revision rounds", saved.revisionRounds)
                    reviewItem("Usage terms", saved.usageTerms)
                }
            case .metaAds:
                previewGroup("Meta Ads") {
                    reviewItem("Creative scope", saved.creativeScope)
                    reviewItem("Planned ad budget", budgetReview(for: saved))
                    reviewItem("Ad usage and permission terms", saved.usageTerms)
                }
            }

            if !saved.accountRequirements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                !saved.rightsSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                !twoAccountPlatforms.isEmpty {
                previewGroup("Creator requirements") {
                    reviewItem("Account requirements", saved.accountRequirements)
                    reviewItem("Two verified accounts", twoAccountPlatforms.joined(separator: ", "))
                    reviewItem("Rights summary", saved.rightsSummary)
                }
            }
            if !references.isEmpty {
                previewGroup("References") {
                    ForEach(references, id: \.offset) { index, example in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Example \(index + 1)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                            reviewItem("Link", example.url)
                            reviewItem("Creator note", example.note)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(CosignTheme.controlBorder(isDark: dark))
                .frame(height: 1)
        }
    }

    @ViewBuilder private func shopPhotoReview(paths: [String]) -> some View {
        if paths.isEmpty {
            reviewItem("Product photos", "None uploaded")
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text("Product photos · \(paths.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 9) {
                        ForEach(Array(paths.enumerated()), id: \.element) { index, path in
                            shopPhotoPreview(path: path, index: index, count: paths.count)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .scrollIndicators(.hidden)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Product photos, in campaign order")
        }
    }

    private func shopPhotoPreview(path: String, index: Int, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let url = photoPreviews[path] {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            unavailableShopPhotoPreview
                        } else {
                            ProgressView().tint(accent)
                        }
                    }
                } else {
                    unavailableShopPhotoPreview
                }
            }
            .frame(width: 120, height: 92)
            .background(CosignTheme.selectionSurface(isDark: dark),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
            .accessibilityHidden(true)

            Text("Photo \(index + 1)")
                .font(.caption2.weight(.medium))
                .foregroundStyle(muted)
        }
        .frame(width: 120, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Product photo \(index + 1) of \(count)")
        .accessibilityValue("Stored in the saved campaign")
    }

    private var unavailableShopPhotoPreview: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo")
                .font(.system(size: 18, weight: .medium))
                .accessibilityHidden(true)
            Text("Preview unavailable")
                .font(.caption2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(muted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var savedVersionLabel: some View {
        Label("Saved version \(version)", systemImage: "doc.text")
            .font(.caption.weight(.bold))
            .foregroundStyle(accent)
    }

    private var publicationKindLabel: some View {
        Text(kind == .tiktokShop ? "TikTok Shop" : kind == .ugc ? "UGC" : "Meta Ads")
            .font(.caption.weight(.semibold))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func previewGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 11)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(CosignTheme.controlBorder(isDark: dark))
                .frame(height: 1)
        }
    }

    @ViewBuilder private func reviewItem(_ title: String, _ rawValue: String?) -> some View {
        let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func compensationReview(for value: CampaignEditorForm) -> String? {
        var terms: [String] = []
        let payout = value.flatPay.trimmingCharacters(in: .whitespacesAndNewlines)
        if !payout.isEmpty {
            let currency = value.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            terms.append("\(payout) \(currency)")
        }
        for term in [value.commissionTerms, value.productTerms, value.reimbursementTerms] {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { terms.append(trimmed) }
        }
        return terms.isEmpty ? nil : terms.joined(separator: " · ")
    }

    private func budgetReview(for value: CampaignEditorForm) -> String? {
        let amount = value.plannedAdBudget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !amount.isEmpty else { return nil }
        let currency = value.adBudgetCurrencyCode
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return "\(amount) \(currency)"
    }

    private var publicationCancelButton: some View {
        Button("Cancel") { confirmPublication = false }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
    }

    private var intakeControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            subsectionHeading("Application intake", symbol: "tray.and.arrow.down")
            if loadingIntake {
                ProgressView("Checking current intake…")
            } else if let intake {
                Label(intake == .open ? "Applications are open" :
                      intake == .paused ? "Applications are paused" : "Applications are closed",
                      systemImage: intake == .open ? "checkmark.circle.fill" :
                          intake == .paused ? "pause.circle.fill" : "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(intake == .open
                        ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                        : muted)
                Text("The public listing stays visible. Changing intake does not affect existing applications or active deals.")
                    .font(.footnote).foregroundStyle(muted)
            }
            if let pendingIntake {
                Label("Retry the same intake request to check its result.", systemImage: "arrow.clockwise.circle")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                intakeRetryButton(pendingIntake)
            } else if !loadingIntake, let intake {
                if let confirmingIntake, confirmingIntake == intake {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(confirmingIntake == .open ? "Pause new applications?" : "Resume applications?")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(ink)
                        Text(confirmingIntake == .open
                             ? "The campaign stays visible. Current applications and active deals continue."
                             : "Creators will be able to apply to this campaign again.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 8) {
                                    intakeConfirmationButton(confirmingIntake)
                                    Button("Keep current setting") { self.confirmingIntake = nil }
                                        .buttonStyle(.bordered)
                                        .frame(minHeight: 44)
                                }
                            } else {
                                HStack(spacing: 9) {
                                    intakeConfirmationButton(confirmingIntake)
                                    Button("Keep current setting") { self.confirmingIntake = nil }
                                        .buttonStyle(.bordered)
                                        .frame(minHeight: 44)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12)
                    .padding(.vertical, 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(accent.opacity(dark ? 0.58 : 0.4))
                            .frame(width: 2)
                    }
                } else if intake != .closed {
                    Button(intake == .open ? "Pause applications" : "Resume applications") {
                        confirmingIntake = intake
                    }
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .frame(minHeight: 48)
                    .disabled(publishing || changingIntake || loadingIntake || intakePublishedVersion == nil || intakeError != nil ||
                              needsResumeValidation || validatingResume)
                }
            }
            if let intakeError {
                feedbackPanel(intakeError, isError: true)
            }
            if let intakeMessage {
                feedbackPanel(intakeMessage)
            }
            if intakeError != nil && pendingIntake == nil && !loadingIntake {
                Button("Reload intake") { Task { await refreshIntake() } }
                    .disabled(publishing || changingIntake)
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.selectionAccent(isDark: dark))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func intakeRetryButton(_ attempt: CampaignIntakeAttempt) -> some View {
        Button(changingIntake ? "Checking…" : "Retry same change") {
            Task { await changeIntake(retry: true) }
        }
        .buttonStyle(.bordered)
        .tint(CosignTheme.selectionAccent(isDark: dark))
        .frame(minHeight: 48)
        .disabled(publishing || saving || changingIntake || loadingIntake || needsResumeValidation || validatingResume)
        .accessibilityHint("Retries the same request to \(attempt.expectedIntake == .open ? "pause" : "resume") applications.")
    }

    private func intakeConfirmationButton(_ current: CosignApplicationIntake) -> some View {
        Button(changingIntake
               ? (current == .open ? "Pausing…" : "Resuming…")
               : (current == .open ? "Pause applications" : "Resume applications")) {
            Task { await changeIntake(retry: false) }
        }
        .buttonStyle(.borderedProminent)
        .tint(CosignTheme.purple)
        .frame(minHeight: 44)
        .disabled(publishing || changingIntake || loadingIntake || intakePublishedVersion == nil || intakeError != nil ||
                  needsResumeValidation || validatingResume)
    }

    private var campaignOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Campaign name", text: $form.title, required: true,
                  wrapsAtAccessibilitySize: true)
            area("Campaign brief", text: $form.brief, required: true)
            area(requirementsFieldLabel, text: $form.requirements, required: kind == .metaAds)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var requirementsFieldLabel: String {
        kind == .metaAds ? "Campaign goal" : "Other requirements"
    }

    @ViewBuilder private var campaignTypeFields: some View {
        if kind == .tiktokShop {
            VStack(alignment: .leading, spacing: 12) {
                editorSectionHeading("TikTok Shop details")
                field("Product name", text: $form.productName, required: true)
                field("Shop product URL", text: $form.shopProductURL, required: true)
                    .textInputAutocapitalization(.never)
                field("Product video URL", text: $form.productVideoURL)
                    .textInputAutocapitalization(.never)
                if let message = CampaignEditorURLRules.optionalHTTPURLIssue(
                    form.productVideoURL, label: "Product video URL"
                ) {
                    fieldError(message, identifier: "brand.campaign-editor.product-video-url-error")
                }
                formatNote("The shop URL is required. The product video link is optional. Use HTTP or HTTPS for both.",
                           symbol: "link")
                shopPhotos
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        } else if kind == .ugc {
            VStack(alignment: .leading, spacing: 12) {
                editorSectionHeading("UGC scope")
                field("Posting model", text: $form.postingModel, required: true)
                ugcPostingModelSuggestions
                formatNote(
                    "Make clear whether the Creator posts on an existing or new account, uses an authorized Brand account, or delivers content without posting.",
                    symbol: "info.circle"
                )
                Picker("Creator account", selection: Binding(
                    get: { form.creatorAccountSetup },
                    set: { value in
                        form.creatorAccountSetup = value
                        if value == "existing_account" {
                            if form.accountAgeMinimum.isEmpty {
                                form.accountAgeMinimum = "none"
                            }
                        } else {
                            form.accountAgeMinimum = ""
                        }
                    }
                )) {
                    Text("Choose account type").tag("")
                    Text("Creator makes a new account").tag("new_account")
                    Text("Creator uses an existing account").tag("existing_account")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("brand.campaign-editor.creator-account-setup")
                field("Minimum followers", text: $form.followerMinimum)
                    .keyboardType(.numberPad)
                formatNote("Optional. Leave blank if there is no follower minimum.", symbol: "person.2")
                if form.creatorAccountSetup == "existing_account" {
                    Picker("Minimum account age", selection: $form.accountAgeMinimum) {
                        Text("No minimum").tag("none")
                        Text("3 months").tag("3_months")
                        Text("6 months").tag("6_months")
                        Text("1 year").tag("1_year")
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("brand.campaign-editor.account-age-minimum")
                }
                requiredPlatformPicker
                if let accountRequirementNotice {
                    formatNote(accountRequirementNotice, symbol: "info.circle")
                }
                field("Revision rounds", text: $form.revisionRounds)
                    .keyboardType(.numberPad)
                formatNote("Use a whole number. Leave blank when revision rounds aren’t specified.",
                           symbol: "number")
                area("Usage terms", text: $form.usageTerms, required: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                editorSectionHeading("Meta Ads scope")
                area("Creative scope", text: $form.creativeScope, required: true)
                field("Planned Meta ad budget", text: $form.plannedAdBudget)
                    .keyboardType(.decimalPad)
                field("Ad budget currency", text: $form.adBudgetCurrencyCode)
                    .textInputAutocapitalization(.characters)
                if let budgetIssue = CampaignMetaAdsBudgetRules.readinessIssue(
                    amount: form.plannedAdBudget,
                    currencyCode: form.adBudgetCurrencyCode
                ) {
                    Label(budgetIssue, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("brand.campaign-editor.meta-budget-error")
                } else {
                    formatNote("Planned budget is optional. Use a supported ISO currency code and its decimal precision.",
                               symbol: "info.circle")
                }
                area("Ad usage and permission terms", text: $form.usageTerms, required: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        }
    }

    private var ugcPostingModelSuggestions: some View {
        Menu {
            ForEach(UGCCampaignPostingModelSuggestion.allCases) { suggestion in
                Button(suggestion.rawValue) {
                    form.postingModel = suggestion.rawValue
                }
            }
        } label: {
            Label("Use a posting model suggestion", systemImage: "text.badge.plus")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityHint("Fills the posting model field. You can edit the wording afterward.")
        .accessibilityIdentifier("brand.campaign-editor.ugc-posting-suggestions")
    }

    private var compensationAndDeliverables: some View {
        VStack(alignment: .leading, spacing: 14) {
            subsectionHeading("Compensation", symbol: "dollarsign.circle")
            field("Flat payout", text: $form.flatPay).keyboardType(.decimalPad)
            field("Payout currency", text: $form.currencyCode)
                .textInputAutocapitalization(.characters)
            if let payoutIssue = CampaignEditorAmountRules.readinessIssue(
                amount: form.flatPay, currencyCode: form.currencyCode
            ) {
                Label(payoutIssue, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("brand.campaign-editor.flat-payout-error")
            }
            formatNote("Use a three-letter currency code and at most the currency’s allowed decimal places.",
                       symbol: "info.circle")
            area("Commission terms", text: $form.commissionTerms)
            area("Product terms", text: $form.productTerms)
            area("Reimbursement terms", text: $form.reimbursementTerms)

            subsectionHeading("Deliverables", symbol: "checklist")
            area("Deliverables overview", text: $form.deliverablesSummary, required: true)
            deliverableItemsEditor

            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $form.hasDueDate) {
                    Label("Set campaign due date", systemImage: "calendar")
                        .font(.subheadline.weight(.semibold))
                }
                .tint(CosignTheme.purple)
                if form.hasDueDate {
                    DatePicker("Campaign due date", selection: $form.dueDate,
                               displayedComponents: [.date, .hourAndMinute])
                }
            }
            .padding(.vertical, 12)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(CosignTheme.controlBorder(isDark: dark))
                    .frame(height: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var creatorRequirements: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Account or platform requirements", text: $form.accountRequirements)
            multiAccountRequirementEditor
            area("Rights summary", text: $form.rightsSummary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var multiAccountRequirementEditor: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Require two accounts from a platform")
                .font(.headline).foregroundStyle(ink)
            Text("Require two verified accounts on the same platform to apply.")
                .font(.footnote).foregroundStyle(muted)
            ForEach(multiAccountPlatformOptions, id: \.self) { platform in
                let alreadyRequired = form.requiredTwoAccountPlatforms.contains(platform)
                Toggle(isOn: Binding(
                    get: { form.requiredTwoAccountPlatforms.contains(platform) },
                    set: { enabled in
                        if enabled && !form.requiredTwoAccountPlatforms.contains(platform) {
                            form.requiredTwoAccountPlatforms.append(platform)
                        } else if !enabled {
                            form.requiredTwoAccountPlatforms.removeAll { $0 == platform }
                        }
                    }
                )) {
                    Text(platformLabel(platform))
                }
                .tint(CosignTheme.purple)
                .disabled(unsupportedPlatformValue != nil && !alreadyRequired)
            }
            if unsupportedPlatformValue != nil {
                Text("Choose a supported required platform before adding two-account requirements.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    private var requiredPlatformPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Required platform", required: false)
            Picker(selection: requiredPlatformSelection) {
                Text("No platform requirement").tag("")
                if let unsupportedPlatformValue {
                    Text("Unrecognized: \(unsupportedPlatformValue)")
                        .tag(unsupportedPlatformTag(unsupportedPlatformValue))
                }
                ForEach(supportedUGCPlatforms, id: \.self) { platform in
                    Text(platformLabel(platform)).tag(platform.rawValue)
                }
            } label: {
                HStack(spacing: 10) {
                    Text(requiredPlatformDisplayLabel)
                        .font(.body)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 58 : 48)
                .background(surface, in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous)
                    .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
            }
            .pickerStyle(.menu)
            .accessibilityLabel("Required platform, \(requiredPlatformDisplayLabel)")
            .accessibilityHint("Choose a supported platform or leave the campaign open to all platforms.")
            if unsupportedPlatformValue != nil {
                formatNote("This saved platform value can’t be used for Creator applications. Choose a supported platform or clear it.",
                           symbol: "exclamationmark.triangle")
            }
        }
    }

    private var requiredPlatformSelection: Binding<String> {
        Binding(
            get: {
                let raw = form.requiredPlatform.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else { return "" }
                if let platform = normalizedRequiredPlatform(raw) { return platform.rawValue }
                return unsupportedPlatformTag(raw)
            },
            set: { selection in
                if selection.hasPrefix("unsupported:") {
                    form.requiredPlatform = String(selection.dropFirst("unsupported:".count))
                } else {
                    form.requiredPlatform = selection
                }
            }
        )
    }

    private var requiredPlatformDisplayLabel: String {
        let raw = form.requiredPlatform.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "No platform requirement" }
        if let platform = normalizedRequiredPlatform(raw) { return platformLabel(platform) }
        return "Unrecognized: \(raw)"
    }

    private var unsupportedPlatformValue: String? {
        let raw = form.requiredPlatform.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, normalizedRequiredPlatform(raw) == nil else { return nil }
        return raw
    }

    private var supportedUGCPlatforms: [CosignSocialPlatform] {
        [.tiktok, .tiktokShop, .instagram, .facebook, .youtube]
    }

    private func unsupportedPlatformTag(_ value: String) -> String {
        "unsupported:\(value)"
    }

    private func normalizedRequiredPlatform(_ raw: String) -> CosignSocialPlatform? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalized = value == "tiktok shop" ? "tiktok_shop" : value
        return CosignSocialPlatform(rawValue: normalized)
    }

    private func reconcileAccountRequirements(oldPlatform: String, newPlatform: String) {
        accountRequirementNotice = nil
        guard activeSection == .format, kind == .ugc, oldPlatform != newPlatform else { return }
        let available = Set(multiAccountPlatformOptions(for: newPlatform))
        let removed = form.requiredTwoAccountPlatforms.filter { !available.contains($0) }
        guard !removed.isEmpty else { return }
        form.requiredTwoAccountPlatforms.removeAll { !available.contains($0) }
        let names = removed.map(platformLabel).joined(separator: ", ")
        let target = normalizedRequiredPlatform(newPlatform).map(platformLabel)
        accountRequirementNotice = target.map {
            "Removed the two-account requirement for \(names) because the required platform is now \($0)."
        } ?? "Removed the two-account requirement for \(names) because no platform is required."
    }

    private var multiAccountPlatformOptions: [CosignSocialPlatform] {
        multiAccountPlatformOptions(for: form.requiredPlatform)
    }

    private func multiAccountPlatformOptions(for raw: String) -> [CosignSocialPlatform] {
        switch kind {
        case .tiktokShop:
            return [.tiktokShop]
        case .metaAds:
            return [.instagram, .facebook]
        case .ugc:
            if let required = normalizedRequiredPlatform(raw) {
                return [required]
            }
            return [.tiktok, .tiktokShop, .instagram, .facebook, .youtube]
        }
    }

    private func platformLabel(_ platform: CosignSocialPlatform) -> String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }

    private var shopPhotos: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 5) {
                        photoSectionTitle
                        photoThresholdBadge
                    }
                } else {
                    HStack(spacing: 8) {
                        photoSectionTitle
                        Spacer(minLength: 4)
                        photoThresholdBadge
                    }
                }
            }
            Text("Add 3–10 product photos before publishing.")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(form.productImagePaths.indices, id: \.self) { index in
                        VStack(spacing: 5) {
                            let path = form.productImagePaths[index]
                            ZStack {
                                if let url = photoPreviews[path] {
                                    AsyncImage(url: url) { phase in
                                        if let image = phase.image {
                                            image.resizable().scaledToFill()
                                        } else if phase.error != nil {
                                            unavailableShopPhotoPreview
                                        } else {
                                            ProgressView().tint(accent)
                                        }
                                    }
                                } else {
                                    Text("Photo \(index + 1)")
                                        .font(.caption).foregroundStyle(muted)
                                }
                            }
                            .frame(width: 126, height: 105)
                            .clipped()
                            .background(CosignTheme.selectionSurface(isDark: dark),
                                        in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                            HStack(spacing: 4) {
                                Button("←") { movePhoto(index, by: -1) }
                                    .disabled(pendingPhoto != nil || photoRecoveryNeedsDiscard ||
                                              photoPreparationRequestID != nil ||
                                              activePhotoUploadRequestID != nil || index == 0)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .accessibilityLabel("Move photo \(index + 1) left")
                                Button("→") { movePhoto(index, by: 1) }
                                    .disabled(pendingPhoto != nil || photoRecoveryNeedsDiscard ||
                                              photoPreparationRequestID != nil ||
                                              activePhotoUploadRequestID != nil ||
                                              index == form.productImagePaths.count - 1)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .accessibilityLabel("Move photo \(index + 1) right")
                                Button("×") { form.productImagePaths.remove(at: index) }
                                    .disabled(pendingPhoto != nil || photoRecoveryNeedsDiscard ||
                                              photoPreparationRequestID != nil ||
                                              activePhotoUploadRequestID != nil)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .accessibilityLabel("Remove photo \(index + 1)")
                            }
                            ShopPhotoPicker(label: "Replace") { item in
                                Task { await selectPhoto(item, replaceIndex: index) }
                            }
                            .disabled(pendingPhoto != nil || photoRecoveryNeedsDiscard ||
                                      photoPreparationRequestID != nil ||
                                      activePhotoUploadRequestID != nil)
                            .font(.caption2)
                            .frame(minHeight: 44)
                            .accessibilityLabel("Replace photo \(index + 1)")
                        }
                        .frame(width: 142)
                    }
                    if form.productImagePaths.count < 10 {
                        ShopPhotoPicker(label: "+ Add photo") { item in
                            Task { await selectPhoto(item, replaceIndex: nil) }
                        }
                        .disabled(pendingPhoto != nil || photoRecoveryNeedsDiscard ||
                                  photoPreparationRequestID != nil ||
                                  activePhotoUploadRequestID != nil)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .frame(minWidth: 126, minHeight: 105)
                        .background(CosignTheme.selectionSurface(isDark: dark),
                                    in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        .accessibilityLabel("Add product photo")
                    }
                }
            }
            if photoPreparationRequestID != nil {
                ProgressView("Preparing photo…")
            } else if uploadingPhoto {
                ProgressView("Uploading photo…")
            }
            if let photoError {
                Text(photoError).font(.caption).foregroundStyle(errorInk)
            }
            if pendingPhoto != nil, !uploadingPhoto, activePhotoUploadRequestID == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A photo upload was interrupted. Retry the same photo or clear its local retry.")
                        .font(.caption).foregroundStyle(muted)
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 2) {
                                Button("Retry same photo") { Task { await sendPhoto() } }
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                Button("Discard local retry") { discardPendingPhoto() }
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                        } else {
                            HStack(spacing: 8) {
                                Button("Retry same photo") { Task { await sendPhoto() } }
                                    .frame(minHeight: 44)
                                Button("Discard local retry") { discardPendingPhoto() }
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                    .font(.caption)
                }
            }
            if photoRecoveryNeedsDiscard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("An interrupted photo retry could not be read from this device. Clear it before selecting another photo.")
                        .font(.caption).foregroundStyle(muted)
                    Button("Clear unreadable retry") { clearUnreadablePhotoRetry() }
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
            Text("JPEG photos up to 5 MB each. Order saves with this draft.")
                .font(.caption2).foregroundStyle(muted)
        }
        .padding(.top, 10)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(CosignTheme.controlBorder(isDark: dark))
                .frame(height: 1)
        }
    }

    private var photoSectionTitle: some View {
        Text("Product photos")
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .accessibilityAddTraits(.isHeader)
    }

    private var photoThresholdBadge: some View {
        Label(photoThresholdText, systemImage: form.productImagePaths.count >= 3 &&
             form.productImagePaths.count <= 10 ? "checkmark.circle.fill" : "photo.badge.exclamationmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(form.productImagePaths.count >= 3 && form.productImagePaths.count <= 10
                             ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                             : (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Product photos: \(photoThresholdText)")
    }

    private var deliverableItemsEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 5) {
                        subsectionHeading("Deliverable checklist", symbol: "checklist")
                        deliverableCountLabel
                    }
                } else {
                    HStack(alignment: .center) {
                        subsectionHeading("Deliverable checklist", symbol: "checklist")
                        Spacer(minLength: 6)
                        deliverableCountLabel
                    }
                }
            }
            Text("List submissions here. Timing and pay stay at campaign level.")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(form.deliverableItems.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Item \(index + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    TextField("Title", text: $form.deliverableItems[index].title)
                        .textFieldStyle(.plain)
                        .textInputAutocapitalization(.sentences)
                        .focused($editorKeyboardFocused)
                        .accessibilityLabel("Deliverable \(index + 1) title")
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(surface, in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Instructions · optional")
                            .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                        TextEditor(text: Binding(
                            get: { form.deliverableItems[index].instructions ?? "" },
                            set: { form.deliverableItems[index].instructions = $0 }
                        ))
                        .scrollContentBackground(.hidden)
                        .focused($editorKeyboardFocused)
                        .frame(minHeight: 72)
                        .padding(9)
                        .accessibilityLabel("Deliverable \(index + 1) instructions, optional")
                        .background(surface, in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous).strokeBorder(
                            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
                        ))
                    }
                    deliverableItemActions(for: index)
                }
                .padding(13)
                .padding(.vertical, 8)
                .overlay(alignment: .top) {
                    if index > form.deliverableItems.startIndex {
                        Rectangle()
                            .fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1)
                    }
                }
            }
            Button {
                form.deliverableItems.append(CampaignDeliverableDefinition())
            } label: {
                Label(form.deliverableItems.count >= 50 ? "Checklist limit reached" : "Add checklist item",
                      systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(form.deliverableItems.count >= 50)
            .buttonStyle(.bordered)
            .tint(CosignTheme.selectionAccent(isDark: dark))
        }
    }

    private var deliverableCountLabel: some View {
        Text("\(form.deliverableItems.count) / 50")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(muted)
            .accessibilityLabel("\(form.deliverableItems.count) of 50 checklist items")
    }

    @ViewBuilder
    private func deliverableItemActions(for index: Int) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    moveDeliverableButton("Move up", index: index, by: -1)
                    moveDeliverableButton("Move down", index: index, by: 1)
                    removeDeliverableButton(at: index)
                }
            } else {
                HStack {
                    moveDeliverableButton("Move up", index: index, by: -1)
                    moveDeliverableButton("Move down", index: index, by: 1)
                    Spacer()
                    removeDeliverableButton(at: index)
                }
            }
        }
        .font(.caption.weight(.semibold))
    }

    private func moveDeliverableButton(_ title: String, index: Int, by offset: Int) -> some View {
        Button(title) { moveDeliverable(index, by: offset) }
            .disabled(!form.deliverableItems.indices.contains(index + offset))
            .frame(minHeight: 44)
    }

    private func removeDeliverableButton(at index: Int) -> some View {
        Button("Remove") { form.deliverableItems.remove(at: index) }
            .foregroundStyle(errorInk)
            .frame(minHeight: 44)
    }

    private func moveDeliverable(_ index: Int, by offset: Int) {
        let destination = index + offset
        guard form.deliverableItems.indices.contains(index),
              form.deliverableItems.indices.contains(destination) else { return }
        form.deliverableItems.swapAt(index, destination)
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 15) {
            formatNote("Reference links must use HTTP or HTTPS.", symbol: "link")
            ForEach(0..<3, id: \.self) { index in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Example \(index + 1)").font(.headline).foregroundStyle(ink)
                    field("What should the creator notice?",
                          text: $form.examples[index].note)
                    field("Video or reference link", text: $form.examples[index].url)
                        .textInputAutocapitalization(.never)
                    if let message = CampaignEditorURLRules.optionalHTTPURLIssue(
                        form.examples[index].url, label: "Video example \(index + 1)"
                    ) {
                        fieldError(
                            message,
                            identifier: "brand.campaign-editor.example-\(index + 1)-url-error"
                        )
                    }
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) {
                    if index < 2 {
                        Rectangle()
                            .fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func field(
        _ label: String,
        text: Binding<String>,
        required: Bool = false,
        wrapsAtAccessibilitySize: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(label, required: required)
            Group {
                if wrapsAtAccessibilitySize && dynamicTypeSize.isAccessibilitySize {
                    TextField(label, text: text, axis: .vertical)
                        .lineLimit(1...4)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    TextField(label, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(.body)
            .focused($editorKeyboardFocused)
            .accessibilityLabel(required ? "\(label), required" : label)
            .padding(.horizontal, 12)
            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 58 : 48)
            .background(surface, in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous)
                .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
        }
    }

    private func area(_ label: String, text: Binding<String>, required: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(label, required: required)
            TextEditor(text: text)
                .scrollContentBackground(.hidden)
                .font(.body)
                .focused($editorKeyboardFocused)
                .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 104)
                .padding(9)
                .accessibilityLabel(required ? "\(label), required" : label)
                .background(surface, in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius, style: .continuous).strokeBorder(
                    CosignTheme.controlBorder(isDark: dark), lineWidth: 1
                ))
        }
    }

    private func fieldLabel(_ label: String, required: Bool) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    if required {
                        Text("Required")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(muted)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    if required {
                        Text("Required")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(muted)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func fieldError(_ message: String, identifier: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(errorInk)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(identifier)
    }

    private func editorSectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func subsectionHeading(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func formatNote(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 3)
    }

    @MainActor private func load() async {
        let requestedCampaignID = campaignID
        let requestedWorkspaceID = workspaceID
        let requestID = UUID()
        activeLoadRequestID = requestID
        photoPreparationRequestID = nil
        activePhotoUploadRequestID = nil
        uploadingPhoto = false
        needsResumeValidation = scenePhase != .active
        validatingResume = false
        resumeValidationError = nil
        loading = true
        loadError = nil
        campaignState = "draft"
        accountRequirementNotice = nil
        pendingLocalDraftRecovery = nil
        localDraftRecoveryMessage = nil
        localDraftRecoveryError = nil
        photoRecoveryNeedsDiscard = false
        photoError = nil
        do {
            let authClient = try CosignBackend.client
            let user = try await authClient.auth.session.user
            let expectedActorID = user.id
            guard let snapshot = try await CampaignSnapshotService.loadLatest(
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ),
                  isCurrentLoad(requestID, campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID),
                  snapshot.campaign.brand_workspace_id == requestedWorkspaceID,
                  snapshot.campaign.kind == snapshot.version.kind,
                  let financialTerms = snapshot.financialTerms else {
                throw CampaignEditorError.invalid("This campaign draft is unavailable.")
            }
            guard isCurrentLoad(requestID, campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID),
                  authClient.auth.currentSession?.user.id == expectedActorID else {
                if authClient.auth.currentSession?.user.id != expectedActorID {
                    throw CampaignEditorError.accountChanged
                }
                return
            }
            let storedAttempts = try CampaignEditorAttemptStore.loadAll(
                actorID: user.id, workspaceID: requestedWorkspaceID, campaignID: requestedCampaignID
            )
            guard storedAttempts.allSatisfy({ $0.kind == snapshot.campaign.kind }) else {
                throw CampaignEditorError.invalid("An earlier campaign action can’t be resumed safely.")
            }
            campaignState = snapshot.campaign.state
            let terminalRetry = CampaignPublicationReconciliation.isEnded(campaignState)
                && storedAttempts.contains { $0.operation == .publication || $0.operation == .intake }
            guard terminalRetry || ["draft", "published", "paused"].contains(snapshot.campaign.state) else {
                let message = snapshot.campaign.state == "pending_checks"
                    ? "Campaign checks are in progress. Editing will be available when they finish."
                    : "This campaign can’t be edited in its current status."
                throw CampaignEditorError.invalid(message)
            }
            var localDraft: StoredCampaignEditorLocalDraft?
            do {
                localDraft = try CampaignEditorLocalDraftStore.load(
                    actorID: user.id, workspaceID: requestedWorkspaceID,
                    campaignID: requestedCampaignID
                )
            } catch {
                localDraftRecoveryError = "A local edit copy couldn’t be read. The saved campaign is still available."
            }
            kind = snapshot.campaign.kind
            actorID = user.id
            inviteOnly = snapshot.campaign.visibility == .inviteOnly
            form = CampaignEditorForm(snapshot: snapshot, financialTerms: financialTerms)
            confirmedForm = form
            version = snapshot.version.version
            firstPublishableDraft = snapshot.campaign.state == "draft"
            published = snapshot.campaign.state == "published"
            publishedVersion = snapshot.campaign.published_version
            intake = published ? snapshot.campaign.application_intake : nil
            intakePublishedVersion = snapshot.campaign.published_version
            loadingIntake = published
            changingIntake = false
            saving = false
            publishing = false
            pendingIntake = nil
            confirmingIntake = nil
            intakeError = nil
            intakeMessage = nil
            confirmPublication = false
            pendingPublication = nil
            publicationError = nil
            publicationMessage = nil
            pending = nil
            pendingPhoto = nil
            photoRecoveryNeedsDiscard = false
            photoError = nil
            saveError = nil
            saveMessage = nil
            activeSection = .campaign
            for stored in storedAttempts {
                switch stored.operation {
                case .save:
                    guard let expectedVersion = stored.expectedVersion,
                          let savedForm = stored.form else {
                        throw CampaignEditorAttemptStoreError.unavailable
                    }
                    pending = CampaignEditorSaveAttempt(
                        actorID: user.id, campaignID: requestedCampaignID,
                        workspaceID: requestedWorkspaceID,
                        form: savedForm, payload: try makePayload(savedForm),
                        expectedVersion: expectedVersion, requestID: stored.requestID
                    )
                    form = savedForm
                    saveError = "A previous draft save is unconfirmed. Retry it before saving newer edits."
                case .publication:
                    guard let expectedVersion = stored.expectedVersion else {
                        throw CampaignEditorAttemptStoreError.unavailable
                    }
                    pendingPublication = CampaignPublicationAttempt(
                        actorID: user.id, campaignID: requestedCampaignID,
                        workspaceID: requestedWorkspaceID,
                        expectedVersion: expectedVersion,
                        requestID: stored.requestID
                    )
                    publicationError = "A previous publication is unconfirmed. Retry the same request to check it."
                    activeSection = .review
                case .intake:
                    guard let expectedPublishedVersion = stored.expectedPublishedVersion,
                          let expectedIntake = stored.expectedIntake else {
                        throw CampaignEditorAttemptStoreError.unavailable
                    }
                    pendingIntake = CampaignIntakeAttempt(
                        actorID: user.id, campaignID: requestedCampaignID,
                        workspaceID: requestedWorkspaceID,
                        expectedPublishedVersion: expectedPublishedVersion,
                        expectedIntake: expectedIntake, requestID: stored.requestID
                    )
                    intakeError = "A previous application-intake change is unconfirmed. Retry it to check the current status."
                    activeSection = .review
                }
            }
            if terminalRetry {
                loadError = "This listing has ended. Retry the saved request to check its result."
                loading = false
                return
            }
            if let localDraft {
                if CampaignEditorDraftRecoveryPolicy.matchesCurrentVersion(
                    savedActorID: localDraft.actorID,
                    savedWorkspaceID: localDraft.workspaceID,
                    savedCampaignID: localDraft.campaignID,
                    savedKind: localDraft.kind,
                    savedVersion: localDraft.baseVersion,
                    actorID: user.id,
                    workspaceID: requestedWorkspaceID,
                    campaignID: requestedCampaignID,
                    kind: snapshot.campaign.kind,
                    currentVersion: snapshot.version.version
                ) {
                    if localDraft.form != confirmedForm {
                        if CampaignEditorDraftRecoveryPolicy.shouldDeferLocalDraftDuringSaveRetry(
                            hasPendingSave: pending != nil,
                            localFormMatchesPendingSave: pending?.form == localDraft.form,
                            localFormDiffersFromConfirmedForm: localDraft.form != confirmedForm
                        ) {
                            pendingLocalDraftRecovery = localDraft
                        } else {
                            form = localDraft.form
                            localDraftRecoveryMessage = "Restored unsaved edits from this device."
                        }
                    }
                } else if CampaignEditorDraftRecoveryPolicy.belongsToCurrentCampaign(
                    savedActorID: localDraft.actorID,
                    savedWorkspaceID: localDraft.workspaceID,
                    savedCampaignID: localDraft.campaignID,
                    savedKind: localDraft.kind,
                    savedVersion: localDraft.baseVersion,
                    actorID: user.id,
                    workspaceID: requestedWorkspaceID,
                    campaignID: requestedCampaignID,
                    kind: snapshot.campaign.kind
                ) {
                    if CampaignEditorDraftRecoveryPolicy.shouldOfferOlderVersionRecovery(
                        localFormMatchesConfirmedForm: localDraft.form == confirmedForm,
                        localFormMatchesPendingSave: pending?.form == localDraft.form
                    ) {
                        pendingLocalDraftRecovery = localDraft
                    }
                } else {
                    localDraftRecoveryError = "A local edit copy couldn’t be matched to this campaign."
                }
            }
            do {
                if let storedPhoto = try ShopMediaService.loadPendingUpload(
                    campaignID: requestedCampaignID,
                    actorID: user.id,
                    workspaceID: requestedWorkspaceID
                ) {
                    if form.productImagePaths.contains(storedPhoto.plan.storagePath) {
                        try ShopMediaService.clearPendingUpload(
                            plan: storedPhoto.plan, actorID: user.id,
                            workspaceID: requestedWorkspaceID
                        )
                    } else {
                        pendingPhoto = PendingShopPhoto(
                            data: storedPhoto.data, plan: storedPhoto.plan,
                            actorID: storedPhoto.actorID, workspaceID: storedPhoto.workspaceID,
                            replaceIndex: storedPhoto.replaceIndex
                        )
                        activeSection = .format
                    }
                }
            } catch {
                photoRecoveryNeedsDiscard = true
                photoError = "An interrupted photo retry could not be recovered. Clear it from the product photos section before continuing."
                activeSection = .format
            }
            loading = false
            if pendingLocalDraftRecovery == nil { persistLocalDraftRecovery() }
            if published { await refreshIntake() }
        } catch {
            guard isCurrentLoad(requestID, campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID) else {
                return
            }
            if (error as? CampaignSnapshotServiceError)?.deniesEditing == true {
                resetForAuthChange(nextOwnerID: nil)
            }
            loading = false
            loadError = CampaignEditorLoadErrorPresentation.message(for: error)
        }
    }

    @MainActor private func isCurrentLoad(
        _ requestID: UUID, campaignID requestedCampaignID: UUID, workspaceID requestedWorkspaceID: UUID
    ) -> Bool {
        !Task.isCancelled && activeLoadRequestID == requestID &&
        campaignID == requestedCampaignID && workspaceID == requestedWorkspaceID
    }

    @MainActor private func isCurrentEditorContext(
        campaignID requestedCampaignID: UUID,
        workspaceID requestedWorkspaceID: UUID,
        expectedActorID: UUID? = nil
    ) -> Bool {
        campaignID == requestedCampaignID && workspaceID == requestedWorkspaceID &&
            (expectedActorID == nil || actorID == expectedActorID)
    }

    @MainActor private func isCurrentEditorContext(_ attempt: CampaignEditorSaveAttempt) -> Bool {
        isCurrentEditorContext(
            campaignID: attempt.campaignID,
            workspaceID: attempt.workspaceID,
            expectedActorID: attempt.actorID
        )
    }

    @MainActor private func isCurrentEditorContext(_ attempt: CampaignPublicationAttempt) -> Bool {
        isCurrentEditorContext(
            campaignID: attempt.campaignID,
            workspaceID: attempt.workspaceID,
            expectedActorID: attempt.actorID
        )
    }

    @MainActor private func isCurrentEditorContext(_ attempt: CampaignIntakeAttempt) -> Bool {
        isCurrentEditorContext(
            campaignID: attempt.campaignID,
            workspaceID: attempt.workspaceID,
            expectedActorID: attempt.actorID
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        observedAuthOwnerID = client.auth.currentSession?.user.id

        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            let previousOwnerID = observedAuthOwnerID ?? actorID
            guard CampaignEditorAuthContextPolicy.didChangeIdentity(
                previousOwnerID: previousOwnerID,
                nextOwnerID: nextOwnerID
            ) else { continue }

            observedAuthOwnerID = nextOwnerID
            resetForAuthChange(nextOwnerID: nextOwnerID)
            if nextOwnerID != nil {
                await load()
            }
        }
    }

    @MainActor private func resetForAuthChange(nextOwnerID: UUID?) {
        // Invalidate loads and clear the previous owner's private campaign data
        // before attempting to resolve access for the new session. Retry records
        // remain in their owner-scoped Keychain entries for safe recovery later.
        activeLoadRequestID = UUID()
        actorID = nil
        form = CampaignEditorForm()
        confirmedForm = CampaignEditorForm()
        version = 1
        kind = .tiktokShop
        firstPublishableDraft = false
        published = false
        inviteOnly = false
        campaignState = "draft"
        publishedVersion = nil
        intake = nil
        intakePublishedVersion = nil
        photoPreviews = [:]
        pendingLocalDraftRecovery = nil
        localDraftRecoveryMessage = nil
        localDraftRecoveryError = nil
        pending = nil
        saveError = nil
        saveMessage = nil
        pendingPhoto = nil
        photoRecoveryNeedsDiscard = false
        photoError = nil
        pendingPublication = nil
        publicationError = nil
        publicationMessage = nil
        pendingIntake = nil
        intakeError = nil
        intakeMessage = nil
        confirmPublication = false
        confirmingIntake = nil
        saving = false
        uploadingPhoto = false
        photoPreparationRequestID = nil
        activePhotoUploadRequestID = nil
        publishing = false
        loadingIntake = false
        changingIntake = false
        needsResumeValidation = false
        validatingResume = false
        resumeValidationError = nil
        accountRequirementNotice = nil
        activeSection = .campaign
        editorKeyboardFocused = false
        loading = nextOwnerID != nil
        loadError = nextOwnerID == nil ? "Sign in again to view this campaign." : nil
    }

    @MainActor private func requireCurrentActor(_ expectedID: UUID) async throws {
        let client = try CosignBackend.client
        guard client.auth.currentSession?.user.id == expectedID else {
            throw CampaignEditorError.accountChanged
        }
    }

    @MainActor private func requestResumeValidationIfNeeded(force: Bool = false) {
        if CampaignPublicationReconciliation.isEnded(campaignState), pendingPublication == nil, pendingIntake == nil { return }
        guard (force || scenePhase == .active), needsResumeValidation, !validatingResume,
              !loading, !saving, !publishing, !changingIntake, !loadingIntake,
              !uploadingPhoto, photoPreparationRequestID == nil,
              activePhotoUploadRequestID == nil else { return }
        Task { await validateAfterResume() }
    }

    @MainActor private func validateAfterResume() async {
        guard needsResumeValidation, !validatingResume, !loading, !saving, !publishing,
              !changingIntake, !loadingIntake, !uploadingPhoto,
              photoPreparationRequestID == nil, activePhotoUploadRequestID == nil,
              let expectedActorID = actorID else { return }
        let requestedCampaignID = campaignID
        let requestedWorkspaceID = workspaceID
        validatingResume = true
        resumeValidationError = nil

        let refreshed = await reconcileDraftConflict(
            campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID,
            expectedActorID: expectedActorID
        )
        guard isCurrentEditorContext(
            campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID,
            expectedActorID: expectedActorID
        ) else { return }
        guard refreshed else {
            resumeValidationError = saveError ?? "The latest campaign status could not be checked. Retry before saving or publishing."
            validatingResume = false
            return
        }

        if published {
            await refreshIntake()
            guard isCurrentEditorContext(
                campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ) else { return }
            if intakeError != nil {
                resumeValidationError = "The latest application status could not be checked. Retry before changing intake or publishing."
                validatingResume = false
                return
            }
        }

        needsResumeValidation = false
        resumeValidationError = nil
        validatingResume = false
    }

    @MainActor private func reconcileDraftConflict(
        campaignID requestedCampaignID: UUID,
        workspaceID requestedWorkspaceID: UUID,
        expectedActorID: UUID,
        confirmedSave: (version: Int, form: CampaignEditorForm)? = nil,
        confirmedListing: CampaignListingReceipt? = nil
    ) async -> Bool {
        let loadID = activeLoadRequestID
        do {
            guard let snapshot = try await CampaignSnapshotService.loadLatest(
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ), isCurrentEditorContext(
                campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ), snapshot.campaign.brand_workspace_id == requestedWorkspaceID,
                  snapshot.campaign.kind == snapshot.version.kind,
                  let financialTerms = snapshot.financialTerms else {
                throw CampaignEditorError.invalid("The latest campaign version is unavailable.")
            }
            let authClient = try CosignBackend.client
            guard isCurrentEditorContext(
                campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ), loadID == activeLoadRequestID, !Task.isCancelled,
                  authClient.auth.currentSession?.user.id == expectedActorID else {
                throw CampaignEditorError.accountChanged
            }
            let editable = ["draft", "published", "paused"].contains(snapshot.campaign.state)
            if let confirmedListing,
               !CampaignPublicationReconciliation.acceptsReceiptReadback(
                receiptVersion: confirmedListing.version, displayedVersion: publishedVersion,
                state: snapshot.campaign.state, publishedVersion: snapshot.campaign.published_version
               ) {
                throw CampaignEditorError.unexpectedVersion
            }
            guard CampaignEditorDraftRecoveryPolicy.acceptsLatestVersion(
                snapshot.version.version, displayed: version, saved: confirmedSave?.version
            ) else { throw CampaignEditorError.unexpectedVersion }
            let latestLocalForm = form
            let preserveLocalEdits = CampaignEditorDraftRecoveryPolicy.shouldKeepLocalForm(
                differsFromConfirmed: latestLocalForm != confirmedForm,
                matchesSavedAttempt: confirmedSave?.form == latestLocalForm
            )
            kind = snapshot.campaign.kind
            inviteOnly = snapshot.campaign.visibility == .inviteOnly
            confirmedForm = CampaignEditorForm(snapshot: snapshot, financialTerms: financialTerms)
            form = preserveLocalEdits ? latestLocalForm : confirmedForm
            version = snapshot.version.version
            firstPublishableDraft = snapshot.campaign.state == "draft"
            published = snapshot.campaign.state == "published"
            campaignState = snapshot.campaign.state
            publishedVersion = snapshot.campaign.published_version
            loadingIntake = false
            if published {
                intake = snapshot.campaign.application_intake
                intakePublishedVersion = snapshot.campaign.published_version
            } else {
                intake = nil
                intakePublishedVersion = nil
            }
            confirmPublication = false
            saveMessage = nil
            if !editable {
                if let confirmedListing, let publishedVersion {
                    loadError = confirmedListing.message(
                        state: campaignState, currentVersion: publishedVersion, intake: intake, inviteOnly: inviteOnly
                    )
                } else {
                    loadError = "This campaign can’t be edited in its current status."
                }
            }
            persistLocalDraftRecovery()
            if confirmedSave == nil, confirmedListing == nil { onSaved() }
            return true
        } catch {
            guard isCurrentEditorContext(
                campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ), loadID == activeLoadRequestID, !Task.isCancelled else { return false }
            if let snapshotError = error as? CampaignSnapshotServiceError, snapshotError.deniesEditing {
                resetForAuthChange(nextOwnerID: nil)
                loadError = snapshotError.localizedDescription
                return false
            }
            if confirmedListing == nil {
                saveError = (error as? CampaignSnapshotServiceError)?.localizedDescription
                    ?? "The campaign version couldn’t be refreshed. Your edits are still here; retry loading before saving again."
            }
            return false
        }
    }

    @MainActor private func loadPhotoPreviews() async {
        let requestedCampaignID = campaignID
        guard loadError == nil, let expectedActorID = actorID else { return }
        let paths = form.productImagePaths
        photoPreviews = [:]
        var next: [String: URL] = [:]
        for path in paths {
            guard !Task.isCancelled, campaignID == requestedCampaignID,
                  actorID == expectedActorID,
                  form.productImagePaths == paths else { return }
            if let url = try? await ShopMediaService.previewURL(
                campaignID: requestedCampaignID, storagePath: path,
                expectedOwnerID: expectedActorID
            ) {
                next[path] = url
            }
        }
        guard !Task.isCancelled, campaignID == requestedCampaignID,
              actorID == expectedActorID,
              form.productImagePaths == paths else { return }
        photoPreviews = next
    }

    private func movePhoto(_ index: Int, by direction: Int) {
        let target = index + direction
        guard photoPreparationRequestID == nil, activePhotoUploadRequestID == nil,
              pendingPhoto == nil, !photoRecoveryNeedsDiscard else { return }
        guard form.productImagePaths.indices.contains(index),
              form.productImagePaths.indices.contains(target) else { return }
        form.productImagePaths.swapAt(index, target)
    }

    @MainActor private func selectPhoto(
        _ item: PhotosPickerItem, replaceIndex: Int?
    ) async {
        guard pendingPhoto == nil, !uploadingPhoto,
              !photoRecoveryNeedsDiscard,
              photoPreparationRequestID == nil, activePhotoUploadRequestID == nil,
              !needsResumeValidation, !validatingResume,
              let expectedActorID = actorID else { return }
        let requestedCampaignID = campaignID
        let requestedWorkspaceID = workspaceID
        let selectionID = UUID()
        photoPreparationRequestID = selectionID
        photoError = nil
        defer {
            if photoPreparationRequestID == selectionID {
                photoPreparationRequestID = nil
            }
        }
        do {
            guard let original = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: original),
                  let jpeg = image.jpegData(compressionQuality: 0.85) else {
                throw CampaignEditorError.invalid("Choose a readable product photo.")
            }
            guard isCurrentPhotoSelection(
                selectionID, campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID, actorID: expectedActorID
            ) else { return }
            try await requireCurrentActor(expectedActorID)
            guard isCurrentPhotoSelection(
                selectionID, campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID, actorID: expectedActorID
            ) else { return }
            let plan = try ShopMediaService.makePlan(
                campaignID: requestedCampaignID, contentType: "image/jpeg", byteCount: jpeg.count
            )
            try ShopMediaService.savePendingUpload(
                data: jpeg, plan: plan, actorID: expectedActorID,
                workspaceID: requestedWorkspaceID, replaceIndex: replaceIndex
            )
            pendingPhoto = PendingShopPhoto(
                data: jpeg, plan: plan, actorID: expectedActorID,
                workspaceID: requestedWorkspaceID, replaceIndex: replaceIndex
            )
            await sendPhoto()
        } catch {
            guard isCurrentPhotoSelection(
                selectionID, campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID, actorID: expectedActorID
            ) else { return }
            if error is CampaignEditorError {
                photoError = error.localizedDescription
            } else if let mediaError = error as? ShopMediaError {
                switch mediaError {
                case .pendingUploadUnavailable:
                    photoError = "This photo could not be saved securely for retry. Check device storage, then select it again."
                case .unreadablePendingUpload:
                    photoRecoveryNeedsDiscard = true
                    photoError = "A saved photo retry could not be read. Clear it before selecting another photo."
                case .differentPendingUpload:
                    photoRecoveryNeedsDiscard = true
                    photoError = "Another photo retry is saved for this campaign. Clear that retry before selecting another photo."
                case .invalidImage:
                    photoError = "Choose a readable product photo smaller than 5 MB."
                case .accountChanged:
                    photoError = "The Brand account changed while preparing this photo. Switch back to the account that opened the campaign to continue."
                case .invalidStoredPath, .unexpectedServerPath:
                    photoError = "The photo upload could not be prepared. Select it again."
                }
            } else {
                photoError = "Choose a readable product photo smaller than 5 MB."
            }
        }
    }

    @MainActor private func isCurrentPhotoSelection(
        _ requestID: UUID, campaignID requestedCampaignID: UUID,
        workspaceID requestedWorkspaceID: UUID, actorID requestedActorID: UUID
    ) -> Bool {
        photoPreparationRequestID == requestID &&
        isCurrentEditorContext(campaignID: requestedCampaignID, workspaceID: requestedWorkspaceID) &&
        actorID == requestedActorID
    }

    @MainActor private func isCurrentPhotoUpload(_ attempt: PendingShopPhoto) -> Bool {
        activePhotoUploadRequestID == attempt.plan.requestID &&
        isCurrentEditorContext(
            campaignID: attempt.plan.campaignID, workspaceID: attempt.workspaceID
        ) && actorID == attempt.actorID
    }

    @MainActor private func sendPhoto() async {
        guard let attempt = pendingPhoto, !uploadingPhoto,
              activePhotoUploadRequestID == nil,
              isCurrentEditorContext(
                campaignID: attempt.plan.campaignID, workspaceID: attempt.workspaceID
              ), actorID == attempt.actorID,
              !needsResumeValidation, !validatingResume else { return }
        activePhotoUploadRequestID = attempt.plan.requestID
        uploadingPhoto = true
        photoError = nil
        defer {
            if activePhotoUploadRequestID == attempt.plan.requestID {
                activePhotoUploadRequestID = nil
                uploadingPhoto = false
            }
        }
        do {
            try await requireCurrentActor(attempt.actorID)
            guard isCurrentPhotoUpload(attempt) else { return }
            let path = try await ShopMediaService.uploadAndRegister(
                data: attempt.data, plan: attempt.plan,
                expectedOwnerID: attempt.actorID
            )
            guard isCurrentPhotoUpload(attempt) else { return }
            if let index = attempt.replaceIndex,
               form.productImagePaths.indices.contains(index) {
                form.productImagePaths[index] = path
            } else if !form.productImagePaths.contains(path) {
                form.productImagePaths.append(path)
            }
            try ShopMediaService.clearPendingUpload(
                plan: attempt.plan, actorID: attempt.actorID,
                workspaceID: attempt.workspaceID
            )
            pendingPhoto = nil
            photoError = nil
        } catch {
            guard isCurrentPhotoUpload(attempt) else { return }
            photoError = "Upload could not be confirmed. Retry this exact photo or discard the pending upload."
        }
    }

    @MainActor private func discardPendingPhoto() {
        guard let attempt = pendingPhoto else { return }
        do {
            try ShopMediaService.clearPendingUpload(
                plan: attempt.plan, actorID: attempt.actorID,
                workspaceID: attempt.workspaceID
            )
            pendingPhoto = nil
            photoError = nil
        } catch {
            photoRecoveryNeedsDiscard = true
            photoError = "The local photo retry could not be cleared. Retry it or try clearing it again."
        }
    }

    @MainActor private func clearUnreadablePhotoRetry() {
        guard photoRecoveryNeedsDiscard, let actorID else { return }
        do {
            try ShopMediaService.discardPendingUpload(
                campaignID: campaignID, actorID: actorID, workspaceID: workspaceID
            )
            pendingPhoto = nil
            photoRecoveryNeedsDiscard = false
            photoError = nil
        } catch {
            photoError = "The saved photo retry could not be cleared from this device."
        }
    }

    @MainActor private func beginSave() async {
        guard !saving, pending == nil, !publishing, pendingPublication == nil,
              pendingPhoto == nil, !photoRecoveryNeedsDiscard,
              pendingIntake == nil, !uploadingPhoto,
              photoPreparationRequestID == nil, activePhotoUploadRequestID == nil,
              !needsResumeValidation, !validatingResume,
              let actorID else { return }
        saveError = nil
        saveMessage = nil
        do {
            let payload = try makePayload(form)
            let requestID = UUID()
            let attempt = CampaignEditorSaveAttempt(
                actorID: actorID, campaignID: campaignID, workspaceID: workspaceID,
                form: form, payload: payload,
                expectedVersion: version, requestID: requestID
            )
            try CampaignEditorAttemptStore.save(StoredCampaignEditorAttempt(
                actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
                kind: kind, operation: .save, requestID: requestID,
                expectedVersion: version, expectedPublishedVersion: nil,
                expectedIntake: nil, form: form
            ))
            pending = attempt
            await sendPending()
        } catch CampaignEditorAttemptStoreError.unavailable,
                CampaignEditorAttemptStoreError.differentAttempt {
            saveError = "Couldn’t save retry details to this device. No server changes were sent."
        } catch {
            saveError = error.localizedDescription
        }
    }

    @MainActor private func beginPublication() async {
        guard canPublish, let actorID else { return }
        let requestID = UUID()
        do {
            try CampaignEditorAttemptStore.save(StoredCampaignEditorAttempt(
                actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
                kind: kind, operation: .publication, requestID: requestID,
                expectedVersion: version, expectedPublishedVersion: nil,
                expectedIntake: nil, form: nil
            ))
        } catch {
            publicationError = "Couldn’t save recovery details. Retry publishing after reloading this campaign."
            return
        }
        pendingPublication = CampaignPublicationAttempt(
            actorID: actorID, campaignID: campaignID, workspaceID: workspaceID,
            expectedVersion: version, requestID: requestID
        )
        await sendPublication()
    }

    @MainActor private func sendPublication() async {
        guard let attempt = pendingPublication, !publishing,
              !loadingIntake, !changingIntake,
              !needsResumeValidation, !validatingResume else { return }
        publishing = true
        publicationError = nil
        publicationMessage = nil
        let loadID = activeLoadRequestID
        defer {
            if loadID == activeLoadRequestID, isCurrentEditorContext(attempt) { publishing = false }
        }
        do {
            try await requireCurrentActor(attempt.actorID)
            let result = try await CampaignPublicationService.publish(
                campaignID: attempt.campaignID, expectedActorID: attempt.actorID,
                expectedVersion: attempt.expectedVersion,
                requestID: attempt.requestID,
                inviteOnly: inviteOnly
            )
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            let refreshed = await reconcileDraftConflict(
                campaignID: attempt.campaignID, workspaceID: attempt.workspaceID,
                expectedActorID: attempt.actorID, confirmedListing: .publication(result)
            )
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            guard refreshed, let publishedVersion else {
                publicationError = "Version \(result) was published. Retry to check the current listing."
                return
            }
            var cleared = false
            do {
                try CampaignEditorAttemptStore.clear(
                    actorID: attempt.actorID, workspaceID: attempt.workspaceID,
                    campaignID: attempt.campaignID, operation: .publication,
                    requestID: attempt.requestID
                )
                cleared = true
            } catch {
                publicationError = "Publication is confirmed, but this device couldn’t finish confirmation. Retry the original request."
            }
            intakeError = nil
            confirmingIntake = nil
            if cleared {
                pendingPublication = nil
            }
            confirmPublication = false
            if cleared {
                publicationMessage = CampaignPublicationReconciliation.receiptMessage(
                    receiptVersion: result, state: campaignState,
                    publishedVersion: publishedVersion, inviteOnly: inviteOnly
                )
            }
            onSaved()
        } catch CampaignEditorError.accountChanged {
            if isCurrentEditorContext(attempt) {
                publicationError = CampaignEditorError.accountChanged.localizedDescription
            }
        } catch CampaignPublicationError.ownerChanged {
            if isCurrentEditorContext(attempt) {
                publicationError = CampaignEditorError.accountChanged.localizedDescription
            }
        } catch let error as PostgrestError {
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            let rpcUnavailable = ["PGRST202", "42883"].contains(error.code)
            if rpcUnavailable || ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]
                .contains(error.code) {
                do {
                    try CampaignEditorAttemptStore.clear(
                        actorID: attempt.actorID, workspaceID: attempt.workspaceID,
                        campaignID: attempt.campaignID, operation: .publication,
                        requestID: attempt.requestID
                    )
                } catch {
                    if isCurrentEditorContext(attempt) {
                        publicationError = rpcUnavailable
                            ? "Publishing isn’t available yet, and this device couldn’t clear the retry. Reload before trying again."
                            : "The server rejected this publication, but the retry couldn’t be cleared. Retry it after checking current status."
                    }
                    return
                }
                guard isCurrentEditorContext(attempt) else { return }
                pendingPublication = nil
                switch error.code {
                case "22023":
                    switch error.message {
                    case "campaign_publish_content_filtered":
                        publicationError = "Review the campaign text for compliance with Cosign’s Community Guidelines. Your draft is saved. Edit it, save a new version, and publish again."
                    case "meta_campaign_goal_missing":
                        publicationError = "Add a campaign goal in the overview, save the draft, and publish again."
                    case "ugc_creator_requirements_incomplete":
                        publicationError = "Choose a Creator account type and, for an existing account, choose an age minimum or no minimum."
                    default:
                        publicationError = "Some required campaign details are missing. Check the fields marked Required and the publish checklist."
                    }
                case "42501":
                    publicationError = "This Brand is not verified for publication, or owner access changed."
                case "23505":
                    publicationError = "A public listing of this type may already be active."
                case "P0001", "55000":
                    let refreshed = await reconcileDraftConflict(
                        campaignID: attempt.campaignID,
                        workspaceID: attempt.workspaceID,
                        expectedActorID: attempt.actorID
                    )
                    guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
                    guard refreshed else {
                        needsResumeValidation = true
                        resumeValidationError = saveError ?? "The current listing couldn’t be loaded. Retry the status check before publishing."
                        saveError = nil
                        return
                    }
                    let resolution = CampaignPublicationReconciliation.resolve(
                        expectedVersion: attempt.expectedVersion,
                        state: campaignState,
                        publishedVersion: publishedVersion
                    )
                    activeSection = .review
                    switch resolution {
                    case .sameVersionAlreadyLive:
                        publicationMessage = "This version is already live. The campaign is up to date."
                    case .newerVersionAlreadyLive:
                        publicationMessage = "A newer version is already live. Review the latest campaign below."
                    case .notConfirmed:
                        publicationError = "The campaign status changed. Review the latest version before publishing again."
                    }
                default:
                    publicationError = rpcUnavailable
                        ? "Publishing isn’t available yet. This saved draft remains unpublished."
                        : "This draft cannot be published in its current state."
                }
            } else {
                if isCurrentEditorContext(attempt) {
                    publicationError = "Publication is uncertain. Check the original request before publishing again."
                }
            }
        } catch {
            if isCurrentEditorContext(attempt) {
                publicationError = "Publication is uncertain. Check the original request before publishing again."
            }
        }
    }

    @MainActor private func refreshIntake() async {
        guard !publishing, !changingIntake else { return }
        let requestedCampaignID = campaignID
        let requestedWorkspaceID = workspaceID
        guard let expectedActorID = actorID else {
            loadingIntake = false
            intakeError = "Sign in again to check application status."
            return
        }
        loadingIntake = true
        intakeError = nil
        intakeMessage = nil
        confirmingIntake = nil
        do {
            guard let current = try await CampaignIntakeService.read(
                campaignID: requestedCampaignID,
                expectedActorID: expectedActorID
            ),
                  !Task.isCancelled,
                  isCurrentEditorContext(
                    campaignID: requestedCampaignID,
                    workspaceID: requestedWorkspaceID,
                    expectedActorID: expectedActorID
                  ),
                  current.state == "published",
                  let currentVersion = current.published_version,
                  currentVersion > 0 else {
                throw CampaignEditorError.invalid("Current application intake is unavailable.")
            }
            intake = current.application_intake
            intakePublishedVersion = currentVersion
            publishedVersion = currentVersion
        } catch CampaignIntakeError.ownerChanged {
            guard !Task.isCancelled, isCurrentEditorContext(
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ) else { return }
            intake = nil
            intakePublishedVersion = nil
            intakeError = "Your Brand account changed. Sign in again to check application status."
        } catch {
            guard !Task.isCancelled, isCurrentEditorContext(
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID,
                expectedActorID: expectedActorID
            ) else { return }
            intake = nil
            intakePublishedVersion = nil
            intakeError = "Current application intake could not load."
        }
        loadingIntake = false
    }

    @MainActor private func changeIntake(retry: Bool) async {
        let canRecover = retry && (campaignState == "paused" || CampaignPublicationReconciliation.isEnded(campaignState))
        guard published || canRecover, !publishing, !saving, !changingIntake, !loadingIntake,
              !needsResumeValidation, !validatingResume else { return }
        if !retry {
            guard pendingIntake == nil, intakeError == nil, let intake,
                  intake == .open || intake == .paused,
                  confirmingIntake == intake,
                  let intakePublishedVersion, intakePublishedVersion > 0,
                  !loadingIntake else { return }
            guard let actorID else { return }
            let requestID = UUID()
            do {
                try CampaignEditorAttemptStore.save(StoredCampaignEditorAttempt(
                    actorID: actorID, workspaceID: workspaceID, campaignID: campaignID,
                    kind: kind, operation: .intake, requestID: requestID,
                    expectedVersion: nil,
                    expectedPublishedVersion: intakePublishedVersion,
                    expectedIntake: intake, form: nil
                ))
            } catch {
                intakeError = "Couldn’t save recovery details. Reload current intake before trying again."
                return
            }
            pendingIntake = CampaignIntakeAttempt(
                actorID: actorID,
                campaignID: campaignID,
                workspaceID: workspaceID,
                expectedPublishedVersion: intakePublishedVersion,
                expectedIntake: intake,
                requestID: requestID
            )
        }
        guard let attempt = pendingIntake else { return }
        changingIntake = true
        intakeError = nil
        intakeMessage = nil
        let loadID = activeLoadRequestID
        defer {
            if loadID == activeLoadRequestID, isCurrentEditorContext(attempt) { changingIntake = false }
        }
        do {
            try await requireCurrentActor(attempt.actorID)
            switch attempt.expectedIntake {
            case .open:
                _ = try await CampaignIntakeService.pause(
                    campaignID: attempt.campaignID,
                    expectedPublishedVersion: attempt.expectedPublishedVersion,
                    requestID: attempt.requestID,
                    expectedActorID: attempt.actorID
                )
            case .paused:
                _ = try await CampaignIntakeService.resume(
                    campaignID: attempt.campaignID,
                    expectedPublishedVersion: attempt.expectedPublishedVersion,
                    requestID: attempt.requestID,
                    expectedActorID: attempt.actorID
                )
            case .closed:
                throw CampaignEditorError.invalid("Closed intake cannot be changed here.")
            }
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            let receipt = CampaignListingReceipt.intake(attempt.expectedPublishedVersion)
            let refreshed = await reconcileDraftConflict(
                campaignID: attempt.campaignID, workspaceID: attempt.workspaceID,
                expectedActorID: attempt.actorID, confirmedListing: receipt
            )
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            guard refreshed, let publishedVersion else {
                intakeError = "The change was confirmed. Retry to check current intake."
                return
            }
            var cleared = false
            do {
                try CampaignEditorAttemptStore.clear(
                    actorID: attempt.actorID, workspaceID: attempt.workspaceID,
                    campaignID: attempt.campaignID, operation: .intake,
                    requestID: attempt.requestID
                )
                cleared = true
            } catch {
                intakeError = "The change is confirmed, but this device couldn’t finish confirmation. Retry the same change."
            }
            if cleared { pendingIntake = nil }
            confirmingIntake = nil
            if cleared {
                intakeMessage = receipt.message(
                    state: campaignState, currentVersion: publishedVersion, intake: intake, inviteOnly: inviteOnly
                )
            }
            onSaved()
        } catch CampaignEditorError.accountChanged {
            if isCurrentEditorContext(attempt) {
                intakeError = CampaignEditorError.accountChanged.localizedDescription
            }
        } catch CampaignIntakeError.ownerChanged {
            if isCurrentEditorContext(attempt) {
                intakeError = CampaignIntakeError.ownerChanged.localizedDescription
            }
        } catch let error as PostgrestError {
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            if error.code == "42501" {
                resetForAuthChange(nextOwnerID: nil)
                loadError = "Owner access to this Brand campaign is no longer available."
                return
            }
            if error.code == "28000" {
                intakeError = "Your session expired. Sign in again to check the saved intake change."
                return
            }
            if ["22023", "23505", "23514", "55000", "P0001"]
                .contains(error.code) {
                do {
                    try CampaignEditorAttemptStore.clear(
                        actorID: attempt.actorID, workspaceID: attempt.workspaceID,
                        campaignID: attempt.campaignID, operation: .intake,
                        requestID: attempt.requestID
                    )
                } catch {
                    if isCurrentEditorContext(attempt) {
                        intakeError = "The server rejected this change, but the retry couldn’t be cleared. Reload current status."
                    }
                    return
                }
                pendingIntake = nil
                confirmingIntake = nil
                let refreshed = await reconcileDraftConflict(
                    campaignID: attempt.campaignID,
                    workspaceID: attempt.workspaceID,
                    expectedActorID: attempt.actorID
                )
                guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
                if refreshed {
                    if CampaignPublicationReconciliation.isEnded(campaignState) {
                        loadError = "This listing has ended. The intake change was rejected."
                    } else {
                        intakeMessage = "The intake change was rejected. The current listing status is shown."
                    }
                } else {
                    needsResumeValidation = true
                    resumeValidationError = saveError ?? "Retry the status check before changing applications."
                    saveError = nil
                }
            } else {
                if isCurrentEditorContext(attempt) {
                    intakeError = "The result is uncertain. Check the original intake change first."
                }
            }
        } catch {
            if isCurrentEditorContext(attempt) {
                intakeError = "The result is uncertain. Check the original intake change first."
            }
        }
    }

    @MainActor private func sendPending() async {
        guard let attempt = pending, !saving, !changingIntake,
              !needsResumeValidation, !validatingResume else { return }
        saving = true
        saveError = nil
        let loadID = activeLoadRequestID
        defer {
            if loadID == activeLoadRequestID, isCurrentEditorContext(attempt) { saving = false }
        }
        do {
            try await requireCurrentActor(attempt.actorID)
            let returned: Int
            switch attempt.payload {
            case let .shop(content, fields):
                returned = try await CampaignDraftService.saveShop(
                    campaignID: attempt.campaignID, expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID, expectedActorID: attempt.actorID,
                    content: content, fields: fields
                )
            case let .ugc(content, fields):
                returned = try await CampaignDraftService.saveUGC(
                    campaignID: attempt.campaignID, expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID, expectedActorID: attempt.actorID,
                    content: content, fields: fields
                )
            case let .metaAds(content, fields):
                returned = try await CampaignDraftService.saveMetaAds(
                    campaignID: attempt.campaignID, expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID, expectedActorID: attempt.actorID,
                    content: content, fields: fields
                )
            }
            guard returned == attempt.expectedVersion + 1 else {
                throw CampaignEditorError.unexpectedVersion
            }
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            let refreshed = await reconcileDraftConflict(
                campaignID: attempt.campaignID, workspaceID: attempt.workspaceID,
                expectedActorID: attempt.actorID, confirmedSave: (returned, attempt.form)
            )
            guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
            guard refreshed else {
                saveError = "Version \(returned) was saved. Retry to load the latest draft."
                return
            }
            var cleared = false
            do {
                try CampaignEditorAttemptStore.clear(
                    actorID: attempt.actorID, workspaceID: attempt.workspaceID,
                    campaignID: attempt.campaignID, operation: .save,
                    requestID: attempt.requestID
                )
                cleared = true
            } catch {
                guard isCurrentEditorContext(attempt) else { return }
                saveError = "Version \(returned) is saved. Retry the original request to finish confirming it."
            }
            guard isCurrentEditorContext(attempt) else { return }
            if cleared {
                pending = nil
                saveMessage = version > returned
                    ? "Version \(returned) was saved. Showing the latest draft, version \(version)."
                    : "Draft saved as version \(returned)."
            }
            onSaved()
        } catch CampaignEditorError.accountChanged {
            if isCurrentEditorContext(attempt) {
                saveError = CampaignEditorError.accountChanged.localizedDescription
            }
        } catch CampaignDraftServiceError.ownerChanged {
            if isCurrentEditorContext(attempt) {
                saveError = CampaignDraftServiceError.ownerChanged.localizedDescription
            }
        } catch let error as PostgrestError {
            let rpcUnavailable = ["PGRST202", "42883"].contains(error.code)
            if rpcUnavailable || ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]
                .contains(error.code) {
                do {
                    try CampaignEditorAttemptStore.clear(
                        actorID: attempt.actorID, workspaceID: attempt.workspaceID,
                        campaignID: attempt.campaignID, operation: .save,
                        requestID: attempt.requestID
                    )
                } catch {
                    if isCurrentEditorContext(attempt) {
                        saveError = rpcUnavailable
                            ? "Draft saving isn’t available yet, and this device couldn’t clear the retry. Reload before trying again."
                            : "The server rejected this draft, but the retry couldn’t be cleared. Retry the original save before making another."
                    }
                    return
                }
                guard isCurrentEditorContext(attempt) else { return }
                pending = nil
                if error.code == "P0001" {
                    let refreshed = await reconcileDraftConflict(
                        campaignID: attempt.campaignID,
                        workspaceID: attempt.workspaceID,
                        expectedActorID: attempt.actorID
                    )
                    guard loadID == activeLoadRequestID, isCurrentEditorContext(attempt), !Task.isCancelled else { return }
                    if refreshed {
                        saveError = "The campaign changed elsewhere. Your edits are still here; review them and save a new version."
                    } else {
                        needsResumeValidation = true
                        resumeValidationError = saveError ?? "The current draft couldn’t be loaded. Retry the status check before saving."
                        saveError = nil
                    }
                } else if rpcUnavailable {
                    saveError = "Draft saving isn’t available yet. Your edits remain open here; try again after the server update."
                } else {
                    saveError = "The server rejected this draft. Check your fields and access, then try again."
                }
            } else {
                if isCurrentEditorContext(attempt) {
                    saveError = "The server response is uncertain. Retry the original save before sending newer edits."
                }
            }
        } catch {
            if isCurrentEditorContext(attempt) {
                saveError = "The server response is uncertain. Retry the original save before sending newer edits."
            }
        }
    }

    private func makePayload(_ value: CampaignEditorForm) throws -> CampaignEditorPayload {
        let currency = value.currencyCode.trimmingCharacters(in: .whitespaces).uppercased()
        guard CosignCurrencyRules.fractionDigits(for: currency) != nil else {
            throw CampaignEditorError.invalid("Enter a supported ISO payout currency, such as USD.")
        }
        guard value.examples.count == 3 else {
            throw CampaignEditorError.invalid("Three video example fields are required.")
        }
        guard value.requiredTwoAccountPlatforms.count <= 5,
              Set(value.requiredTwoAccountPlatforms).count == value.requiredTwoAccountPlatforms.count else {
            throw CampaignEditorError.invalid("Choose each platform requiring two accounts once.")
        }
        let supportedPlatforms: Set<CosignSocialPlatform>
        switch kind {
        case .tiktokShop:
            supportedPlatforms = [.tiktokShop]
        case .metaAds:
            supportedPlatforms = [.instagram, .facebook]
        case .ugc:
            let raw = value.requiredPlatform.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = raw.lowercased() == "tiktok shop" ? "tiktok_shop" : raw.lowercased()
            if let required = CosignSocialPlatform(rawValue: normalized) {
                supportedPlatforms = [required]
            } else {
                supportedPlatforms = [.tiktok, .tiktokShop, .instagram, .facebook, .youtube]
            }
        }
        guard Set(value.requiredTwoAccountPlatforms).isSubset(of: supportedPlatforms) else {
            throw CampaignEditorError.invalid("The two-account requirement must match this campaign's eligible platforms.")
        }
        for (index, example) in value.examples.enumerated() {
            try optionalHTTP(example.url, label: "Video example \(index + 1)")
        }
        var content = CampaignDraftContent()
        content.title = value.title
        content.brief = value.brief
        content.requirements = value.requirements
        content.deliverablesSummary = value.deliverablesSummary
        content.rightsSummary = value.rightsSummary
        content.accountRequirements = value.accountRequirements
        content.flatPayMinor = try CampaignEditorAmountRules.minorAmount(
            value.flatPay, currency: currency, label: "Flat payout"
        )
        content.currencyCode = currency
        content.commissionTerms = value.commissionTerms
        content.productTerms = value.productTerms
        content.reimbursementTerms = value.reimbursementTerms
        content.dueAt = value.hasDueDate
            ? ISO8601DateFormatter().string(from: value.dueDate) : nil
        content.examples = value.examples.map {
            CampaignDraftExample(url: $0.url.trimmingCharacters(in: .whitespacesAndNewlines),
                                 note: $0.note.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard value.deliverableItems.count <= 50 else {
            throw CampaignEditorError.invalid("A campaign can have up to 50 checklist items.")
        }
        for (index, item) in value.deliverableItems.enumerated() {
            guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.title.count <= 120,
                  (item.instructions?.count ?? 0) <= 2_000 else {
                throw CampaignEditorError.invalid("Deliverable \(index + 1) needs a title up to 120 characters and instructions up to 2,000 characters.")
            }
        }
        content.deliverableItems = value.deliverableItems.map { item in
            let instructions = item.instructions?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return CampaignDeliverableDefinition(
                id: item.id,
                title: item.title.trimmingCharacters(in: .whitespacesAndNewlines),
                instructions: instructions.isEmpty ? nil : instructions
            )
        }
        content.requiredTwoAccountPlatforms = value.requiredTwoAccountPlatforms
            .sorted { $0.rawValue < $1.rawValue }
        switch kind {
        case .tiktokShop:
            try optionalHTTP(value.shopProductURL, label: "Shop product URL")
            try optionalHTTP(value.productVideoURL, label: "Product video URL")
            return .shop(content, ShopCampaignDraftFields(
                productName: value.productName, shopProductURL: value.shopProductURL,
                productVideoURL: value.productVideoURL,
                productImagePaths: value.productImagePaths
            ))
        case .ugc:
            if let issue = UGCCreatorAccountRequirementRules.issue(
                accountSetup: value.creatorAccountSetup,
                followerMinimum: value.followerMinimum,
                accountAgeMinimum: value.accountAgeMinimum,
                requireComplete: false
            ) {
                throw CampaignEditorError.invalid(issue)
            }
            let rounds = value.revisionRounds.trimmingCharacters(in: .whitespaces)
            let parsedRounds = Int(rounds)
            guard rounds.isEmpty || (rounds.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } &&
                                     parsedRounds.map { $0 >= 0 && $0 <= Int(Int32.max) } == true) else {
                throw CampaignEditorError.invalid("Revision rounds must be a whole number.")
            }
            return .ugc(content, UGCCampaignDraftFields(
                postingModel: value.postingModel, requiredPlatform: value.requiredPlatform,
                usageTerms: value.usageTerms,
                revisionRounds: rounds.isEmpty ? nil : parsedRounds,
                creatorAccountSetup: value.creatorAccountSetup.isEmpty
                    ? nil : value.creatorAccountSetup,
                followerMinimum: Int(value.followerMinimum.trimmingCharacters(in: .whitespacesAndNewlines)),
                accountAgeMinimum: value.accountAgeMinimum.isEmpty ? nil : value.accountAgeMinimum
            ))
        case .metaAds:
            let adCurrency = value.adBudgetCurrencyCode
                .trimmingCharacters(in: .whitespaces).uppercased()
            guard CosignCurrencyRules.fractionDigits(for: adCurrency) != nil else {
                throw CampaignEditorError.invalid("Enter a supported ISO ad budget currency, such as USD.")
            }
            return .metaAds(content, MetaAdsCampaignDraftFields(
                creativeScope: value.creativeScope,
                plannedAdBudgetMinor: try CampaignEditorAmountRules.minorAmount(value.plannedAdBudget,
                    currency: adCurrency, label: "Planned ad budget"),
                adBudgetCurrencyCode: adCurrency, usageTerms: value.usageTerms
            ))
        }
    }

    private func optionalHTTP(_ raw: String, label: String) throws {
        guard let message = CampaignEditorURLRules.optionalHTTPURLIssue(raw, label: label) else { return }
        throw CampaignEditorError.invalid(message)
    }

    private func isValidShopProductURL(_ raw: String) -> Bool {
        CampaignEditorURLRules.isValidHTTPURL(raw)
    }

    private func creatorAccountSetupLabel(_ value: String) -> String {
        switch value {
        case "new_account": "Creator makes a new account for this campaign"
        case "existing_account": "Creator uses an existing account"
        default: "Not set"
        }
    }

    private func accountAgeLabel(_ value: String) -> String {
        switch value {
        case "none": "No minimum"
        case "3_months": "3 months"
        case "6_months": "6 months"
        case "1_year": "1 year"
        default: "Not set"
        }
    }

}

private struct CampaignEditorCardStyle: ViewModifier {
    let isDark: Bool
    let accent: Color
    let emphasized: Bool
    let padding: CGFloat
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let surface = isDark ? CosignTheme.darkSurface : CosignTheme.surface
        let border = isDark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder
        content
            .padding(padding)
            .background(shape.fill(surface))
            .overlay {
                shape.fill(accent.opacity(emphasized ? (isDark ? 0.075 : 0.035) : 0))
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(emphasized ? accent.opacity(isDark ? 0.38 : 0.24) : border,
                                   lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: Color.black.opacity(isDark ? 0.14 : (emphasized ? 0.045 : 0.02)),
                    radius: emphasized ? 11 : 6, x: 0, y: emphasized ? 5 : 2)
    }
}

private extension View {
    func campaignEditorCard(
        isDark: Bool,
        accent: Color? = nil,
        emphasized: Bool = false,
        padding: CGFloat = 18,
        cornerRadius: CGFloat = 20
    ) -> some View {
        modifier(CampaignEditorCardStyle(
            isDark: isDark,
            accent: accent ?? CosignTheme.selectionAccent(isDark: isDark),
            emphasized: emphasized,
            padding: padding,
            cornerRadius: cornerRadius
        ))
    }
}
