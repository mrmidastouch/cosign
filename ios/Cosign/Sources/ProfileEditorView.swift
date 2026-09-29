import SwiftUI
import Supabase
import UniformTypeIdentifiers

struct CreatorEditableProfile: Decodable {
    let profile_id: UUID
    let profile_revision: Int64
    let handle: String
    let display_name: String
    let avatar_path: String?
    let bio: String?
    let experience: String
    let campaign_types: [String]
    let niches: [String]
    let creative_signature: [String]
    let work_example_urls: [String]
}

struct BrandEditableProfile: Decodable {
    let profile_id: UUID
    let profile_revision: Int64
    let handle: String
    let display_name: String
    let avatar_path: String
    let bio: String?
    let contact_email: String?
    let work_email_verified: Bool
    let website: String?
    let years_in_business: Int
    let industry: String
    let about: String?
    let campaign_types: [String]
    let partnership_goal: String?
}

private struct ProfileEditorReadParameters: Encodable {
    let p_profile_id: UUID
}

private struct CreatorProfileUpdateParameters: Encodable {
    let p_profile_id: UUID
    let p_expected_revision: Int64
    let p_request_id: UUID
    let p_handle: String
    let p_display_name: String
    let p_avatar_path: String?
    let p_bio: String?
    let p_experience: String
    let p_campaign_types: [String]
    let p_niches: [String]
    let p_creative_signature: [String]
    let p_work_example_urls: [String]

    enum CodingKeys: String, CodingKey {
        case p_profile_id, p_expected_revision, p_request_id, p_handle, p_display_name
        case p_avatar_path, p_bio, p_experience, p_campaign_types, p_niches
        case p_creative_signature, p_work_example_urls
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(p_profile_id, forKey: .p_profile_id)
        try container.encode(p_expected_revision, forKey: .p_expected_revision)
        try container.encode(p_request_id, forKey: .p_request_id)
        try container.encode(p_handle, forKey: .p_handle)
        try container.encode(p_display_name, forKey: .p_display_name)
        try container.encode(p_avatar_path, forKey: .p_avatar_path)
        try container.encode(p_bio, forKey: .p_bio)
        try container.encode(p_experience, forKey: .p_experience)
        try container.encode(p_campaign_types, forKey: .p_campaign_types)
        try container.encode(p_niches, forKey: .p_niches)
        try container.encode(p_creative_signature, forKey: .p_creative_signature)
        try container.encode(p_work_example_urls, forKey: .p_work_example_urls)
    }
}

private struct BrandProfileUpdateParameters: Encodable {
    let p_profile_id: UUID
    let p_expected_revision: Int64
    let p_request_id: UUID
    let p_handle: String
    let p_display_name: String
    let p_avatar_path: String
    let p_website: String?
    let p_years_in_business: Int
    let p_industry: String
    let p_about: String?
    let p_campaign_types: [String]
    let p_partnership_goal: String?

    enum CodingKeys: String, CodingKey {
        case p_profile_id, p_expected_revision, p_request_id, p_handle, p_display_name
        case p_avatar_path, p_website, p_years_in_business, p_industry, p_about
        case p_campaign_types, p_partnership_goal
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(p_profile_id, forKey: .p_profile_id)
        try container.encode(p_expected_revision, forKey: .p_expected_revision)
        try container.encode(p_request_id, forKey: .p_request_id)
        try container.encode(p_handle, forKey: .p_handle)
        try container.encode(p_display_name, forKey: .p_display_name)
        try container.encode(p_avatar_path, forKey: .p_avatar_path)
        try container.encode(p_website, forKey: .p_website)
        try container.encode(p_years_in_business, forKey: .p_years_in_business)
        try container.encode(p_industry, forKey: .p_industry)
        try container.encode(p_about, forKey: .p_about)
        try container.encode(p_campaign_types, forKey: .p_campaign_types)
        try container.encode(p_partnership_goal, forKey: .p_partnership_goal)
    }
}

private struct CreatorProfileSave: Equatable {
    var handle: String
    var displayName: String
    var avatarPath: String?
    var bio: String?
    var experience: String
    var campaignTypes: [String]
    var niches: [String]
    var creativeSignature: [String]
    var workExampleURLs: [String]
}

private struct BrandProfileSave: Equatable {
    var handle: String
    var displayName: String
    var avatarPath: String
    var website: String?
    var yearsInBusiness: Int
    var industry: String
    var about: String?
    var campaignTypes: [String]
    var partnershipGoal: String?
}

private struct PendingCreatorProfileSave {
    let revision: Int64
    let requestID: UUID
    let values: CreatorProfileSave
}

private struct PendingBrandProfileSave {
    let revision: Int64
    let requestID: UUID
    let values: BrandProfileSave
}

private enum ProfileEditorService {
    static func loadCreator(profileID: UUID) async throws -> CreatorEditableProfile {
        let rows: [CreatorEditableProfile] = try await CosignBackend.client
            .rpc("get_my_creator_profile_for_edit", params: ProfileEditorReadParameters(
                p_profile_id: profileID
            )).execute().value
        guard rows.count == 1, rows[0].profile_id == profileID else {
            throw ProfileEditorServiceError.unavailable
        }
        return rows[0]
    }

    static func loadBrand(profileID: UUID) async throws -> BrandEditableProfile {
        let rows: [BrandEditableProfile] = try await CosignBackend.client
            .rpc("get_my_brand_profile_for_edit", params: ProfileEditorReadParameters(
                p_profile_id: profileID
            )).execute().value
        guard rows.count == 1, rows[0].profile_id == profileID else {
            throw ProfileEditorServiceError.unavailable
        }
        return rows[0]
    }

    static func saveCreator(
        profileID: UUID, attempt: PendingCreatorProfileSave
    ) async throws -> Int64 {
        try await CosignBackend.client.rpc(
            "update_my_creator_profile",
            params: CreatorProfileUpdateParameters(
                p_profile_id: profileID,
                p_expected_revision: attempt.revision,
                p_request_id: attempt.requestID,
                p_handle: attempt.values.handle,
                p_display_name: attempt.values.displayName,
                p_avatar_path: attempt.values.avatarPath,
                p_bio: attempt.values.bio,
                p_experience: attempt.values.experience,
                p_campaign_types: attempt.values.campaignTypes,
                p_niches: attempt.values.niches,
                p_creative_signature: attempt.values.creativeSignature,
                p_work_example_urls: attempt.values.workExampleURLs
            )
        ).execute().value
    }

    static func saveBrand(
        profileID: UUID, attempt: PendingBrandProfileSave
    ) async throws -> Int64 {
        try await CosignBackend.client.rpc(
            "update_my_brand_profile",
            params: BrandProfileUpdateParameters(
                p_profile_id: profileID,
                p_expected_revision: attempt.revision,
                p_request_id: attempt.requestID,
                p_handle: attempt.values.handle,
                p_display_name: attempt.values.displayName,
                p_avatar_path: attempt.values.avatarPath,
                p_website: attempt.values.website,
                p_years_in_business: attempt.values.yearsInBusiness,
                p_industry: attempt.values.industry,
                p_about: attempt.values.about,
                p_campaign_types: attempt.values.campaignTypes,
                p_partnership_goal: attempt.values.partnershipGoal
            )
        ).execute().value
    }
}

private enum ProfileEditorServiceError: Error {
    case unavailable
}

private enum ProfileEditorPhase: Equatable {
    case loading
    case ready
    case saving
    case uncertain
    case conflict
    case unavailable
    case failed
}

struct CreatorProfileEditorView: View {
    @State private var appearance: CosignAppearance
    let onAppearanceChanged: (CosignAppearance) -> Void

    init(appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in }) {
        _appearance = State(initialValue: appearance)
        self.onAppearanceChanged = onAppearanceChanged
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var profile: CreatorEditableProfile?
    @State private var profileID: UUID?
    @State private var revision: Int64 = 1
    @State private var fields = CreatorProfileSave(
        handle: "", displayName: "", avatarPath: nil, bio: nil,
        experience: "", campaignTypes: [], niches: [], creativeSignature: [],
        workExampleURLs: []
    )
    @State private var savedFields = CreatorProfileSave(
        handle: "", displayName: "", avatarPath: nil, bio: nil,
        experience: "", campaignTypes: [], niches: [], creativeSignature: [],
        workExampleURLs: []
    )
    @State private var avatarURL: URL?
    @State private var pendingSave: PendingCreatorProfileSave?
    @State private var pendingUpload: ProfileMediaUploadPlan?
    @State private var pendingUploadData: Data?
    @State private var fileImporterVisible = false
    @State private var phase: ProfileEditorPhase = .loading
    @State private var message: String?
    @State private var validationMessage: String?

    private let campaignOptions = ["tiktok_shop", "ugc", "meta_ads"]
    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var warningInk: Color { dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var locked: Bool { [.loading, .saving, .uncertain, .conflict, .unavailable, .failed].contains(phase) }
    private var dirty: Bool { fields != savedFields }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editorHeader
                    Text("Your public profile").font(.caption.weight(.bold))
                        .tracking(1).foregroundStyle(accent).textCase(.uppercase)
                    Text("Edit your profile").font(.system(size: 31, weight: .bold))
                        .tracking(-0.8).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Changes save to the same profile Brands see on Cosign.")
                        .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

                    if phase == .loading {
                        ProgressView("Loading your profile…").frame(maxWidth: .infinity, minHeight: 130)
                    } else if phase == .unavailable {
                        unavailablePanel
                    } else if phase == .failed {
                        failurePanel
                    } else {
                        identitySection
                        accountsSection
                        creativeSection
                        saveControls
                    }
                    supportSection
                    accountSection
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .fileImporter(isPresented: $fileImporterVisible,
                      allowedContentTypes: [.jpeg, .png, .webP], allowsMultipleSelection: false) { result in
            Task { await importImage(result) }
        }
        .task { await load() }
    }

    private var editorHeader: some View {
        HStack {
            Button { dismiss() } label: {
                Label("Back to Desk", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .accessibilityHint("Returns to your Creator Desk")
            Spacer()
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 95).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
        }
    }

    private var identitySection: some View {
        editorSection("Your identity") {
            avatarControls(required: false)
            editorField("Display name") {
                TextField("Display name", text: binding(\.displayName))
                    .textContentType(.name).disabled(locked)
            }
            editorField("Handle") {
                HStack(spacing: 5) {
                    Text("@").foregroundStyle(muted)
                    TextField("Handle", text: binding(\.handle))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(locked)
                }.padding(12).background(canvas, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(borderColor, lineWidth: 1))
            }
            editorField("About you") {
                TextField("Help Brands understand what you create.", text: optionalStringBinding(\.bio), axis: .vertical)
                    .lineLimit(3...6).disabled(locked)
            }
            editorField("Your experience") {
                TextField("Describe your experience", text: binding(\.experience), axis: .vertical)
                    .lineLimit(3...6).disabled(locked)
            }
        }
    }

    private var creativeSection: some View {
        editorSection("Work and creative style") {
            choiceGrid("Campaign types", values: campaignOptions, selected: fields.campaignTypes,
                       labels: ["tiktok_shop": "TikTok Shop", "ugc": "UGC", "meta_ads": "Meta Ads"],
                       minimum: 1, maximum: 3) { toggle($0, in: \.campaignTypes, maximum: 3) }
            choiceGrid("Niches", values: mergedOptions(CreatorProfileOptions.niches, selected: fields.niches),
                       selected: fields.niches, minimum: 1, maximum: 5) { toggle($0, in: \.niches, maximum: 5) }
            choiceGrid("Creative Signature", values: mergedOptions(CreatorProfileOptions.signatureTraits, selected: fields.creativeSignature),
                       selected: fields.creativeSignature, minimum: 3, maximum: 5) { toggle($0, in: \.creativeSignature, maximum: 5) }
            VStack(alignment: .leading, spacing: 10) {
                Text("Work examples").font(.subheadline.weight(.bold)).foregroundStyle(ink)
                Text("Add 3–6 links to work you want Brands to see.").font(.caption).foregroundStyle(muted)
                ForEach(Array(fields.workExampleURLs.indices), id: \.self) { index in
                    HStack(spacing: 8) {
                        TextField("Work example \(index + 1)", text: listBinding(index))
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(locked)
                        Button { removeWorkExample(index) } label: {
                            Image(systemName: "minus.circle").font(.title3).frame(width: 44, height: 44)
                        }
                        .disabled(locked || fields.workExampleURLs.count <= 3)
                        .accessibilityLabel("Remove work example \(index + 1)")
                    }
                }
                if fields.workExampleURLs.count < 6 {
                    Button("Add another link", systemImage: "plus") {
                        fields.workExampleURLs.append("")
                    }
                    .frame(minHeight: 44).disabled(locked)
                }
            }
        }
    }

    private var accountsSection: some View {
        editorSection("Connected accounts") {
            Text("Choose which provider-verified accounts appear on your public profile. Accounts selected for a campaign or deal stay private to that work.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                CreatorProfileAccountsView(appearance: appearance)
            } label: {
                Label("Manage connected accounts", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered).tint(accent)
            .accessibilityHint("Choose which verified accounts appear on your public profile")
        }
    }

    @ViewBuilder
    private var supportSection: some View {
        editorSection("Help and support") {
            Text("Join the Cosign Discord for help. Keep passwords and private account or campaign details out of public channels.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Link(destination: CosignSupportLinks.discordInviteURL) {
                Label("Join Cosign on Discord", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            }
            .accessibilityHint("Opens the Cosign Discord invite")
            if SupportTicketsAvailability.previewReady {
                NavigationLink {
                    SupportTicketsView(appearance: appearance, mode: .bugReport)
                } label: {
                    Label("Report a bug", systemImage: "ladybug")
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                }
                .accessibilityHint("Send a private bug report to Cosign")
            }
        }
    }

    private var accountSection: some View {
        editorSection("Account and data") {
            Text("Review account deletion, export, provider, and public policy status.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                AppearanceSettingsView(onApplied: { value in
                    appearance = value
                    onAppearanceChanged(value)
                })
            } label: {
                Label("Appearance", systemImage: "circle.lefthalf.filled")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered).tint(accent)
            NavigationLink {
                AccountLifecycleView(appearance: appearance)
            } label: {
                Label("Manage account", systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered).tint(accent)
        }
    }

    private var saveControls: some View {
        VStack(spacing: 10) {
            if let message {
                Text(message).font(.footnote.weight(.semibold))
                    .foregroundStyle(message.hasPrefix("Profile saved") ? successInk : errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(message.hasPrefix("Profile saved") ? .updatesFrequently : .isStaticText)
            }
            if let validationMessage {
                Text(validationMessage).font(.footnote).foregroundStyle(errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.updatesFrequently)
            }
            if phase == .conflict {
                Button("Reload the latest profile") { Task { await load() } }
                    .buttonStyle(.bordered).frame(minHeight: 44)
            }
            Button(phase == .saving ? "Saving…" : phase == .uncertain ? "Retry save" : "Save profile") {
                Task { await submit() }
            }
            .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
            .disabled(phase == .saving || phase == .conflict || (phase == .ready && !dirty))
        }
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your profile could not load").font(.headline).foregroundStyle(ink)
            Text("Your saved profile is unchanged. Check your connection and retry.")
                .font(.subheadline).foregroundStyle(muted)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Creator profile unavailable").font(.headline).foregroundStyle(ink)
            Text("We couldn't find an editable Creator profile for this account. Return to your Desk to check setup.")
                .font(.subheadline).foregroundStyle(muted)
            Button("Back to Desk") { dismiss() }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func avatarControls(required: Bool) -> some View {
        HStack(spacing: 15) {
            avatarView(path: fields.avatarPath, url: avatarURL, fallback: "C")
            VStack(alignment: .leading, spacing: 5) {
                Button(fields.avatarPath == nil ? "Add a photo" : "Change photo") {
                    fileImporterVisible = true
                }.frame(minHeight: 44).disabled(locked || pendingUpload != nil)
                if !required, fields.avatarPath != nil {
                    Button("Remove photo") { fields.avatarPath = nil; avatarURL = nil }
                        .font(.caption.weight(.semibold)).frame(minHeight: 44).disabled(locked)
                }
                Text("JPEG, PNG or WebP · under 5 MB · optional")
                    .font(.caption2).foregroundStyle(muted)
                if let uploadMessage {
                    Text(uploadMessage).font(.caption).foregroundStyle(errorInk)
                    if pendingUpload != nil {
                        Button("Retry image upload") { Task { await retryImageUpload() } }
                            .font(.caption.weight(.semibold)).frame(minHeight: 44).disabled(locked)
                    }
                }
            }
        }
    }

    @State private var uploadMessage: String?

    private func importImage(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first,
              let profileID else { return }
        guard url.startAccessingSecurityScopedResource() else {
            uploadMessage = "Cosign couldn't open that image. Choose it again."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let data = try Data(contentsOf: url)
            guard let contentType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType else {
                throw ProfileMediaError.invalidImage
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: profileID, kind: .creator,
                contentType: contentType, byteCount: data.count
            )
            pendingUpload = plan
            pendingUploadData = data
            await retryImageUpload()
        } catch {
            uploadMessage = "Choose a JPEG, PNG, or WebP image under 5 MB."
        }
    }

    private func retryImageUpload() async {
        guard let plan = pendingUpload, let data = pendingUploadData else { return }
        uploadMessage = nil
        do {
            let path = try await ProfileMediaService.uploadAndRegister(data: data, plan: plan)
            let signedURL = try await ProfileMediaService.previewURL(storagePath: path)
            fields.avatarPath = path
            avatarURL = signedURL
            pendingUpload = nil
            pendingUploadData = nil
        } catch {
            uploadMessage = "The image could not be confirmed. Retry the same upload."
        }
    }

    private func avatarView(path: String?, url: URL?, fallback: String) -> some View {
        Group {
            if path != nil, let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { Text(fallback).font(.title.bold()).foregroundStyle(accent) }
                }
            } else {
                Text(fallback).font(.title.bold()).foregroundStyle(accent)
            }
        }
        .frame(width: 78, height: 78).clipShape(Circle())
        .overlay(Circle().strokeBorder(borderColor, lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel(path == nil ? "No profile photo selected" : "Current profile photo")
    }

    private func editorSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(borderColor, lineWidth: 1))
    }

    private func editorField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            content().padding(11).background(canvas, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(borderColor, lineWidth: 1))
        }
    }

    private func choiceGrid(_ title: String, values: [String], selected: [String],
                            labels: [String: String] = [:], minimum: Int, maximum: Int,
                            toggleSelection: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text("\(selected.count) selected · choose \(minimum)–\(maximum)")
                .font(.caption).foregroundStyle(muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let active = selected.contains(value)
                    let disabled = locked || (!active && selected.count >= maximum)
                    Button { toggleSelection(value) } label: {
                        HStack(spacing: 4) {
                            Text(labels[value] ?? value).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: active ? "checkmark" : "plus").font(.caption.bold())
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active ? CosignTheme.selectionAccent(isDark: dark) : ink)
                        .padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 44)
                        .background(active ? CosignTheme.selectionSurface(isDark: dark) : canvas, in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            active ? CosignTheme.selectionAccent(isDark: dark) : borderColor,
                            lineWidth: 1
                        ))
                    }
                    .buttonStyle(.plain).disabled(disabled).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CreatorProfileSave, Value>) -> Binding<Value> {
        Binding(get: { fields[keyPath: keyPath] }, set: { value in
            fields[keyPath: keyPath] = value
            validationMessage = nil
            message = nil
        })
    }

    private func optionalStringBinding(_ keyPath: WritableKeyPath<CreatorProfileSave, String?>) -> Binding<String> {
        Binding(get: { fields[keyPath: keyPath] ?? "" }, set: { value in
            fields[keyPath: keyPath] = value.isEmpty ? nil : value
            message = nil
        })
    }

    private func listBinding(_ index: Int) -> Binding<String> {
        Binding(get: { fields.workExampleURLs.indices.contains(index) ? fields.workExampleURLs[index] : "" },
                set: { value in
            guard fields.workExampleURLs.indices.contains(index) else { return }
            fields.workExampleURLs[index] = value
            validationMessage = nil
            message = nil
        })
    }

    private func toggle(_ value: String, in keyPath: WritableKeyPath<CreatorProfileSave, [String]>, maximum: Int) {
        var values = fields[keyPath: keyPath]
        if values.contains(value) { values.removeAll { $0 == value } }
        else if values.count < maximum {
            values.append(value)
        }
        fields[keyPath: keyPath] = values
        validationMessage = nil
        message = nil
    }

    private func removeWorkExample(_ index: Int) {
        guard fields.workExampleURLs.count > 3 else { return }
        fields.workExampleURLs.remove(at: index)
        validationMessage = nil
    }

    private func mergedOptions(_ source: [String], selected: [String]) -> [String] {
        source + selected.filter { !source.contains($0) }
    }

    private var borderColor: Color { CosignTheme.controlBorder(isDark: dark) }

    @MainActor private func load() async {
        phase = .loading
        message = nil
        do {
            guard case .ready(let id) = try await OnboardingResumeService.creator() else {
                throw ProfileEditorServiceError.unavailable
            }
            let loaded = try await ProfileEditorService.loadCreator(profileID: id)
            profile = loaded
            profileID = id
            revision = loaded.profile_revision
            fields = CreatorProfileSave(
                handle: loaded.handle, displayName: loaded.display_name,
                avatarPath: loaded.avatar_path, bio: loaded.bio,
                experience: loaded.experience, campaignTypes: loaded.campaign_types,
                niches: loaded.niches, creativeSignature: loaded.creative_signature,
                workExampleURLs: loaded.work_example_urls
            )
            savedFields = fields
            if let path = loaded.avatar_path { avatarURL = try? await ProfileMediaService.previewURL(storagePath: path) }
            phase = .ready
        } catch ProfileEditorServiceError.unavailable {
            phase = .unavailable
        } catch {
            phase = .failed
        }
    }

    @MainActor private func submit() async {
        if phase == .uncertain, let pendingSave {
            await performSave(pendingSave)
            return
        }
        guard phase == .ready, profileID != nil else { return }
        let normalized = CreatorProfileSave(
            handle: fields.handle.trimmed,
            displayName: fields.displayName.trimmed,
            avatarPath: fields.avatarPath,
            bio: fields.bio?.trimmed.nilIfEmpty,
            experience: fields.experience.trimmed,
            campaignTypes: fields.campaignTypes,
            niches: fields.niches.map(\.trimmed),
            creativeSignature: fields.creativeSignature.map(\.trimmed),
            workExampleURLs: fields.workExampleURLs.map(\.trimmed)
        )
        let draft = CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-005", avatarPath: normalized.avatarPath,
            experience: normalized.experience, campaignTypes: normalized.campaignTypes,
            bio: normalized.bio, niches: normalized.niches,
            creativeSignature: normalized.creativeSignature,
            workExampleURLs: normalized.workExampleURLs
        )
        let issues = OnboardingValidation.identity(
            handle: normalized.handle, displayName: normalized.displayName
        ) + OnboardingValidation.creator(draft, screen: "CON-ONB-005")
        guard issues.isEmpty else {
            validationMessage = issues.first?.message ?? "Check your profile details."
            return
        }
        pendingSave = PendingCreatorProfileSave(revision: revision, requestID: UUID(), values: normalized)
        if let pendingSave { await performSave(pendingSave) }
    }

    @MainActor private func performSave(_ attempt: PendingCreatorProfileSave) async {
        guard let profileID else {
            phase = .failed
            message = "This profile is unavailable to this account."
            return
        }
        phase = .saving
        message = nil
        do {
            let next = try await ProfileEditorService.saveCreator(profileID: profileID, attempt: attempt)
            revision = next
            fields = attempt.values
            savedFields = attempt.values
            pendingSave = nil
            phase = .ready
            message = "Profile saved."
        } catch let error as PostgrestError {
            resolve(error.code, attempt: attempt)
        } catch {
            phase = .uncertain
            pendingSave = attempt
            message = "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    @MainActor private func resolve(_ code: String?, attempt: PendingCreatorProfileSave) {
        if code == "40001" {
            phase = .conflict
            pendingSave = nil
            message = "This profile changed in another session. Reload the latest profile before saving."
        } else if code == "42501" {
            phase = .failed
            pendingSave = nil
            message = "This profile is unavailable to this account."
        } else if code == "23505" {
            phase = .ready
            pendingSave = nil
            message = "That handle is unavailable. Choose another."
        } else if code == "22023" {
            phase = .ready
            pendingSave = nil
            message = "The server could not save these details. Check the handle, required fields and links."
        } else {
            phase = .uncertain
            pendingSave = attempt
            message = "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance { case .light: .light; case .dark: .dark; case .system: nil }
    }
}

struct BrandProfileEditorView: View {
    let workspaceID: UUID
    @State private var appearance: CosignAppearance
    let onAppearanceChanged: (CosignAppearance) -> Void

    init(workspaceID: UUID, appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in }) {
        self.workspaceID = workspaceID
        _appearance = State(initialValue: appearance)
        self.onAppearanceChanged = onAppearanceChanged
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var profile: BrandEditableProfile?
    @State private var profileID: UUID?
    @State private var revision: Int64 = 1
    @State private var fields = BrandProfileSave(
        handle: "", displayName: "", avatarPath: "", website: nil,
        yearsInBusiness: 0, industry: "", about: nil,
        campaignTypes: [], partnershipGoal: nil
    )
    @State private var savedFields = BrandProfileSave(
        handle: "", displayName: "", avatarPath: "", website: nil,
        yearsInBusiness: 0, industry: "", about: nil,
        campaignTypes: [], partnershipGoal: nil
    )
    @State private var avatarURL: URL?
    @State private var pendingSave: PendingBrandProfileSave?
    @State private var pendingUpload: ProfileMediaUploadPlan?
    @State private var pendingUploadData: Data?
    @State private var fileImporterVisible = false
    @State private var phase: ProfileEditorPhase = .loading
    @State private var message: String?
    @State private var validationMessage: String?
    @State private var uploadMessage: String?
    @State private var billingPresented = false

    private let campaignOptions = ["tiktok_shop", "ugc", "meta_ads"]
    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var warningInk: Color { dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var locked: Bool { [.loading, .saving, .uncertain, .conflict, .unavailable, .failed].contains(phase) }
    private var dirty: Bool { fields != savedFields }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editorHeader
                    Text("Your public profile").font(.caption.weight(.bold)).tracking(1)
                        .foregroundStyle(accent).textCase(.uppercase)
                    Text("Brand profile").font(.system(size: 31, weight: .bold))
                        .tracking(-0.8).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Update the company details Creators see. Your verified work email remains protected.")
                        .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    if phase == .loading { ProgressView("Loading your profile…").frame(maxWidth: .infinity, minHeight: 130) }
                    else if phase == .unavailable { unavailablePanel }
                    else if phase == .failed { failurePanel }
                    else {
                        identitySection
                        businessSection
                        saveControls
                    }
                    supportSection
                    accountSection
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 34)
            }.scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .fileImporter(isPresented: $fileImporterVisible,
                      allowedContentTypes: [.jpeg, .png, .webP], allowsMultipleSelection: false) { result in
            Task { await importImage(result) }
        }
        .task(id: workspaceID) { await load() }
    }

    private var editorHeader: some View {
        HStack {
            Button { dismiss() } label: {
                Label("Back to Desk", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            Spacer()
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 95).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
        }
    }

    private var identitySection: some View {
        editorSection("Company identity") {
            avatarControls
            editorField("Company name") {
                TextField("Company name", text: binding(\.displayName))
                    .textContentType(.organizationName).disabled(locked)
            }
            editorField("Handle") {
                HStack(spacing: 5) {
                    Text("@").foregroundStyle(muted)
                    TextField("Handle", text: binding(\.handle))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(locked)
                }
            }
            editorField("Work email") {
                VStack(alignment: .leading, spacing: 5) {
                    Text(profile?.contact_email ?? "No work email on file")
                        .font(.body).foregroundStyle(muted).textSelection(.enabled)
                    Label(profile?.work_email_verified == true ? "Verified" : "Verification required",
                          systemImage: profile?.work_email_verified == true ? "checkmark.seal.fill" : "exclamationmark.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(profile?.work_email_verified == true ? successInk : warningInk)
                }
            }
            editorField("Website (optional)") {
                TextField("https://", text: optionalStringBinding(\.website))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(locked)
            }
        }
    }

    private var businessSection: some View {
        editorSection("Business details") {
            editorField("Years in business") {
                TextField("Years in business", value: binding(\.yearsInBusiness), format: .number)
                    .keyboardType(.numberPad).disabled(locked)
            }
            editorField("Industry or focus") {
                TextField("Industry or focus", text: binding(\.industry)).disabled(locked)
            }
            editorField("About the brand (optional)") {
                TextField("Tell creators about the brand", text: optionalStringBinding(\.about), axis: .vertical)
                    .lineLimit(3...7).disabled(locked)
            }
            editorField("Partnership goal (optional)") {
                TextField("What do you want to achieve?", text: optionalStringBinding(\.partnershipGoal), axis: .vertical)
                    .lineLimit(3...6).disabled(locked)
            }
            choiceGrid("Campaign types", values: campaignOptions, selected: fields.campaignTypes,
                       labels: ["tiktok_shop": "TikTok Shop", "ugc": "UGC", "meta_ads": "Meta Ads"],
                       minimum: 1, maximum: 3) { toggleCampaign($0) }
        }
    }

    @ViewBuilder
    private var supportSection: some View {
        editorSection("Help and support") {
            Text("Join the Cosign Discord for help. Keep passwords and private account or campaign details out of public channels.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Link(destination: CosignSupportLinks.discordInviteURL) {
                Label("Join Cosign on Discord", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            }
            .accessibilityHint("Opens the Cosign Discord invite")
            if SupportTicketsAvailability.previewReady {
                NavigationLink {
                    SupportTicketsView(appearance: appearance, mode: .bugReport)
                } label: {
                    Label("Report a bug", systemImage: "ladybug")
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                }
                .accessibilityHint("Send a private bug report to Cosign")
            }
        }
    }

    private var accountSection: some View {
        editorSection("Account and data") {
            Text("Review account deletion, export, provider, and public policy status.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if BrandBillingAvailability.previewReady {
                Button { billingPresented = true } label: {
                    Label("Billing & plan", systemImage: "creditcard")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered).tint(accent)
                .sheet(isPresented: $billingPresented) { BrandBillingView() }
            }
            NavigationLink {
                AppearanceSettingsView(onApplied: { value in
                    appearance = value
                    onAppearanceChanged(value)
                })
            } label: {
                Label("Appearance", systemImage: "circle.lefthalf.filled")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered).tint(accent)
            NavigationLink {
                AccountLifecycleView(appearance: appearance)
            } label: {
                Label("Manage account", systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered).tint(accent)
        }
    }

    private var avatarControls: some View {
        HStack(spacing: 15) {
            avatarView(path: fields.avatarPath, url: avatarURL)
            VStack(alignment: .leading, spacing: 5) {
                Button(fields.avatarPath.isEmpty ? "Add a logo" : "Change logo") {
                    fileImporterVisible = true
                }.frame(minHeight: 44).disabled(locked || pendingUpload != nil)
                Text("JPEG, PNG or WebP · under 5 MB · required")
                    .font(.caption2).foregroundStyle(muted)
                if let uploadMessage {
                    Text(uploadMessage).font(.caption).foregroundStyle(errorInk)
                    if pendingUpload != nil {
                        Button("Retry logo upload") { Task { await retryImageUpload() } }
                            .font(.caption.weight(.semibold)).frame(minHeight: 44).disabled(locked)
                    }
                }
            }
        }
    }

    private var saveControls: some View {
        VStack(spacing: 10) {
            if let message {
                Text(message).font(.footnote.weight(.semibold))
                    .foregroundStyle(message.hasPrefix("Profile saved") ? successInk : errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.updatesFrequently)
            }
            if let validationMessage {
                Text(validationMessage).font(.footnote).foregroundStyle(errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.updatesFrequently)
            }
            if phase == .conflict {
                Button("Reload the latest profile") { Task { await load() } }
                    .buttonStyle(.bordered).frame(minHeight: 44)
            }
            Button(phase == .saving ? "Saving…" : phase == .uncertain ? "Retry save" : "Save profile") {
                Task { await submit() }
            }
            .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
            .disabled(phase == .saving || phase == .conflict || (phase == .ready && !dirty))
        }
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your profile could not load").font(.headline).foregroundStyle(ink)
            Text("Your saved profile is unchanged. Check your connection and retry.")
                .font(.subheadline).foregroundStyle(muted)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Brand profile unavailable").font(.headline).foregroundStyle(ink)
            Text("The selected Brand workspace does not have an editable profile available to this account. Return to your Desk to check setup.")
                .font(.subheadline).foregroundStyle(muted)
            Button("Back to Desk") { dismiss() }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func avatarView(path: String, url: URL?) -> some View {
        Group {
            if !path.isEmpty, let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { Text("B").font(.title.bold()).foregroundStyle(accent) }
                }
            } else {
                Text("B").font(.title.bold()).foregroundStyle(accent)
            }
        }
        .frame(width: 78, height: 78).clipShape(Circle())
        .overlay(Circle().strokeBorder(borderColor, lineWidth: 1))
        .accessibilityElement().accessibilityLabel(path.isEmpty ? "No brand logo selected" : "Current brand logo")
    }

    private func editorSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(borderColor, lineWidth: 1))
    }

    private func editorField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            content().padding(11).background(canvas, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(borderColor, lineWidth: 1))
        }
    }

    private func choiceGrid(_ title: String, values: [String], selected: [String],
                            labels: [String: String], minimum: Int, maximum: Int,
                            toggleSelection: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text("\(selected.count) selected · choose \(minimum)–\(maximum)")
                .font(.caption).foregroundStyle(muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let active = selected.contains(value)
                    Button { toggleSelection(value) } label: {
                        HStack {
                            Text(labels[value] ?? value).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: active ? "checkmark" : "plus").font(.caption.bold())
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active ? CosignTheme.selectionAccent(isDark: dark) : ink)
                        .padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 44)
                        .background(active ? CosignTheme.selectionSurface(isDark: dark) : canvas, in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            active ? CosignTheme.selectionAccent(isDark: dark) : borderColor,
                            lineWidth: 1
                        ))
                    }
                    .buttonStyle(.plain).disabled(locked || (!active && selected.count >= maximum))
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<BrandProfileSave, Value>) -> Binding<Value> {
        Binding(get: { fields[keyPath: keyPath] }, set: { value in
            fields[keyPath: keyPath] = value
            validationMessage = nil
            message = nil
        })
    }

    private func optionalStringBinding(_ keyPath: WritableKeyPath<BrandProfileSave, String?>) -> Binding<String> {
        Binding(get: { fields[keyPath: keyPath] ?? "" }, set: { value in
            fields[keyPath: keyPath] = value.isEmpty ? nil : value
            message = nil
        })
    }

    private func toggleCampaign(_ value: String) {
        if fields.campaignTypes.contains(value) { fields.campaignTypes.removeAll { $0 == value } }
        else if fields.campaignTypes.count < 3 { fields.campaignTypes.append(value) }
        validationMessage = nil
        message = nil
    }

    private var borderColor: Color { CosignTheme.controlBorder(isDark: dark) }

    @MainActor private func load() async {
        phase = .loading
        message = nil
        do {
            guard case .ready(let resolvedID, _, _) = try await OnboardingResumeService.brand(
                selectedWorkspaceID: workspaceID
            ), resolvedID == workspaceID else { throw ProfileEditorServiceError.unavailable }
            let loaded = try await ProfileEditorService.loadBrand(profileID: workspaceID)
            profile = loaded
            profileID = workspaceID
            revision = loaded.profile_revision
            fields = BrandProfileSave(
                handle: loaded.handle, displayName: loaded.display_name,
                avatarPath: loaded.avatar_path, website: loaded.website,
                yearsInBusiness: loaded.years_in_business, industry: loaded.industry,
                about: loaded.about, campaignTypes: loaded.campaign_types,
                partnershipGoal: loaded.partnership_goal
            )
            savedFields = fields
            if !loaded.avatar_path.isEmpty { avatarURL = try? await ProfileMediaService.previewURL(storagePath: loaded.avatar_path) }
            phase = .ready
        } catch ProfileEditorServiceError.unavailable {
            phase = .unavailable
        } catch {
            phase = .failed
        }
    }

    @MainActor private func submit() async {
        if phase == .uncertain, let pendingSave {
            await performSave(pendingSave)
            return
        }
        guard phase == .ready, profileID != nil else { return }
        let normalized = BrandProfileSave(
            handle: fields.handle.trimmed, displayName: fields.displayName.trimmed,
            avatarPath: fields.avatarPath, website: fields.website?.trimmed.nilIfEmpty,
            yearsInBusiness: fields.yearsInBusiness, industry: fields.industry.trimmed,
            about: fields.about?.trimmed.nilIfEmpty, campaignTypes: fields.campaignTypes,
            partnershipGoal: fields.partnershipGoal?.trimmed.nilIfEmpty
        )
        let identityIssues = OnboardingValidation.identity(
            handle: normalized.handle, displayName: normalized.displayName
        )
        guard identityIssues.isEmpty, !normalized.avatarPath.isEmpty,
              normalized.yearsInBusiness >= 0, !normalized.industry.isEmpty,
              !normalized.campaignTypes.isEmpty,
              Set(normalized.campaignTypes).count == normalized.campaignTypes.count,
              normalized.campaignTypes.allSatisfy(["tiktok_shop", "ugc", "meta_ads"].contains),
              normalized.website.map(isWebURL) ?? true else {
            validationMessage = identityIssues.first?.message ?? "Check the handle, logo, years, industry, website and campaign types."
            return
        }
        pendingSave = PendingBrandProfileSave(revision: revision, requestID: UUID(), values: normalized)
        if let pendingSave { await performSave(pendingSave) }
    }

    @MainActor private func performSave(_ attempt: PendingBrandProfileSave) async {
        guard let profileID else {
            phase = .failed
            message = "This profile is unavailable to this account."
            return
        }
        phase = .saving
        message = nil
        do {
            let next = try await ProfileEditorService.saveBrand(profileID: profileID, attempt: attempt)
            revision = next
            fields = attempt.values
            savedFields = attempt.values
            pendingSave = nil
            phase = .ready
            message = "Profile saved."
        } catch let error as PostgrestError {
            resolve(error.code, attempt: attempt)
        } catch {
            phase = .uncertain
            pendingSave = attempt
            message = "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    @MainActor private func resolve(_ code: String?, attempt: PendingBrandProfileSave) {
        if code == "40001" {
            phase = .conflict
            pendingSave = nil
            message = "This profile changed in another session. Reload the latest profile before saving."
        } else if code == "42501" {
            phase = .failed
            pendingSave = nil
            message = "This profile is unavailable to this account."
        } else if code == "23505" {
            phase = .ready
            pendingSave = nil
            message = "That handle is unavailable. Choose another."
        } else if code == "22023" {
            phase = .ready
            pendingSave = nil
            message = "The server could not save these details. Check the handle, industry, years and website."
        } else {
            phase = .uncertain
            pendingSave = attempt
            message = "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    private func importImage(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first,
              let profileID else { return }
        guard url.startAccessingSecurityScopedResource() else {
            uploadMessage = "Cosign couldn't open that image. Choose it again."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let data = try Data(contentsOf: url)
            guard let contentType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType else {
                throw ProfileMediaError.invalidImage
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: profileID, kind: .brand,
                contentType: contentType, byteCount: data.count
            )
            pendingUpload = plan
            pendingUploadData = data
            await retryImageUpload()
        } catch { uploadMessage = "Choose a JPEG, PNG, or WebP image under 5 MB." }
    }

    private func retryImageUpload() async {
        guard let plan = pendingUpload, let data = pendingUploadData else { return }
        uploadMessage = nil
        do {
            let path = try await ProfileMediaService.uploadAndRegister(data: data, plan: plan)
            let signedURL = try await ProfileMediaService.previewURL(storagePath: path)
            fields.avatarPath = path
            avatarURL = signedURL
            pendingUpload = nil
            pendingUploadData = nil
        } catch { uploadMessage = "The image could not be confirmed. Retry the same upload." }
    }

    private func isWebURL(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.host?.isEmpty == false else { return false }
        return true
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance { case .light: .light; case .dark: .dark; case .system: nil }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
