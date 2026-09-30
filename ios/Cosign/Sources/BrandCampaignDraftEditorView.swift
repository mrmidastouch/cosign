import Foundation
import PhotosUI
import Supabase
import SwiftUI
import UIKit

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
        deliverableItems = version.deliverable_items
        requiredTwoAccountPlatforms = version.required_two_account_platforms ?? []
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

private struct CampaignEditorMembership: Decodable, Sendable {
    let role: String
    let revoked_at: String?
}

private func loadCampaignEditorMembership(
    workspaceID: UUID,
    userID: UUID
) async throws -> CampaignEditorMembership? {
    try await CosignBackend.client
        .from("brand_memberships")
        .select("role,revoked_at")
        .eq("workspace_id", value: workspaceID.uuidString)
        .eq("user_id", value: userID.uuidString)
        .maybeSingle()
        .execute()
        .value
}

private struct PendingShopPhoto {
    let data: Data
    let plan: ShopMediaUploadPlan
    let replaceIndex: Int?
}

private struct CampaignPublicationAttempt {
    let expectedVersion: Int
    let requestID: UUID
}

private struct CampaignIntakeAttempt {
    let expectedPublishedVersion: Int
    let expectedIntake: CosignApplicationIntake
    let requestID: UUID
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
    @State private var photoPreviews: [String: URL] = [:]
    @State private var pendingPhoto: PendingShopPhoto?
    @State private var uploadingPhoto = false
    @State private var photoError: String?
    @State private var firstPublicDraft = false
    @State private var published = false
    @State private var confirmPublication = false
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

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canPublish: Bool {
        firstPublicDraft && !published && form == confirmedForm && version > 1 &&
        pending == nil && pendingPublication == nil && !saving && !publishing
    }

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
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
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
                                .font(.footnote).foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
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
                        .disabled(saving || pending != nil || publishing ||
                                  pendingPublication != nil || form == confirmedForm)
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        publicationControls
                        if let publicationMessage {
                            Text(publicationMessage + (form != confirmedForm ?
                                " Newer edits remain an unpublished draft." : ""))
                                .font(.footnote).foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        }
                        if published { intakeControls }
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
        .task(id: form.productImagePaths) { await loadPhotoPreviews() }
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

    @ViewBuilder private var publicationControls: some View {
        if firstPublicDraft && !published {
            VStack(alignment: .leading, spacing: 12) {
                Text("Publish listing")
                    .font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Publish the saved version to the Creator Board and open applications. Shop listings need 3–10 verified product photos.")
                    .font(.footnote).foregroundStyle(muted)
                if let publicationError {
                    Text(publicationError).font(.footnote).foregroundStyle(.red)
                }
                if pendingPublication != nil {
                    Button(publishing ? "Checking publication…" : "Check original publication") {
                        Task { await sendPublication(retry: true) }
                    }
                    .disabled(publishing)
                    .buttonStyle(.bordered)
                } else if confirmPublication {
                    Text("Make saved version \(version) public and open applications?")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    HStack {
                        Button(publishing ? "Publishing…" : "Publish public listing") {
                            Task { await beginPublication() }
                        }
                        .disabled(!canPublish)
                        .buttonStyle(.borderedProminent)
                        .tint(CosignTheme.purple)
                        Button("Cancel") { confirmPublication = false }
                            .buttonStyle(.bordered)
                    }
                } else {
                    Button("Review publication") { confirmPublication = true }
                        .disabled(!canPublish)
                        .buttonStyle(.bordered)
                }
                if !canPublish, pendingPublication == nil {
                    Text("Save a complete draft before publication is available.")
                        .font(.caption2).foregroundStyle(muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
                CosignTheme.controlBorder(isDark: dark), lineWidth: 1
            ))
        }
    }

    private var intakeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Applications")
                .font(.headline).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if loadingIntake {
                ProgressView("Checking current intake…")
            } else if let intake {
                Text("New applications: " + (intake == .open ? "Open"
                     : intake == .paused ? "Paused" : "Closed"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("Changing intake does not pause deals or active work.")
                    .font(.footnote).foregroundStyle(muted)
                if intake != .closed {
                    Button(pendingIntake != nil
                           ? "Check original change"
                           : intake == .open ? "Pause new applications"
                           : "Resume new applications") {
                        Task { await changeIntake(retry: pendingIntake != nil) }
                    }
                    .disabled(changingIntake || loadingIntake ||
                              (pendingIntake == nil && (intakePublishedVersion == nil || intakeError != nil)))
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 48)
                }
            }
            if let intakeError {
                Text(intakeError).font(.footnote).foregroundStyle(.red)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let intakeMessage {
                Text(intakeMessage).font(.footnote).foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            }
            if intakeError != nil && pendingIntake == nil && !loadingIntake {
                Button("Reload intake") { Task { await refreshIntake() } }
                    .disabled(changingIntake)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
        ))
    }

    private func chip(_ title: String, selected: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(selected ? ink : CosignTheme.selectionSurface(isDark: dark), in: Capsule())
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
            area("Deliverables overview", text: $form.deliverablesSummary)
            deliverableItemsEditor
            field("Required account or platform", text: $form.accountRequirements)
            multiAccountRequirementEditor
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

    private var multiAccountRequirementEditor: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Require two accounts from a platform")
                .font(.headline).foregroundStyle(ink)
            Text("Choose a platform only when this brief requires two distinct, verified accounts. Creators must select both to apply.")
                .font(.footnote).foregroundStyle(muted)
            ForEach(multiAccountPlatformOptions, id: \.self) { platform in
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
            }
        }
        .padding(14)
        .background(CosignTheme.selectionSurface(isDark: dark),
                    in: RoundedRectangle(cornerRadius: 14))
    }

    private var multiAccountPlatformOptions: [CosignSocialPlatform] {
        switch kind {
        case .tiktokShop:
            return [.tiktokShop]
        case .metaAds:
            return [.instagram, .facebook]
        case .ugc:
            let raw = form.requiredPlatform.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = raw.lowercased() == "tiktok shop" ? "tiktok_shop" : raw.lowercased()
            if let required = CosignSocialPlatform(rawValue: normalized) {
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
            Text("Product photos").font(.headline).foregroundStyle(ink)
            Text("Shop listings need 3–10 product photos before publication.")
                .font(.footnote).foregroundStyle(muted)
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(form.productImagePaths.indices, id: \.self) { index in
                        VStack(spacing: 5) {
                            let path = form.productImagePaths[index]
                            ZStack {
                                if let url = photoPreviews[path] {
                                    AsyncImage(url: url) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        ProgressView()
                                    }
                                } else {
                                    Text("Photo \(index + 1)")
                                        .font(.caption).foregroundStyle(muted)
                                }
                            }
                            .frame(width: 108, height: 105)
                            .clipped()
                            .background(CosignTheme.selectionSurface(isDark: dark),
                                        in: RoundedRectangle(cornerRadius: 11))
                            HStack(spacing: 4) {
                                Button("←") { movePhoto(index, by: -1) }
                                    .disabled(pendingPhoto != nil || index == 0)
                                    .accessibilityLabel("Move photo \(index + 1) left")
                                Button("→") { movePhoto(index, by: 1) }
                                    .disabled(pendingPhoto != nil || index == form.productImagePaths.count - 1)
                                    .accessibilityLabel("Move photo \(index + 1) right")
                                Button("×") { form.productImagePaths.remove(at: index) }
                                    .disabled(pendingPhoto != nil)
                                    .accessibilityLabel("Remove photo \(index + 1)")
                            }
                            ShopPhotoPicker(label: "Replace") { item in
                                Task { await selectPhoto(item, replaceIndex: index) }
                            }
                            .disabled(pendingPhoto != nil)
                            .font(.caption2)
                            .accessibilityLabel("Replace photo \(index + 1)")
                        }
                        .frame(width: 110)
                    }
                    if form.productImagePaths.count < 10 {
                        ShopPhotoPicker(label: "+ Add photo") { item in
                            Task { await selectPhoto(item, replaceIndex: nil) }
                        }
                        .disabled(pendingPhoto != nil)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .frame(width: 94, height: 105)
                        .background(CosignTheme.selectionSurface(isDark: dark),
                                    in: RoundedRectangle(cornerRadius: 11))
                    }
                }
            }
            if uploadingPhoto { ProgressView("Uploading photo…") }
            if let photoError {
                Text(photoError).font(.caption).foregroundStyle(.red)
            }
            if pendingPhoto != nil, !uploadingPhoto {
                HStack {
                    Button("Retry same photo") { Task { await sendPhoto() } }
                    Button("Discard pending upload") {
                        pendingPhoto = nil
                        photoError = nil
                    }
                }
                .font(.caption)
            }
            Text("Selected photos are saved as JPEG, up to 5 MB. Gallery changes save with this draft.")
                .font(.caption2).foregroundStyle(muted)
        }
        .padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
        ))
    }

    private var deliverableItemsEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Deliverable checklist").font(.headline).foregroundStyle(ink)
            Text("List individual items creators should submit. Timing and compensation stay at campaign level.")
                .font(.footnote).foregroundStyle(muted)
            ForEach(form.deliverableItems.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Item \(index + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    TextField("Title", text: $form.deliverableItems[index].title)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.sentences)
                        .frame(minHeight: 44)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Instructions · optional")
                            .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                        TextEditor(text: Binding(
                            get: { form.deliverableItems[index].instructions ?? "" },
                            set: { form.deliverableItems[index].instructions = $0 }
                        ))
                        .frame(minHeight: 72)
                        .padding(4)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
                        ))
                    }
                    HStack {
                        Button("Move up") { moveDeliverable(index, by: -1) }
                            .disabled(index == 0)
                        Button("Move down") { moveDeliverable(index, by: 1) }
                            .disabled(index == form.deliverableItems.count - 1)
                        Spacer()
                        Button("Remove") { form.deliverableItems.remove(at: index) }
                            .foregroundStyle(.red)
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(13)
                .background(surface, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(
                    CosignTheme.controlBorder(isDark: dark), lineWidth: 1
                ))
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
        }
    }

    private func moveDeliverable(_ index: Int, by offset: Int) {
        let destination = index + offset
        guard form.deliverableItems.indices.contains(index),
              form.deliverableItems.indices.contains(destination) else { return }
        form.deliverableItems.swapAt(index, destination)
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
                    CosignTheme.controlBorder(isDark: dark), lineWidth: 1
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
                    CosignTheme.controlBorder(isDark: dark), lineWidth: 1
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
            let membership = try await loadCampaignEditorMembership(
                workspaceID: workspaceID,
                userID: user.id
            )
            guard membership?.role == "owner", membership?.revoked_at == nil else {
                throw CampaignEditorError.invalid("You cannot edit this campaign draft.")
            }
            kind = snapshot.campaign.kind
            form = CampaignEditorForm(snapshot: snapshot)
            confirmedForm = form
            version = snapshot.version.version
            firstPublicDraft = snapshot.campaign.state == "draft" &&
                snapshot.campaign.visibility == .public
            published = snapshot.campaign.state == "published"
            intake = published ? snapshot.campaign.application_intake : nil
            intakePublishedVersion = snapshot.campaign.published_version
            loadingIntake = published
            changingIntake = false
            pendingIntake = nil
            intakeError = nil
            intakeMessage = nil
            confirmPublication = false
            pendingPublication = nil
            publicationError = nil
            publicationMessage = nil
            pending = nil
            pendingPhoto = nil
            photoError = nil
            saveError = nil
            saveMessage = nil
            loading = false
            if published { await refreshIntake() }
        } catch {
            loading = false
            loadError = error.localizedDescription
        }
    }

    @MainActor private func loadPhotoPreviews() async {
        let paths = form.productImagePaths
        var next: [String: URL] = [:]
        for path in paths {
            if let url = try? await ShopMediaService.previewURL(
                campaignID: campaignID, storagePath: path
            ) {
                next[path] = url
            }
        }
        guard !Task.isCancelled, form.productImagePaths == paths else { return }
        photoPreviews = next
    }

    private func movePhoto(_ index: Int, by direction: Int) {
        let target = index + direction
        guard form.productImagePaths.indices.contains(index),
              form.productImagePaths.indices.contains(target) else { return }
        form.productImagePaths.swapAt(index, target)
    }

    @MainActor private func selectPhoto(
        _ item: PhotosPickerItem, replaceIndex: Int?
    ) async {
        guard pendingPhoto == nil, !uploadingPhoto else { return }
        photoError = nil
        do {
            guard let original = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: original),
                  let jpeg = image.jpegData(compressionQuality: 0.85) else {
                throw CampaignEditorError.invalid("Choose a readable product photo.")
            }
            let plan = try ShopMediaService.makePlan(
                campaignID: campaignID, contentType: "image/jpeg", byteCount: jpeg.count
            )
            pendingPhoto = PendingShopPhoto(data: jpeg, plan: plan, replaceIndex: replaceIndex)
            await sendPhoto()
        } catch {
            photoError = "Choose a readable product photo smaller than 5 MB."
        }
    }

    @MainActor private func sendPhoto() async {
        guard let attempt = pendingPhoto, !uploadingPhoto else { return }
        uploadingPhoto = true
        photoError = nil
        do {
            let path = try await ShopMediaService.uploadAndRegister(
                data: attempt.data, plan: attempt.plan
            )
            if let index = attempt.replaceIndex,
               form.productImagePaths.indices.contains(index) {
                form.productImagePaths[index] = path
            } else {
                form.productImagePaths.append(path)
            }
            pendingPhoto = nil
        } catch {
            photoError = "Upload could not be confirmed. Retry this exact photo or discard the pending upload."
        }
        uploadingPhoto = false
    }

    @MainActor private func beginSave() async {
        guard !saving, pending == nil, !publishing, pendingPublication == nil else { return }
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

    @MainActor private func beginPublication() async {
        guard canPublish else { return }
        pendingPublication = CampaignPublicationAttempt(
            expectedVersion: version, requestID: UUID()
        )
        await sendPublication(retry: false)
    }

    @MainActor private func sendPublication(retry: Bool) async {
        guard let attempt = pendingPublication, !publishing else { return }
        publishing = true
        publicationError = nil
        publicationMessage = nil
        do {
            if retry {
                // A read can reveal current state, but only the exact-key RPC
                // confirms that this publication attempt committed.
                _ = try await CampaignPublicationService.read(campaignID: campaignID)
            }
            let result = try await CampaignPublicationService.publish(
                campaignID: campaignID, expectedVersion: attempt.expectedVersion,
                requestID: attempt.requestID
            )
            published = true
            intake = .open
            intakePublishedVersion = result
            loadingIntake = false
            intakeError = nil
            pendingPublication = nil
            confirmPublication = false
            publicationMessage = "Version \(result) is published. Applications are open."
            onSaved()
        } catch let error as PostgrestError {
            if ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]
                .contains(error.code) {
                pendingPublication = nil
                switch error.code {
                case "22023":
                    publicationError = "Complete the saved brief, compensation, and category details. Shop listings need 3–10 distinct photos."
                case "42501":
                    publicationError = "This Brand is not verified for publication, or owner access changed."
                case "23505":
                    publicationError = "A public listing of this type may already be active."
                case "P0001":
                    publicationError = "The campaign changed elsewhere. Copy unsaved edits before reloading."
                default:
                    publicationError = "This draft cannot be published in its current state."
                }
            } else {
                publicationError = "Publication is uncertain. Check the original request before publishing again."
            }
        } catch {
            publicationError = "Publication is uncertain. Check the original request before publishing again."
        }
        publishing = false
    }

    @MainActor private func refreshIntake() async {
        loadingIntake = true
        intakeError = nil
        intakeMessage = nil
        do {
            guard let current = try await CampaignIntakeService.read(campaignID: campaignID),
                  current.state == "published",
                  let currentVersion = current.published_version,
                  currentVersion > 0 else {
                throw CampaignEditorError.invalid("Current application intake is unavailable.")
            }
            intake = current.application_intake
            intakePublishedVersion = currentVersion
        } catch {
            intake = nil
            intakePublishedVersion = nil
            intakeError = "Current application intake could not load."
        }
        loadingIntake = false
    }

    @MainActor private func changeIntake(retry: Bool) async {
        guard published, !changingIntake else { return }
        if !retry {
            guard pendingIntake == nil, intakeError == nil, let intake,
                  intake == .open || intake == .paused,
                  let intakePublishedVersion, intakePublishedVersion > 0,
                  !loadingIntake else { return }
            pendingIntake = CampaignIntakeAttempt(
                expectedPublishedVersion: intakePublishedVersion,
                expectedIntake: intake,
                requestID: UUID()
            )
        }
        guard let attempt = pendingIntake else { return }
        changingIntake = true
        intakeError = nil
        intakeMessage = nil
        do {
            if retry {
                // The read reconciles status, but only the same request ID
                // confirms that this owner's original transition committed.
                _ = try await CampaignIntakeService.read(campaignID: campaignID)
            }
            let confirmed: CosignApplicationIntake
            switch attempt.expectedIntake {
            case .open:
                confirmed = try await CampaignIntakeService.pause(
                    campaignID: campaignID,
                    expectedPublishedVersion: attempt.expectedPublishedVersion,
                    requestID: attempt.requestID
                )
            case .paused:
                confirmed = try await CampaignIntakeService.resume(
                    campaignID: campaignID,
                    expectedPublishedVersion: attempt.expectedPublishedVersion,
                    requestID: attempt.requestID
                )
            case .closed:
                throw CampaignEditorError.invalid("Closed intake cannot be changed here.")
            }
            intake = confirmed
            pendingIntake = nil
            intakeMessage = confirmed == .paused
                ? "New applications are paused. Active work continues."
                : "New applications are open again."
            onSaved()
        } catch let error as PostgrestError {
            if ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]
                .contains(error.code) {
                pendingIntake = nil
                intakeError = switch error.code {
                case "42501": "Owner access to this Brand campaign is no longer available."
                case "55000": "This campaign is no longer accepting intake changes."
                case "P0001": "The campaign changed elsewhere. Its current intake is shown below."
                case "28000": "Your session expired. Sign in again before changing applications."
                default: "The intake change was rejected. Reload current status before trying again."
                }
                if let current = try? await CampaignIntakeService.read(campaignID: campaignID),
                   current.state == "published" {
                    intake = current.application_intake
                    intakePublishedVersion = current.published_version
                } else {
                    intake = nil
                    intakePublishedVersion = nil
                }
            } else {
                intakeError = "The result is uncertain. Check the original intake change first."
            }
        } catch {
            intakeError = "The result is uncertain. Check the original intake change first."
        }
        changingIntake = false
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
