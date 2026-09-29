import PhotosUI
import SwiftUI
import UIKit

struct BrandBusinessStepView: View {
    let appearance: CosignAppearance
    let brandName: String
    let draft: BrandOnboardingDraft
    let onUploadLogo: (Data, ProfileMediaUploadPlan) async throws -> String
    let onSave: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let onSaved: (BrandOnboardingDraft) -> Void
    let onBack: () -> Void

    private static let industries = [
        "Beauty & personal care", "Fashion & accessories", "Food & beverage",
        "Home & lifestyle", "Health & wellness", "Technology"
    ]

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var autosave: BrandDraftAutosave
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var logoPath: String?
    @State private var logoPreview: UIImage?
    @State private var pendingLogoData: Data?
    @State private var pendingLogoPlan: ProfileMediaUploadPlan?
    @State private var pendingLogoImage: UIImage?
    @State private var workEmail: String
    @State private var website: String
    @State private var years: Int?
    @State private var customYears: Bool
    @State private var exactYears: String
    @State private var industry: String
    @State private var customIndustry: Bool
    @State private var about: String
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var busy = false

    init(
        appearance: CosignAppearance,
        brandName: String,
        draft: BrandOnboardingDraft,
        onUploadLogo: @escaping (Data, ProfileMediaUploadPlan) async throws -> String,
        onSave: @escaping (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft,
        onSaved: @escaping (BrandOnboardingDraft) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.appearance = appearance
        self.brandName = brandName
        self.draft = draft
        self.onUploadLogo = onUploadLogo
        self.onSave = onSave
        self.onSaved = onSaved
        self.onBack = onBack
        _autosave = StateObject(wrappedValue: BrandDraftAutosave(
            draft: draft, fields: Self.initialFields(draft), save: onSave
        ))
        _logoPath = State(initialValue: draft.logo_path)
        _workEmail = State(initialValue: draft.work_email ?? "")
        _website = State(initialValue: draft.website ?? "")
        _years = State(initialValue: draft.years_in_business)
        _customYears = State(initialValue: (draft.years_in_business ?? 0) >= 5)
        _exactYears = State(initialValue: String(max(5, draft.years_in_business ?? 5)))
        _industry = State(initialValue: draft.industry ?? "")
        _customIndustry = State(initialValue: draft.industry.map {
            !Self.industries.contains($0)
        } ?? false)
        _about = State(initialValue: draft.about ?? "")
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    private static func initialFields(_ draft: BrandOnboardingDraft) -> BrandOnboardingDraftFields {
        BrandOnboardingDraftFields(
            currentScreen: "BR-ONB-001", logoPath: draft.logo_path,
            workEmail: draft.work_email, website: draft.website, phone: draft.phone,
            yearsInBusiness: draft.years_in_business, industry: draft.industry,
            about: draft.about, campaignTypes: draft.campaign_types,
            partnershipGoal: draft.partnership_goal
        )
    }

    private func currentFields(screen: String, normalized: Bool = false) -> BrandOnboardingDraftFields {
        let email = normalized ? workEmail.trimmingCharacters(in: .whitespacesAndNewlines) : workEmail
        let site = normalized ? website.trimmingCharacters(in: .whitespacesAndNewlines) : website
        let focus = normalized ? industry.trimmingCharacters(in: .whitespacesAndNewlines) : industry
        let description = normalized ? about.trimmingCharacters(in: .whitespacesAndNewlines) : about
        return BrandOnboardingDraftFields(
            currentScreen: screen,
            logoPath: logoPath,
            workEmail: email,
            website: normalized && site.isEmpty ? nil : site,
            phone: draft.phone,
            yearsInBusiness: years,
            industry: focus,
            about: normalized && description.isEmpty ? nil : description,
            campaignTypes: draft.campaign_types,
            partnershipGoal: draft.partnership_goal
        )
    }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignBackButton(title: "Back", isDark: dark) {
                        Task { await goBack() }
                    }
                    .disabled(busy)
                    .padding(.bottom, 28)

                    CosignCenteredWordmark(isDark: dark).padding(.bottom, 44)

                    Text("Brand setup · 1 of 3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Tell us about your brand")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Your details save to your Brand workspace as you enter them.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .padding(.top, 12)
                        .padding(.bottom, 28)

                    fieldLabel("Brand or company name")
                    Text(brandName)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .brandField(dark: dark)
                    hint("Saved with your Cosign handle.")
                        .padding(.bottom, 18)

                    fieldLabel("Brand logo")
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("Choose or change logo", systemImage: "photo")
                            .font(.body.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .brandField(dark: dark)
                    .disabled(busy)
                    .onChange(of: selectedPhoto) { _, photo in
                        if let photo { Task { await uploadLogo(photo) } }
                    }
                    if let logoPreview {
                        Image(uiImage: logoPreview)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 110, maxHeight: 110)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                            .padding(.top, 10)
                            .accessibilityLabel("Selected brand logo preview")
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        hint(busy ? "Uploading and registering your logo…" : logoPath == nil
                             ? "JPEG, PNG, or WebP · under 5 MB" : "Logo saved to this draft")
                        issue("logo_path")
                        if pendingLogoPlan != nil && errorMessage != nil {
                            Button("Retry logo upload") { Task { await retryLogoUpload() } }
                                .font(.footnote.weight(.semibold))
                                .disabled(busy)
                                .padding(.top, 8)
                        }
                    }
                    .padding(.bottom, 18)

                    fieldLabel("Work email")
                    TextField(
                        text: $workEmail,
                        prompt: Text("name@company.com").foregroundColor(muted)
                    ) {
                        Text("Work email")
                    }
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityHint("Required. Verification email delivery is not connected in this build.")
                        .brandField(dark: dark)
                        .disabled(busy)
                        .onChange(of: workEmail) { _, _ in clear("work_email") }
                    issue("work_email")
                    hint("Use an address you can access. Verification email delivery isn’t connected in this build.")
                        .padding(.bottom, 18)

                    fieldLabel("Website", optional: true)
                    TextField(
                        text: $website,
                        prompt: Text("https://").foregroundColor(muted)
                    ) {
                        Text("Website")
                    }
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .brandField(dark: dark)
                        .disabled(busy)
                        .onChange(of: website) { _, _ in clear("website") }
                    issue("website").padding(.bottom, 18)

                    fieldLabel("Years in business")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                        ForEach(0...4, id: \.self) { value in
                            choice(value == 0 ? "New" : "\(value) \(value == 1 ? "year" : "years")",
                                   selected: !customYears && years == value) {
                                customYears = false
                                years = value
                                clear("years_in_business")
                            }
                        }
                        choice("5+ years", selected: customYears) {
                            customYears = true
                            years = Int(exactYears) ?? 5
                            clear("years_in_business")
                        }
                    }
                    if customYears {
                        fieldLabel("Exact years").padding(.top, 12)
                        TextField(
                            text: $exactYears,
                            prompt: Text("5").foregroundColor(muted)
                        ) {
                            Text("Exact years in business")
                        }
                            .keyboardType(.numberPad)
                            .brandField(dark: dark)
                            .disabled(busy)
                            .onChange(of: exactYears) { _, value in
                                years = Int(value)
                                clear("years_in_business")
                            }
                    }
                    issue("years_in_business").padding(.bottom, 18)

                    fieldLabel("Industry or focus")
                    VStack(spacing: 9) {
                        ForEach(Self.industries, id: \.self) { value in
                            choice(value, selected: !customIndustry && industry == value) {
                                customIndustry = false
                                industry = value
                                clear("industry")
                            }
                        }
                        choice("Other", selected: customIndustry) {
                            customIndustry = true
                            industry = ""
                            clear("industry")
                        }
                    }
                    if customIndustry {
                        fieldLabel("Describe your focus").padding(.top, 12)
                        TextField(
                            text: $industry,
                            prompt: Text("Your focus").foregroundColor(muted)
                        ) {
                            Text("Describe your focus")
                        }
                            .brandField(dark: dark)
                            .disabled(busy)
                            .onChange(of: industry) { _, _ in clear("industry") }
                    }
                    issue("industry").padding(.bottom, 18)

                    fieldLabel("About the brand", optional: true)
                    TextEditor(text: $about)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .accessibilityLabel("About the brand")
                        .accessibilityHint("Optional")
                        .brandField(dark: dark)
                        .disabled(busy)
                        .padding(.bottom, 18)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .accessibilityAddTraits(.updatesFrequently)
                            .padding(.bottom, 12)
                    }
                    Text(saveStatusText)
                        .font(.footnote)
                        .foregroundStyle(autosave.status == .error ? Color.red : muted)
                        .accessibilityAddTraits(.updatesFrequently)
                        .padding(.top, 10)
                    if autosave.status == .error {
                        Button("Retry draft save") { Task { await retryDraftSave() } }
                            .font(.footnote.weight(.semibold))
                            .disabled(busy)
                            .padding(.top, 8)
                    }
                    Button {
                        Task { await save() }
                    } label: {
                        Text(busy ? "Saving…" : "Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(busy)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(dark ? .dark : .light)
        .onAppear {
            if draft.current_screen != "BR-ONB-001" {
                autosave.update(currentFields(screen: "BR-ONB-001"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "BR-ONB-001")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear { autosave.dispose() }
    }

    private var saveStatusText: String {
        switch autosave.status {
        case .saved: "Draft saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving draft…"
        case .error: "Draft couldn’t save. Your entries are still here."
        }
    }

    private func fieldLabel(_ title: String, optional: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if optional { Text("Optional").font(.caption).foregroundStyle(muted) }
        }
        .foregroundStyle(ink)
        .padding(.bottom, 9)
    }

    private func hint(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(muted).padding(.top, 8)
    }

    @ViewBuilder private func issue(_ field: String) -> some View {
        if let message = issues[field] {
            Text(message).font(.footnote).foregroundStyle(.red).padding(.top, 8)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? CosignTheme.selectionAccent(isDark: dark) : muted)
                Text(title).foregroundStyle(ink)
                Spacer(minLength: 0)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? CosignTheme.selectionSurface(isDark: dark) : surface,
                        in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(selected
                            ? CosignTheme.selectionAccent(isDark: dark)
                            : CosignTheme.controlBorder(isDark: dark, light: muted.opacity(0.2)), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func clear(_ field: String) {
        issues.removeValue(forKey: field)
        errorMessage = nil
    }

    @MainActor
    private func uploadLogo(_ photo: PhotosPickerItem) async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        issues.removeValue(forKey: "logo_path")
        pendingLogoData = nil
        pendingLogoPlan = nil
        pendingLogoImage = nil
        defer { busy = false; selectedPhoto = nil }
        do {
            guard let original = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: original) else { throw ProfileMediaError.invalidImage }
            let data: Data
            let contentType: String
            if original.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                data = original
                contentType = "image/png"
            } else if original.starts(with: [0xFF, 0xD8]) {
                data = original
                contentType = "image/jpeg"
            } else if original.count >= 12,
                      String(data: original[0..<4], encoding: .ascii) == "RIFF",
                      String(data: original[8..<12], encoding: .ascii) == "WEBP" {
                data = original
                contentType = "image/webp"
            } else {
                guard let jpeg = image.jpegData(compressionQuality: 0.85) else {
                    throw ProfileMediaError.invalidImage
                }
                data = jpeg
                contentType = "image/jpeg"
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: draft.profile_id, kind: .brand,
                contentType: contentType, byteCount: data.count
            )
            pendingLogoData = data
            pendingLogoPlan = plan
            pendingLogoImage = image
            let path = try await onUploadLogo(data, plan)
            logoPath = path
            logoPreview = image
            pendingLogoData = nil
            pendingLogoPlan = nil
            pendingLogoImage = nil
        } catch ProfileMediaError.invalidImage {
            errorMessage = "Choose a JPEG, PNG, or WebP image under 5 MB."
        } catch {
            errorMessage = "Couldn’t upload the logo. Choose it again to retry."
        }
    }

    @MainActor
    private func retryLogoUpload() async {
        guard !busy, let data = pendingLogoData,
              let plan = pendingLogoPlan, let image = pendingLogoImage else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            let path = try await onUploadLogo(data, plan)
            logoPath = path
            logoPreview = image
            pendingLogoData = nil
            pendingLogoPlan = nil
            pendingLogoImage = nil
        } catch {
            errorMessage = "Couldn’t upload the logo. Retry with the same file."
        }
    }

    @MainActor
    private func save() async {
        guard !busy else { return }
        let fields = currentFields(screen: "BR-ONB-002", normalized: true)
        var validation = OnboardingValidation.brand(fields, screen: "BR-ONB-001")
        if customYears && (years ?? 0) < 5 {
            validation.append(.init(field: "years_in_business", message: "Enter an exact number of at least 5 years."))
        }
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else { return }

        busy = true
        defer { busy = false }
        do {
            autosave.update(fields, delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "BR-ONB-002" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save this step. Your entries are still here. Reload if this draft changed on another device."
        }
    }

    @MainActor
    private func goBack() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await autosave.flush()
            onBack()
        } catch {
            errorMessage = "Couldn’t save your latest changes. Retry the draft save before leaving this step."
        }
    }

    @MainActor
    private func retryDraftSave() async {
        do {
            _ = try await autosave.flush()
            errorMessage = nil
        } catch {
            errorMessage = "Couldn’t save your latest changes. Your entries are still here."
        }
    }
}

private struct BrandFieldStyle: ViewModifier {
    let dark: Bool

    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
            .background(dark ? CosignTheme.darkSurface : .white, in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
            }
    }
}

private extension View {
    func brandField(dark: Bool) -> some View { modifier(BrandFieldStyle(dark: dark)) }
}
