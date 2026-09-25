import PhotosUI
import SwiftUI
import UIKit

struct CreatorAccountsStepView: View {
    let appearance: CosignAppearance
    let displayName: String
    let handle: String
    let connections: [CreatorSocialConnection]
    let draft: CreatorOnboardingDraft
    let onUploadPhoto: (Data, ProfileMediaUploadPlan) async throws -> String
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft) -> Void
    let onBack: () -> Void

    private static let platforms: [(String, [CosignSocialPlatform])] = [
        ("TikTok", [.tiktok, .tiktokShop]), ("Instagram", [.instagram]),
        ("YouTube", [.youtube]), ("Facebook", [.facebook])
    ]

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarPath: String?
    @State private var avatarPreview: UIImage?
    @State private var pendingPhotoData: Data?
    @State private var pendingPhotoPlan: ProfileMediaUploadPlan?
    @State private var pendingPhotoImage: UIImage?
    @State private var errorMessage: String?
    @State private var busy = false

    init(
        appearance: CosignAppearance,
        displayName: String,
        handle: String,
        connections: [CreatorSocialConnection],
        draft: CreatorOnboardingDraft,
        onUploadPhoto: @escaping (Data, ProfileMediaUploadPlan) async throws -> String,
        onSave: @escaping (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft,
        onSaved: @escaping (CreatorOnboardingDraft) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.appearance = appearance
        self.displayName = displayName
        self.handle = handle
        self.connections = connections
        self.draft = draft
        self.onUploadPhoto = onUploadPhoto
        self.onSave = onSave
        self.onSaved = onSaved
        self.onBack = onBack
        _autosave = StateObject(wrappedValue: CreatorDraftAutosave(
            draft: draft, fields: Self.initialFields(draft), save: onSave
        ))
        _avatarPath = State(initialValue: draft.avatar_path)
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    private static func initialFields(_ draft: CreatorOnboardingDraft) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-001", avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    private func currentFields(screen: String) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: screen, avatarPath: avatarPath,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button { Task { await goBack() } } label: {
                        Label("Back", systemImage: "arrow.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ink)
                    .background(surface, in: Capsule())
                    .disabled(busy)
                    .padding(.bottom, 28)

                    Image("CosignWordmark")
                        .renderingMode(dark ? .template : .original)
                        .resizable().scaledToFit().frame(width: 132)
                        .foregroundStyle(ink).accessibilityLabel("Cosign")
                        .padding(.bottom, 44)
                    Text("Creator setup · 1 of 5")
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Tell us about you")
                        .font(.largeTitle.weight(.bold)).tracking(-1.1)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Your public identity is saved to your Creator profile.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 12).padding(.bottom, 28)

                    fieldLabel("Display name")
                    Text(displayName).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .creatorField(dark: dark).padding(.bottom, 18)
                    fieldLabel("Cosign handle")
                    Text("@\(handle)").frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .creatorField(dark: dark).padding(.bottom, 18)

                    fieldLabel("Profile photo", optional: true)
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("Choose or change photo", systemImage: "photo")
                            .font(.body.weight(.semibold))
                    }
                    .buttonStyle(.plain).creatorField(dark: dark).disabled(busy)
                    .onChange(of: selectedPhoto) { _, photo in
                        if let photo { Task { await uploadPhoto(photo) } }
                    }
                    if let avatarPreview {
                        Image(uiImage: avatarPreview).resizable().scaledToFill()
                            .frame(width: 100, height: 100).clipShape(Circle())
                            .padding(.top, 10)
                            .accessibilityLabel("Selected profile photo preview")
                    }
                    Text(busy ? "Uploading and registering your photo…" : avatarPath == nil
                         ? "JPEG, PNG, or WebP · under 5 MB" : "Photo saved to this draft")
                        .font(.footnote).foregroundStyle(muted).padding(.top, 8)
                    if pendingPhotoPlan != nil && errorMessage != nil {
                        Button("Retry photo upload") { Task { await retryPhotoUpload() } }
                            .font(.footnote.weight(.semibold)).disabled(busy).padding(.top, 8)
                    }

                    fieldLabel("Your public social accounts").padding(.top, 25)
                    VStack(spacing: 9) {
                        ForEach(Self.platforms, id: \.0) { platform in
                            let accounts = connections.filter { platform.1.contains($0.platform) }
                            HStack(alignment: .top, spacing: 12) {
                                Text(platform.0).font(.subheadline.weight(.semibold))
                                Spacer(minLength: 0)
                                Text(accounts.isEmpty ? "No account linked" : accounts.map {
                                    "\($0.display_handle ?? "Account") · \(Self.status($0.state))"
                                }.joined(separator: "; "))
                                    .font(.caption).foregroundStyle(muted)
                                    .multilineTextAlignment(.trailing)
                            }
                            .foregroundStyle(ink)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    Text("New account connections are being set up. You can keep filling out your profile; a provider-verified account is required before finishing.")
                        .font(.footnote).foregroundStyle(muted).padding(.top, 11)

                    if let errorMessage {
                        Text(errorMessage).font(.footnote.weight(.semibold))
                            .foregroundStyle(.red).padding(.top, 16)
                    }
                    Text(saveStatusText).font(.footnote)
                        .foregroundStyle(autosave.status == .error ? Color.red : muted)
                        .accessibilityAddTraits(.updatesFrequently).padding(.top, 16)
                    if autosave.status == .error {
                        Button("Retry draft save") { Task { await retryDraftSave() } }
                            .font(.footnote.weight(.semibold)).disabled(busy).padding(.top, 8)
                    }
                    Button { Task { await save() } } label: {
                        Text(busy ? "Saving…" : "Continue")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain).foregroundStyle(.white)
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(busy).padding(.top, 26)
                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.top, 54).padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(dark ? .dark : .light)
        .onAppear {
            if draft.current_screen != "CON-ONB-001" {
                autosave.update(currentFields(screen: "CON-ONB-001"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "CON-ONB-001")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear { autosave.dispose() }
    }

    private static func status(_ state: CosignSocialConnectionState) -> String {
        switch state {
        case .connected, .healthy: "Provider verified"
        case .syncPending: "Sync pending"
        case .permissionLimited: "Needs permission"
        case .disconnected, .revoked: "Disconnected"
        case .providerUnavailable: "Provider unavailable"
        case .authorizationPending: "Connection pending"
        }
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
        .foregroundStyle(ink).padding(.bottom, 9)
    }

    @MainActor private func uploadPhoto(_ photo: PhotosPickerItem) async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        pendingPhotoData = nil
        pendingPhotoPlan = nil
        pendingPhotoImage = nil
        defer { busy = false; selectedPhoto = nil }
        do {
            guard let original = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: original) else { throw ProfileMediaError.invalidImage }
            let data: Data
            let contentType: String
            if original.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                data = original; contentType = "image/png"
            } else if original.starts(with: [0xFF, 0xD8]) {
                data = original; contentType = "image/jpeg"
            } else if original.count >= 12,
                      String(data: original[0..<4], encoding: .ascii) == "RIFF",
                      String(data: original[8..<12], encoding: .ascii) == "WEBP" {
                data = original; contentType = "image/webp"
            } else {
                guard let jpeg = image.jpegData(compressionQuality: 0.85) else {
                    throw ProfileMediaError.invalidImage
                }
                data = jpeg; contentType = "image/jpeg"
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: draft.profile_id, kind: .creator,
                contentType: contentType, byteCount: data.count
            )
            pendingPhotoData = data
            pendingPhotoPlan = plan
            pendingPhotoImage = image
            let path = try await onUploadPhoto(data, plan)
            avatarPath = path
            avatarPreview = image
            pendingPhotoData = nil
            pendingPhotoPlan = nil
            pendingPhotoImage = nil
        } catch ProfileMediaError.invalidImage {
            errorMessage = "Choose a JPEG, PNG, or WebP image under 5 MB."
        } catch {
            errorMessage = "Couldn’t upload the photo. Retry with the same file."
        }
    }

    @MainActor private func retryPhotoUpload() async {
        guard !busy, let data = pendingPhotoData,
              let plan = pendingPhotoPlan, let image = pendingPhotoImage else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            let path = try await onUploadPhoto(data, plan)
            avatarPath = path
            avatarPreview = image
            pendingPhotoData = nil
            pendingPhotoPlan = nil
            pendingPhotoImage = nil
        } catch {
            errorMessage = "Couldn’t upload the photo. Retry with the same file."
        }
    }

    @MainActor private func save() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            autosave.update(currentFields(screen: "CON-ONB-002"), delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "CON-ONB-002" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save this step. Your entries are still here. Retry before continuing."
        }
    }

    @MainActor private func goBack() async {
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

    @MainActor private func retryDraftSave() async {
        do { _ = try await autosave.flush(); errorMessage = nil }
        catch { errorMessage = "Couldn’t save your latest changes. Your entries are still here." }
    }
}

private struct CreatorFieldStyle: ViewModifier {
    let dark: Bool

    func body(content: Content) -> some View {
        content.font(.body)
            .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
            .padding(.horizontal, 18).frame(minHeight: 54)
            .background(dark ? CosignTheme.darkSurface : .white,
                        in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .stroke(dark ? Color.white.opacity(0.16) : CosignTheme.lavenderWash, lineWidth: 1)
            }
    }
}

private extension View {
    func creatorField(dark: Bool) -> some View { modifier(CreatorFieldStyle(dark: dark)) }
}
