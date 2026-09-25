import Foundation
import Supabase
import SwiftUI

private struct CampaignEditorExample: Equatable {
    var url = ""
    var note = ""
}

private struct CampaignEditorForm: Equatable {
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
    var creativeScope = ""
    var plannedAdBudget = ""
    var adBudgetCurrencyCode = "USD"

    init() {}

    init(snapshot: CampaignSnapshot) {
        self.init()
        let version = snapshot.version
        title = version.title ?? ""
        brief = version.brief ?? ""
        requirements = version.requirements ?? ""
        deliverablesSummary = version.deliverables_summary ?? ""
        rightsSummary = version.rights_summary ?? ""
        accountRequirements = version.account_requirements ?? ""
        currencyCode = version.currency_code ?? "USD"
        flatPay = Self.majorAmount(version.flat_pay_minor, currency: currencyCode)
        commissionTerms = version.commission_terms ?? ""
        productTerms = version.product_terms ?? ""
        reimbursementTerms = version.reimbursement_terms ?? ""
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
        case let .metaAds(details):
            creativeScope = details?.creative_scope ?? ""
            adBudgetCurrencyCode = details?.ad_budget_currency_code ?? "USD"
            plannedAdBudget = Self.majorAmount(details?.planned_ad_budget_minor,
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
        let digits = formatter.maximumFractionDigits
        let factor = Int(pow(10.0, Double(digits)))
        if digits == 0 { return String(minor) }
        return "\(minor / factor).\(String(format: "%0*d", digits, minor % factor))"
    }
}

private enum CampaignEditorError: LocalizedError {
    case invalid(String)
    case unexpectedVersion

    var errorDescription: String? {
        switch self {
        case let .invalid(message): message
        case .unexpectedVersion: "The server returned an unexpected campaign version."
        }
    }
}

private enum CampaignEditorPayload {
    case shop(CampaignDraftContent, ShopCampaignDraftFields)
    case ugc(CampaignDraftContent, UGCCampaignDraftFields)
    case metaAds(CampaignDraftContent, MetaAdsCampaignDraftFields)
}

private struct CampaignEditorSaveAttempt {
    let form: CampaignEditorForm
    let payload: CampaignEditorPayload
    let expectedVersion: Int
    let requestID: UUID
}

private struct CampaignEditorMembership: Decodable {
    let role: String
    let revoked_at: String?
}

// REF-055–062 preview. Brand Campaigns itself remains unrouted until its
// summary RPC, Auth, and the hosted draft path are verified.
struct BrandCampaignDraftEditorView: View {
    let campaignID: UUID
    let workspaceID: UUID
    var onSaved: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @State private var kind: CosignCampaignType = .tiktokShop
    @State private var form = CampaignEditorForm()
    @State private var confirmedForm = CampaignEditorForm()
    @State private var version = 1
    @State private var loading = true
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var saveMessage: String?
    @State private var saving = false
    @State private var pending: CampaignEditorSaveAttempt?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            if loading {
                ProgressView("Loading campaign…")
            } else if let loadError {
                VStack(spacing: 16) {
                    Text(loadError).foregroundStyle(muted)
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                }
                .padding(24)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("Draft · version \(version)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CosignTheme.purple)
                        Text("Edit campaign")
                            .font(.largeTitle.weight(.bold)).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("Changes save as a new draft version. Your published listing keeps its published brief.")
                            .font(.footnote).foregroundStyle(muted)
                        typeChips
                        fields
                        examples
                        if let saveError {
                            Text(saveError).font(.footnote).foregroundStyle(.red)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        if let saveMessage {
                            Text(saveMessage + (form != confirmedForm ?
                                " Newer edits remain unsaved." : ""))
                                .font(.footnote).foregroundStyle(CosignTheme.purple)
                        }
                        if pending != nil {
                            Button(saving ? "Checking save…" : "Retry original save") {
                                Task { await sendPending() }
                            }
                            .disabled(saving)
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        Button(saving ? "Saving…" : "Save campaign changes") {
                            Task { await beginSave() }
                        }
                        .disabled(saving || pending != nil || form == confirmedForm)
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .background(surface, in: RoundedRectangle(cornerRadius: 22))
                    .padding(14)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Edit campaign")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: campaignID) { await load() }
    }

    private var typeChips: some View {
        HStack(spacing: 7) {
            chip("TikTok Shop", selected: kind == .tiktokShop)
            chip("UGC", selected: kind == .ugc)
            chip("Meta Ads", selected: kind == .metaAds)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Campaign type")
    }

    private func chip(_ title: String, selected: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(selected ? ink : CosignTheme.lavenderWash, in: Capsule())
            .foregroundStyle(selected ? surface : muted)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Campaign details").font(.title3.weight(.bold)).foregroundStyle(ink)
            field("Campaign name", text: $form.title)
            if kind == .tiktokShop {
                field("Product name", text: $form.productName)
                field("Shop product URL", text: $form.shopProductURL)
                    .textInputAutocapitalization(.never)
                field("Product video URL", text: $form.productVideoURL)
                    .textInputAutocapitalization(.never)
                shopPhotos
            }
            if kind == .ugc {
                field("Posting model", text: $form.postingModel)
                field("Required platform", text: $form.requiredPlatform)
                field("Revision rounds", text: $form.revisionRounds)
                    .keyboardType(.numberPad)
                area("Usage terms", text: $form.usageTerms)
            }
            if kind == .metaAds {
                area("Creative scope", text: $form.creativeScope)
                field("Planned Meta ad budget", text: $form.plannedAdBudget)
                    .keyboardType(.decimalPad)
                field("Ad budget currency", text: $form.adBudgetCurrencyCode)
                    .textInputAutocapitalization(.characters)
                area("Ad usage and permission terms", text: $form.usageTerms)
            }
            field("Flat payout", text: $form.flatPay).keyboardType(.decimalPad)
            field("Payout currency", text: $form.currencyCode)
                .textInputAutocapitalization(.characters)
            area("Commission terms", text: $form.commissionTerms)
            area("Product terms", text: $form.productTerms)
            area("Reimbursement terms", text: $form.reimbursementTerms)
            area("Deliverables", text: $form.deliverablesSummary)
            field("Required account or platform", text: $form.accountRequirements)
            Toggle("Set campaign due date", isOn: $form.hasDueDate)
                .tint(CosignTheme.purple)
            if form.hasDueDate {
                DatePicker("Campaign due date", selection: $form.dueDate,
                           displayedComponents: [.date, .hourAndMinute])
            }
            area("Rights summary", text: $form.rightsSummary)
            area("Other requirements", text: $form.requirements)
            area("Campaign brief", text: $form.brief)
        }
    }

    private var shopPhotos: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Product photos").font(.headline).foregroundStyle(ink)
            Text("Shop listings need 3–10 product photos before publication.")
                .font(.footnote).foregroundStyle(muted)
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(0..<max(3, form.productImagePaths.count), id: \.self) { index in
                        Text(form.productImagePaths.indices.contains(index) ?
                             "Photo \(index + 1)" : "+")
                            .font(.caption).foregroundStyle(muted)
                            .frame(width: 86, height: 105)
                            .background(CosignTheme.lavenderWash,
                                        in: RoundedRectangle(cornerRadius: 11))
                    }
                }
            }
            Text("Photo upload is being connected. Existing references are preserved on save.")
                .font(.caption2).foregroundStyle(muted)
        }
        .padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Video examples").font(.title3.weight(.bold)).foregroundStyle(ink)
            Text("Share up to three links and what creators should notice.")
                .font(.footnote).foregroundStyle(muted)
            ForEach(0..<3, id: \.self) { index in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Example \(index + 1)").font(.headline).foregroundStyle(ink)
                    field("What should the creator notice?",
                          text: $form.examples[index].note)
                    field("Video or reference link", text: $form.examples[index].url)
                        .textInputAutocapitalization(.never)
                }
                .padding(15)
                .background(surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
                    CosignTheme.lavenderWash, lineWidth: 1
                ))
            }
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.semibold)).foregroundStyle(ink)
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: 44)
        }
    }

    private func area(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.semibold)).foregroundStyle(ink)
            TextEditor(text: text)
                .frame(minHeight: 90)
                .padding(5)
                .background(surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                    CosignTheme.lavenderWash, lineWidth: 1
                ))
        }
    }

    @MainActor private func load() async {
        loading = true
        loadError = nil
        do {
            guard let snapshot = try await CampaignSnapshotService.loadLatest(campaignID: campaignID),
                  snapshot.campaign.brand_workspace_id == workspaceID,
                  snapshot.campaign.kind == snapshot.version.kind,
                  ["draft", "published", "paused"].contains(snapshot.campaign.state) else {
                throw CampaignEditorError.invalid("This campaign draft is unavailable.")
            }
            let user = try await CosignBackend.client.auth.user()
            let membership: CampaignEditorMembership? = try await CosignBackend.client
                .from("brand_memberships")
                .select("role,revoked_at")
                .eq("workspace_id", value: workspaceID.uuidString)
                .eq("user_id", value: user.id.uuidString)
                .maybeSingle()
                .execute()
                .value
            guard membership?.role == "owner", membership?.revoked_at == nil else {
                throw CampaignEditorError.invalid("You cannot edit this campaign draft.")
            }
            kind = snapshot.campaign.kind
            form = CampaignEditorForm(snapshot: snapshot)
            confirmedForm = form
            version = snapshot.version.version
            pending = nil
            saveError = nil
            saveMessage = nil
            loading = false
        } catch {
            loading = false
            loadError = error.localizedDescription
        }
    }

    @MainActor private func beginSave() async {
        guard !saving, pending == nil else { return }
        saveError = nil
        saveMessage = nil
        do {
            let payload = try makePayload(form)
            pending = CampaignEditorSaveAttempt(
                form: form, payload: payload, expectedVersion: version, requestID: UUID()
            )
            await sendPending()
        } catch {
            saveError = error.localizedDescription
        }
    }

    @MainActor private func sendPending() async {
        guard let attempt = pending, !saving else { return }
        saving = true
        saveError = nil
        do {
            let returned: Int
            switch attempt.payload {
            case let .shop(content, fields):
                returned = try await CampaignDraftService.saveShop(
                    campaignID: campaignID, expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID, content: content, fields: fields
                )
            case let .ugc(content, fields):
                returned = try await CampaignDraftService.saveUGC(
                    campaignID: campaignID, expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID, content: content, fields: fields
                )
            case let .metaAds(content, fields):
                returned = try await CampaignDraftService.saveMetaAds(
                    campaignID: campaignID, expectedVersion: attempt.expectedVersion,
                    requestID: attempt.requestID, content: content, fields: fields
                )
            }
            guard returned == attempt.expectedVersion + 1 else {
                throw CampaignEditorError.unexpectedVersion
            }
            version = returned
            confirmedForm = attempt.form
            pending = nil
            saveMessage = "Draft saved as version \(returned)."
            onSaved()
        } catch let error as PostgrestError {
            if ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]
                .contains(error.code) {
                pending = nil
                saveError = error.code == "P0001"
                    ? "This campaign changed elsewhere. Your edits are still here; copy them before reloading."
                    : "The server rejected this draft. Check your fields and access, then try again."
            } else {
                saveError = "The server response is uncertain. Retry the original save before sending newer edits."
            }
        } catch {
            saveError = "The server response is uncertain. Retry the original save before sending newer edits."
        }
        saving = false
    }

    private func makePayload(_ value: CampaignEditorForm) throws -> CampaignEditorPayload {
        let currency = value.currencyCode.trimmingCharacters(in: .whitespaces).uppercased()
        guard currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
            throw CampaignEditorError.invalid("Payout currency needs a three-letter code.")
        }
        guard value.examples.count == 3 else {
            throw CampaignEditorError.invalid("Three video example fields are required.")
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
        content.flatPayMinor = try minorAmount(value.flatPay, currency: currency,
                                                label: "Flat payout")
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
            let rounds = value.revisionRounds.trimmingCharacters(in: .whitespaces)
            let parsedRounds = Int(rounds)
            guard rounds.isEmpty || (rounds.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } &&
                                     parsedRounds.map { $0 >= 0 && $0 <= Int(Int32.max) } == true) else {
                throw CampaignEditorError.invalid("Revision rounds must be a whole number.")
            }
            return .ugc(content, UGCCampaignDraftFields(
                postingModel: value.postingModel, requiredPlatform: value.requiredPlatform,
                usageTerms: value.usageTerms,
                revisionRounds: rounds.isEmpty ? nil : parsedRounds
            ))
        case .metaAds:
            let adCurrency = value.adBudgetCurrencyCode
                .trimmingCharacters(in: .whitespaces).uppercased()
            guard adCurrency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
                throw CampaignEditorError.invalid("Ad budget currency needs a three-letter code.")
            }
            return .metaAds(content, MetaAdsCampaignDraftFields(
                creativeScope: value.creativeScope,
                plannedAdBudgetMinor: try minorAmount(value.plannedAdBudget,
                    currency: adCurrency, label: "Planned ad budget"),
                adBudgetCurrencyCode: adCurrency, usageTerms: value.usageTerms
            ))
        }
    }

    private func optionalHTTP(_ raw: String, label: String) throws {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        guard let url = URL(string: value),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else {
            throw CampaignEditorError.invalid("\(label) must be an HTTP or HTTPS link.")
        }
    }

    private func minorAmount(_ raw: String, currency: String, label: String) throws -> Int? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = formatter.maximumFractionDigits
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
}
