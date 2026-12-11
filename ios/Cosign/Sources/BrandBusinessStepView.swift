import PhotosUI
import Supabase
import SwiftUI
import UIKit

struct BrandBusinessStepView: View {
    let appearance: CosignAppearance
    let brandName: String
    let draft: BrandOnboardingDraft
    let onUploadLogo: (Data, ProfileMediaUploadPlan, UUID) async throws -> String
    let onSave: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let onSaved: (BrandOnboardingDraft) -> Void
    let onBack: () -> Void

    private static let industries = [
        "Beauty & personal care", "Fashion & accessories", "Food & beverage",
        "Home & lifestyle", "Health & wellness", "Technology"
    ]

    private enum BusinessField: Hashable {
        case workEmail
        case website
        case exactYears
        case industry
        case about
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var focusedField: BusinessField?
    @StateObject private var autosave: BrandDraftAutosave
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var logoPath: String?
    @State private var logoPreview: UIImage?
    @State private var pendingLogoData: Data?
    @State private var pendingLogoPlan: ProfileMediaUploadPlan?
    @State private var pendingLogoImage: UIImage?
    @State private var registeredLogoPlan: ProfileMediaUploadPlan?
    @State private var registeredLogoPath: String?
    @State private var mediaActorID: UUID?
    @State private var mediaGeneration = 0
    @State private var activeMediaProfileID: UUID?
    @State private var activeMediaOwnerID: UUID?
    @State private var mediaBusyGeneration: Int?
    @State private var logoRecoveryFinished = false
    @State private var logoRecoveryFailed = false
    @State private var checkedLogoProfileID: UUID?
    @State private var workEmail: String
    @State private var website: String
    @State private var years: Int?
    @State private var customYears: Bool
    @State private var exactYears: String
    @State private var industry: String
    @State private var customIndustry: Bool
    @State private var about: String
    @State private var issues: [String: String] = [:]
    @State private var pendingScrollField: String?
    @AccessibilityFocusState(for: .voiceOver) private var focusedIssue: String?
    @State private var errorMessage: String?
    @State private var busy = false

    init(
        appearance: CosignAppearance,
        brandName: String,
        draft: BrandOnboardingDraft,
        onUploadLogo: @escaping (Data, ProfileMediaUploadPlan, UUID) async throws -> String,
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
            draft: draft, fields: Self.initialFields(draft),
            reload: {
                try await OnboardingDraftService.loadBrand(
                    profileID: $0.profile_id, expectedOwnerID: $0.owner_user_id
                )
            },
            rebase: { fields, latest in
                BrandOnboardingDraftFields(
                    currentScreen: fields.currentScreen,
                    logoPath: fields.logoPath,
                    workEmail: fields.workEmail,
                    website: fields.website,
                    phone: latest.phone,
                    yearsInBusiness: fields.yearsInBusiness,
                    industry: fields.industry,
                    about: fields.about,
                    campaignTypes: latest.campaign_types,
                    partnershipGoal: latest.partnership_goal
                )
            },
            save: onSave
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
        _activeMediaProfileID = State(initialValue: draft.profile_id)
        _activeMediaOwnerID = State(initialValue: draft.owner_user_id)
    }

    private var dark: Bool { appearance == .dark }
    private var mediaContextKey: String {
        "\(draft.profile_id.uuidString):\(draft.owner_user_id.uuidString)"
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.surface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var logoPickerTitle: String { logoPath == nil ? "Add logo" : "Change logo" }
    private var usesSingleColumnLayout: Bool {
        dynamicTypeSize.isAccessibilitySize || dynamicTypeSize == .xxxLarge
    }
    private var logoStatusText: String {
        if busy { return "Uploading logo…" }
        if pendingLogoPlan != nil { return "Logo upload needs confirmation" }
        if let registeredLogoPath {
            return autosave.draft.logo_path == registeredLogoPath
                ? "Logo saved" : "Saving logo to your profile…"
        }
        if !logoRecoveryFinished { return "Checking previous logo upload…" }
        return logoPath == nil ? "Choose a photo · max 5 MB" : "Logo saved"
    }
    private var brandInitials: String {
        let initials = brandName
            .split(whereSeparator: \.isWhitespace)
            .prefix(2)
            .compactMap(\.first)
        return initials.isEmpty ? "B" : String(initials).uppercased()
    }
    private var yearsColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 9), count: usesSingleColumnLayout ? 1 : 3)
    }
    private var industryColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 9), count: usesSingleColumnLayout ? 1 : 2)
    }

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
            CosignOnboardingBackground(isDark: dark)
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignOnboardingStepHeader(
                        role: "Brand setup", step: 1, total: 3,
                        title: "Business information",
                        detail: "Add your work email and company details.",
                        isDark: dark, accent: accent, backDisabled: busy,
                        onBack: { Task { await goBack() } }
                    )
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 0) {
                        identityFields
                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1).padding(.vertical, 14)
                        contactFields
                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1).padding(.vertical, 14)
                        businessFields
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { actionDock }
            .onChange(of: pendingScrollField, initial: false) { _, field in
                guard let field else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    scrollProxy.scrollTo("brand-issue-\(field)", anchor: .center)
                }
                pendingScrollField = nil
            }
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
        .onAppear {
            if draft.current_screen != "BR-ONB-001" {
                autosave.update(currentFields(screen: "BR-ONB-001"), delay: .zero)
            }
        }
        .task(id: mediaContextKey) {
            if activeMediaProfileID != draft.profile_id || activeMediaOwnerID != draft.owner_user_id {
                resetMediaContext()
            }
            await recoverPendingLogo()
        }
        .onChange(of: currentFields(screen: "BR-ONB-001")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: autosave.status) { _, status in
            guard status == .saved else { return }
            confirmRegisteredLogoIfSaved(autosave.draft)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear {
            mediaGeneration += 1
            if mediaBusyGeneration != nil {
                mediaBusyGeneration = nil
                busy = false
            }
            autosave.dispose()
        }
    }

    private var identityFields: some View {
        return VStack(alignment: .leading, spacing: 0) {
            sectionHeading("Brand identity")
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Brand logo", required: true)
                brandIdentityRow
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .contain)

                VStack(alignment: .leading, spacing: 0) {
                    hint(logoStatusText)
                    issue("logo_path")
                    if pendingLogoPlan != nil {
                        Button("Retry logo upload") { Task { await retryLogoUpload() } }
                            .font(.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(busy)
                            .padding(.top, 8)
                    }
                    if registeredLogoPlan != nil && logoRecoveryFailed {
                        Button("Retry logo confirmation") {
                            confirmRegisteredLogoIfSaved(autosave.draft)
                        }
                        .frame(minHeight: 44)
                        .font(.footnote.weight(.semibold))
                        .padding(.top, 8)
                    } else if logoRecoveryFailed {
                        Button("Retry logo check") { Task { await recoverPendingLogo() } }
                            .frame(minHeight: 44)
                            .font(.footnote.weight(.semibold))
                            .padding(.top, 8)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var brandIdentityRow: some View {
        if usesSingleColumnLayout {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    brandLogoMark
                    brandNameLabel
                }
                logoPickerButton
            }
        } else {
            HStack(spacing: 11) {
                brandLogoMark
                brandNameLabel
                Spacer(minLength: 3)
                logoPickerButton
            }
        }
    }

    private var brandNameLabel: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Company name")
                .font(.caption)
                .foregroundStyle(muted)
            Text(brandName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var brandLogoMark: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let logoPreview {
                    Image(uiImage: logoPreview)
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(LinearGradient(
                            colors: [accent.opacity(dark ? 0.24 : 0.16), CosignTheme.selectionSurface(isDark: dark)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .overlay {
                            Text(brandInitials)
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(accent)
                        }
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(accent.opacity(0.2), lineWidth: 1)
            }

            if busy && pendingLogoPlan != nil {
                ProgressView()
                    .tint(.white)
                    .frame(width: 20, height: 20)
                    .background(accent, in: Circle())
                    .offset(x: 4, y: 4)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHidden(true)
    }

    private var logoPickerButton: some View {
        let pickerTitle = logoPath == nil ? "Add logo" : "Change"
        let accessibilityTitle = logoPickerTitle
        let pickerTint = accent
        let pickerSurface = accent.opacity(dark ? 0.15 : 0.08)

        return PhotosPicker(selection: $selectedPhoto, matching: .images) {
            Text(pickerTitle)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(pickerTint)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(pickerSurface, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(pendingLogoPlan != nil ? "Upload unconfirmed"
                              : registeredLogoPlan != nil ? "Saving logo"
                              : logoRecoveryFinished ? (logoPath == nil ? "Required" : "Saved")
                              : "Checking previous upload")
        .accessibilityHint("Choose a JPEG, PNG, or WebP image under 5 megabytes.")
        .disabled(busy || !logoRecoveryFinished || registeredLogoPlan != nil ||
                  pendingLogoPlan != nil || logoRecoveryFailed)
        .onChange(of: selectedPhoto) { _, photo in
            guard photo != nil else { return }
            Task { @MainActor in await uploadSelectedLogo() }
        }
    }

    private var contactFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("Contact")
            fieldLabel("Work email", required: true)
            HStack(spacing: 4) {
                TextField(
                    text: $workEmail,
                    prompt: Text("name@company.com").foregroundColor(muted)
                ) {
                    Text("Work email")
                }
                    .keyboardType(.emailAddress)
                    .focused($focusedField, equals: .workEmail)
                    .accessibilityIdentifier("brand-business-work-email")
                    .submitLabel(.next)
                    .onSubmit { focusedField = .website }
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityHint("Required. Verify this saved address on the review step before setup can finish.")
                    .disabled(busy)
                    .onChange(of: workEmail) { _, _ in clear("work_email") }
                    .frame(maxWidth: .infinity)

                if !workEmail.isEmpty {
                    Button {
                        workEmail = ""
                        focusedField = .workEmail
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(muted)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear work email")
                    .accessibilityHint("Clears the current address so you can replace it.")
                    .accessibilityIdentifier("brand-business-work-email-clear")
                    .disabled(busy)
                }
            }
                .brandField(dark: dark)
            issue("work_email")
                .padding(.bottom, 18)

            fieldLabel("Website", optional: true)
            TextField(
                text: $website,
                prompt: Text("https://").foregroundColor(muted)
            ) {
                Text("Website")
            }
                .keyboardType(.URL)
                .focused($focusedField, equals: .website)
                .accessibilityIdentifier("brand-business-website")
                .submitLabel(.next)
                .onSubmit { focusedField = nextField(after: .website) }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .brandField(dark: dark)
                .accessibilityHint("Optional. Use a full http or https web address.")
                .disabled(busy)
                .onChange(of: website) { _, _ in clear("website") }
            issue("website")
        }
    }

    private var businessFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("Business details")
            fieldLabel("Years in business", required: true)
            LazyVGrid(columns: yearsColumns, spacing: 9) {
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
                    .focused($focusedField, equals: .exactYears)
                    .accessibilityIdentifier("brand-business-exact-years")
                    .submitLabel(.next)
                    .onSubmit { focusedField = customIndustry ? .industry : nil }
                    .brandField(dark: dark)
                    .accessibilityHint("Enter 5 or more years.")
                    .disabled(busy)
                    .onChange(of: exactYears) { _, value in
                        years = Int(value)
                        clear("years_in_business")
                    }
            }
            issue("years_in_business").padding(.bottom, 18)

            fieldLabel("Industry or focus", required: true)
            LazyVGrid(columns: industryColumns, spacing: 9) {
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
                    .focused($focusedField, equals: .industry)
                    .accessibilityIdentifier("brand-business-industry")
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .brandField(dark: dark)
                    .accessibilityHint("Required.")
                    .disabled(busy)
                    .onChange(of: industry) { _, _ in clear("industry") }
            }
            issue("industry").padding(.bottom, 18)

            fieldLabel("About the brand", optional: true)
            TextEditor(text: $about)
                .focused($focusedField, equals: .about)
                .accessibilityIdentifier("brand-business-about")
                .scrollContentBackground(.hidden)
                .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 96)
                .accessibilityLabel("About the brand")
                .accessibilityHint("Optional. Briefly describe the business.")
                .brandField(dark: dark)
                .disabled(busy)
        }
    }

    private var actionDock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if focusedField != nil {
                HStack {
                    Spacer(minLength: 0)
                    Button("Done") { focusedField = nil }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("brand-business-keyboard-done")
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if autosave.status != .saved {
                Text(saveStatusText)
                    .font(.caption)
                    .foregroundStyle(autosave.status == .error || autosave.status == .conflict
                                     ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                     : muted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if autosave.status == .error || autosave.status == .conflict {
                Button(autosave.status == .conflict ? "Apply my changes" : "Retry draft save") {
                    Task { await retryDraftSave() }
                }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(busy)
            }
            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 9) {
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? "Saving…" : "Continue")
                        .font(.headline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.white)
                .background(
                    LinearGradient(colors: [CosignTheme.purple, CosignTheme.appearanceAccent],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .frame(maxWidth: 540, alignment: .leading)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .cosignStickyActionBarSurface(isDark: dark)
        .frame(maxWidth: .infinity)
    }

    private var saveStatusText: String {
        switch autosave.status {
        case .saved: "Saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving…"
        case .error: "Draft not saved"
        case .conflict: "A newer draft was saved elsewhere"
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 11)
    }

    private func fieldLabel(_ title: String, optional: Bool = false, required: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if required {
                Text("Required")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
            }
            if optional { Text("Optional").font(.caption).foregroundStyle(muted) }
        }
        .foregroundStyle(ink)
        .padding(.bottom, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)\(required ? ", required" : optional ? ", optional" : "")")
    }

    private func hint(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(muted).padding(.top, 8)
    }

    @ViewBuilder private func issue(_ field: String) -> some View {
        if let message = issues[field] {
            Text(message)
                .font(.footnote)
                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                .padding(.top, 8)
                .id("brand-issue-\(field)")
                .accessibilityFocused($focusedIssue, equals: field)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .foregroundStyle(selected ? accent : ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityHint(selected ? "Double tap to remove this choice." : "Double tap to select this choice.")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func clear(_ field: String) {
        issues.removeValue(forKey: field)
        if focusedIssue == field { focusedIssue = nil }
        errorMessage = nil
    }

    private func nextField(after field: BusinessField) -> BusinessField? {
        switch field {
        case .website:
            if customYears { return .exactYears }
            if customIndustry { return .industry }
            return nil
        default:
            return nil
        }
    }

    private func focusableField(for issue: String) -> BusinessField? {
        switch issue {
        case "work_email": .workEmail
        case "website": .website
        case "years_in_business" where customYears: .exactYears
        case "industry" where customIndustry: .industry
        default: nil
        }
    }

    @MainActor
    private func uploadSelectedLogo() async {
        guard let photo = selectedPhoto else { return }
        await uploadLogo(photo)
    }

    @MainActor
    private func mediaContextIsCurrent(
        generation: Int, profileID: UUID, ownerID: UUID
    ) -> Bool {
        generation == mediaGeneration &&
            profileID == activeMediaProfileID && ownerID == activeMediaOwnerID
    }

    @MainActor
    private func mediaResponseIsCurrent(
        generation: Int, profileID: UUID, ownerID: UUID,
        authenticatedOwnerID: UUID, requestID: UUID? = nil, currentRequestID: UUID? = nil
    ) -> Bool {
        ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: generation,
            currentGeneration: mediaGeneration,
            requestProfileID: profileID,
            currentProfileID: activeMediaProfileID,
            requestActorID: ownerID,
            currentActorID: activeMediaOwnerID,
            authenticatedActorID: authenticatedOwnerID,
            requestID: requestID,
            currentRequestID: currentRequestID
        )
    }

    @MainActor
    private func currentAuthenticatedMediaActorID() throws -> UUID {
        let client = try CosignBackend.client
        guard let actorID = client.auth.currentSession?.user.id else {
            throw ProfileMediaError.accountChanged
        }
        return actorID
    }

    @MainActor
    private func resetMediaContext() {
        mediaGeneration += 1
        activeMediaProfileID = draft.profile_id
        activeMediaOwnerID = draft.owner_user_id
        if mediaBusyGeneration != nil {
            mediaBusyGeneration = nil
            busy = false
        }
        selectedPhoto = nil
        logoPath = draft.logo_path
        logoPreview = nil
        pendingLogoData = nil
        pendingLogoPlan = nil
        pendingLogoImage = nil
        registeredLogoPlan = nil
        registeredLogoPath = nil
        mediaActorID = nil
        logoRecoveryFinished = false
        logoRecoveryFailed = false
        checkedLogoProfileID = nil
        errorMessage = nil
    }

    @MainActor
    private func uploadLogo(_ photo: PhotosPickerItem) async {
        guard !busy, logoRecoveryFinished, !logoRecoveryFailed,
              pendingLogoPlan == nil, registeredLogoPlan == nil else { return }
        mediaGeneration += 1
        let generation = mediaGeneration
        let profileID = draft.profile_id
        let ownerID = draft.owner_user_id
        mediaBusyGeneration = generation
        busy = true
        errorMessage = nil
        issues.removeValue(forKey: "logo_path")
        defer {
            if mediaBusyGeneration == generation {
                mediaBusyGeneration = nil
                busy = false
            }
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                selectedPhoto = nil
            }
        }
        do {
            guard let original = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: original) else { throw ProfileMediaError.invalidImage }
            guard mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) else {
                return
            }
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
            let actorID = try currentAuthenticatedMediaActorID()
            guard actorID == mediaActorID,
                  mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: actorID
            ) else {
                throw ProfileMediaError.accountChanged
            }
            try ProfileMediaService.savePendingUpload(
                data: data, plan: plan, actorID: actorID, kind: .brand
            )
            pendingLogoData = data
            pendingLogoPlan = plan
            pendingLogoImage = image
            let path = try await onUploadLogo(data, plan, ownerID)
            let activeActorID = try currentAuthenticatedMediaActorID()
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: activeActorID,
                requestID: plan.requestID, currentRequestID: pendingLogoPlan?.requestID
            ) else {
                return
            }
            logoPath = path
            logoPreview = image
            registeredLogoPlan = plan
            registeredLogoPath = path
            pendingLogoData = nil
            pendingLogoPlan = nil
            pendingLogoImage = nil
        } catch ProfileMediaError.invalidImage {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = "Choose a JPEG, PNG, or WebP image under 5 MB."
            }
        } catch ProfileMediaError.pendingUploadUnavailable {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = "Couldn’t save logo retry details on this device. No upload was sent."
            }
        } catch ProfileMediaError.accountChanged {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                logoRecoveryFailed = true
                checkedLogoProfileID = nil
                errorMessage = "The signed-in account changed. Reopen the matching Brand setup before retrying this logo."
            }
        } catch {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = "Couldn’t upload the logo. Retry the same image."
            }
        }
    }

    @MainActor
    private func retryLogoUpload() async {
        guard !busy, let data = pendingLogoData,
              let plan = pendingLogoPlan, let mediaActorID else { return }
        mediaGeneration += 1
        let generation = mediaGeneration
        let profileID = draft.profile_id
        let ownerID = draft.owner_user_id
        let requestID = plan.requestID
        mediaBusyGeneration = generation
        busy = true
        errorMessage = nil
        defer {
            if mediaBusyGeneration == generation {
                mediaBusyGeneration = nil
                busy = false
            }
        }
        do {
            let actorID = try currentAuthenticatedMediaActorID()
            guard actorID == mediaActorID,
                  mediaResponseIsCurrent(
                    generation: generation, profileID: profileID, ownerID: ownerID,
                    authenticatedOwnerID: actorID,
                    requestID: requestID, currentRequestID: pendingLogoPlan?.requestID
                  ) else {
                throw ProfileMediaError.accountChanged
            }
            let path = try await onUploadLogo(data, plan, ownerID)
            let activeActorID = try currentAuthenticatedMediaActorID()
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: activeActorID,
                requestID: requestID, currentRequestID: pendingLogoPlan?.requestID
            ) else {
                return
            }
            logoPath = path
            logoPreview = pendingLogoImage
            registeredLogoPlan = plan
            registeredLogoPath = path
            pendingLogoData = nil
            pendingLogoPlan = nil
            pendingLogoImage = nil
        } catch ProfileMediaError.accountChanged {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                logoRecoveryFailed = true
                checkedLogoProfileID = nil
                errorMessage = "The signed-in account changed. Reopen the matching Brand setup before retrying this logo."
            }
        } catch {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                errorMessage = "Couldn’t upload the logo. Retry with the same file."
            }
        }
    }

    @MainActor
    private func recoverPendingLogo() async {
        guard checkedLogoProfileID != draft.profile_id, !busy else { return }
        mediaGeneration += 1
        let generation = mediaGeneration
        let profileID = draft.profile_id
        let ownerID = draft.owner_user_id
        logoRecoveryFinished = false
        logoRecoveryFailed = false
        errorMessage = nil
        do {
            let actorID = try currentAuthenticatedMediaActorID()
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: actorID
            ) else {
                throw ProfileMediaError.accountChanged
            }
            mediaActorID = actorID
            guard let recovered = try ProfileMediaService.loadPendingUpload(
                profileID: profileID, actorID: actorID, kind: .brand
            ) else {
                guard mediaResponseIsCurrent(
                    generation: generation, profileID: profileID, ownerID: ownerID,
                    authenticatedOwnerID: actorID
                ) else { return }
                checkedLogoProfileID = profileID
                logoRecoveryFinished = true
                return
            }
            guard mediaResponseIsCurrent(
                generation: generation, profileID: profileID, ownerID: ownerID,
                authenticatedOwnerID: actorID
            ) else { return }
            let image = UIImage(data: recovered.data)
            logoPreview = image
            if draft.logo_path == recovered.plan.storagePath {
                registeredLogoPlan = recovered.plan
                registeredLogoPath = recovered.plan.storagePath
                checkedLogoProfileID = profileID
                logoRecoveryFinished = true
                confirmRegisteredLogoIfSaved(draft)
            } else {
                pendingLogoData = recovered.data
                pendingLogoPlan = recovered.plan
                pendingLogoImage = image
                checkedLogoProfileID = profileID
                logoRecoveryFinished = true
                errorMessage = "A previous logo upload is unconfirmed. Retry the same upload to finish it."
            }
        } catch ProfileMediaError.accountChanged {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                logoRecoveryFailed = true
                checkedLogoProfileID = nil
                errorMessage = "This logo belongs to a different signed-in account. Reopen the matching Brand setup to continue."
            }
        } catch {
            if mediaContextIsCurrent(generation: generation, profileID: profileID, ownerID: ownerID) {
                logoRecoveryFailed = true
                errorMessage = "A previous logo upload couldn’t be checked. Retry the check before choosing another."
            }
        }
    }

    @MainActor
    private func confirmRegisteredLogoIfSaved(_ saved: BrandOnboardingDraft) {
        guard let plan = registeredLogoPlan, let path = registeredLogoPath,
              saved.logo_path == path, let mediaActorID else { return }
        do {
            try ProfileMediaService.clearPendingUpload(
                plan: plan, actorID: mediaActorID, kind: .brand
            )
            registeredLogoPlan = nil
            registeredLogoPath = nil
            logoRecoveryFailed = false
            errorMessage = nil
        } catch {
            logoRecoveryFailed = true
            errorMessage = "Logo saved. This device couldn’t finish confirmation; retry it before changing the logo."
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
        guard validation.isEmpty else {
            if let field = validation.first?.field {
                pendingScrollField = field
                Task { @MainActor in
                    await Task.yield()
                    focusedIssue = field
                    focusedField = focusableField(for: field)
                }
            }
            return
        }

        busy = true
        defer { busy = false }
        do {
            autosave.update(fields, delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "BR-ONB-002" else { throw OnboardingDraftError.unconfirmed }
            confirmRegisteredLogoIfSaved(saved)
            onSaved(saved)
        } catch {
            errorMessage = autosave.status == .conflict
                ? "This draft changed elsewhere. Your entries are here; apply them over the latest version to continue."
                : "Couldn’t save this step. Your entries are still here. Try again."
        }
    }

    @MainActor
    private func goBack() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved = try await autosave.flush()
            confirmRegisteredLogoIfSaved(saved)
            onBack()
        } catch {
            errorMessage = autosave.status == .conflict
                ? "This draft changed elsewhere. Apply your entries over the latest version before leaving this step."
                : "Couldn’t save your latest changes. Retry the draft save before leaving this step."
        }
    }

    @MainActor
    private func retryDraftSave() async {
        do {
            if autosave.status == .conflict {
                let saved = try await autosave.applyChangesToLatestDraft()
                confirmRegisteredLogoIfSaved(saved)
            } else {
                let saved = try await autosave.flush()
                confirmRegisteredLogoIfSaved(saved)
            }
            errorMessage = nil
        } catch {
            errorMessage = autosave.status == .conflict
                ? "Your draft changed elsewhere. Apply your entries again to save them over the latest version."
                : "Couldn’t save your latest changes. Your entries are still here."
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
            .background(dark ? CosignTheme.darkSurface : CosignTheme.surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
            }
    }
}

private extension View {
    func brandField(dark: Bool) -> some View { modifier(BrandFieldStyle(dark: dark)) }
}
