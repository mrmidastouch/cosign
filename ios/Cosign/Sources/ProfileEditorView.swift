import SwiftUI
import UIKit
import Supabase
import UniformTypeIdentifiers
import Security

private func profileEditorActiveOwnerID() -> UUID? {
    guard let client = try? CosignBackend.client else { return nil }
    return client.auth.currentSession?.user.id
}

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

private struct CreatorProfileSave: Codable, Equatable {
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

private struct BrandProfileSave: Codable, Equatable {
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

private struct PendingCreatorProfileSave: Codable, Equatable {
    let revision: Int64
    let requestID: UUID
    let values: CreatorProfileSave
}

private struct PendingBrandProfileSave: Codable, Equatable {
    let revision: Int64
    let requestID: UUID
    let values: BrandProfileSave
}

private enum ProfileEditAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
    case differentAttemptPending
}

// A lost response must be retried with the exact payload and request ID.
// Profile and actor IDs scope the record so another signed-in account cannot
// resume or overwrite it on the same device.
private enum ProfileEditAttemptStore {
    private static let service = "com.cosign.profile-edit-attempt"

    private static func query(
        userID: UUID, profileID: UUID, kind: String
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(profileID.uuidString.lowercased()):\(kind)"
        ]
    }

    static func loadCreator(userID: UUID, profileID: UUID) throws -> PendingCreatorProfileSave? {
        guard let attempt = try load(
            PendingCreatorProfileSave.self,
            query: query(userID: userID, profileID: profileID, kind: "creator")
        ) else { return nil }
        guard attempt.revision > 0 else { throw ProfileEditAttemptStoreError.invalidSavedAttempt }
        return attempt
    }

    static func loadBrand(userID: UUID, profileID: UUID) throws -> PendingBrandProfileSave? {
        guard let attempt = try load(
            PendingBrandProfileSave.self,
            query: query(userID: userID, profileID: profileID, kind: "brand")
        ) else { return nil }
        guard attempt.revision > 0 else { throw ProfileEditAttemptStoreError.invalidSavedAttempt }
        return attempt
    }

    static func saveCreator(
        _ attempt: PendingCreatorProfileSave, userID: UUID, profileID: UUID
    ) throws {
        try save(attempt,
                 query: query(userID: userID, profileID: profileID, kind: "creator"))
    }

    static func saveBrand(
        _ attempt: PendingBrandProfileSave, userID: UUID, profileID: UUID
    ) throws {
        try save(attempt,
                 query: query(userID: userID, profileID: profileID, kind: "brand"))
    }

    static func clearCreator(
        _ attempt: PendingCreatorProfileSave, userID: UUID, profileID: UUID
    ) throws {
        try clear(attempt.requestID,
                  savedRequestID: { try loadCreator(userID: userID, profileID: profileID)?.requestID },
                  query: query(userID: userID, profileID: profileID, kind: "creator"))
    }

    static func clearBrand(
        _ attempt: PendingBrandProfileSave, userID: UUID, profileID: UUID
    ) throws {
        try clear(attempt.requestID,
                  savedRequestID: { try loadBrand(userID: userID, profileID: profileID)?.requestID },
                  query: query(userID: userID, profileID: profileID, kind: "brand"))
    }

    private static func load<T: Decodable>(
        _ type: T.Type, query: [String: Any]
    ) throws -> T? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw ProfileEditAttemptStoreError.unavailable(status)
        }
        guard let data = result as? Data,
              let attempt = try? JSONDecoder().decode(type, from: data) else {
            throw ProfileEditAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    private static func save<T: Codable & Equatable>(
        _ attempt: T, query: [String: Any]
    ) throws {
        if let saved = try load(T.self, query: query), saved != attempt {
            throw ProfileEditAttemptStoreError.differentAttemptPending
        }
        let data = try JSONEncoder().encode(attempt)
        let update = SecItemUpdate(query as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw ProfileEditAttemptStoreError.unavailable(update)
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw ProfileEditAttemptStoreError.unavailable(status)
        }
    }

    private static func clear(
        _ requestID: UUID,
        savedRequestID: () throws -> UUID?,
        query: [String: Any]
    ) throws {
        if let currentID = try savedRequestID(), currentID != requestID {
            throw ProfileEditAttemptStoreError.differentAttemptPending
        }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProfileEditAttemptStoreError.unavailable(status)
        }
    }
}

private enum ProfileEditorService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func loadCreator(
        profileID: UUID, expectedOwnerID: UUID
    ) async throws -> CreatorEditableProfile {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let rows: [CreatorEditableProfile] = try await context.requestClient
            .rpc("get_my_creator_profile_for_edit", params: ProfileEditorReadParameters(
                p_profile_id: profileID
            )).execute().value
        try await verifyActiveOwner(context)
        guard rows.count == 1,
              rows[0].profile_id == profileID,
              ProfileEditorProfileRevisionPolicy.isUsable(rows[0].profile_revision) else {
            throw ProfileEditorServiceError.unavailable
        }
        return rows[0]
    }

    static func loadBrand(
        profileID: UUID, expectedOwnerID: UUID
    ) async throws -> BrandEditableProfile {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let rows: [BrandEditableProfile] = try await context.requestClient
            .rpc("get_my_brand_profile_for_edit", params: ProfileEditorReadParameters(
                p_profile_id: profileID
            )).execute().value
        try await verifyActiveOwner(context)
        guard rows.count == 1,
              rows[0].profile_id == profileID,
              ProfileEditorProfileRevisionPolicy.isUsable(rows[0].profile_revision) else {
            throw ProfileEditorServiceError.unavailable
        }
        return rows[0]
    }

    static func saveCreator(
        profileID: UUID, attempt: PendingCreatorProfileSave, expectedOwnerID: UUID
    ) async throws -> Int64 {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let revision: Int64 = try await context.requestClient.rpc(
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
        try await verifyActiveOwner(context)
        return revision
    }

    static func saveBrand(
        profileID: UUID, attempt: PendingBrandProfileSave, expectedOwnerID: UUID
    ) async throws -> Int64 {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyActiveOwner(context)
        let revision: Int64 = try await context.requestClient.rpc(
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
        try await verifyActiveOwner(context)
        return revision
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard !session.accessToken.isEmpty, session.user.id == expectedOwnerID else {
            throw ProfileEditorServiceError.accountChanged
        }
        return RequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id
        )
    }

    private static func verifyActiveOwner(_ context: RequestContext) async throws {
        guard let session = try? await context.authClient.auth.session,
              session.user.id == context.ownerID else {
            throw ProfileEditorServiceError.accountChanged
        }
    }
}

enum ProfileEditorProfileRevisionPolicy {
    static func isUsable(_ revision: Int64) -> Bool {
        revision > 0
    }
}

private enum ProfileEditorServiceError: Error {
    case unavailable
    case pendingSaveUnavailable
    case pendingMediaUnavailable
    case accountChanged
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

enum ProfileEditorRequestPolicy {
    static func actorMatches(requestActorID: UUID, currentActorID: UUID?) -> Bool {
        requestActorID == currentActorID
    }

    static func workspaceMatches(
        requestWorkspaceID: UUID, currentWorkspaceID: UUID?, activeWorkspaceID: UUID?
    ) -> Bool {
        requestWorkspaceID == currentWorkspaceID && requestWorkspaceID == activeWorkspaceID
    }

    static func saveMatchesCurrentContext(
        requestProfileID: UUID, currentProfileID: UUID?,
        requestActorID: UUID, currentActorID: UUID?
    ) -> Bool {
        requestProfileID == currentProfileID && actorMatches(
            requestActorID: requestActorID, currentActorID: currentActorID
        )
    }
}

enum ProfileEditorAuthContextPolicy {
    static func shouldReset(
        isInitialSession: Bool,
        previousActorID: UUID?,
        nextActorID: UUID?
    ) -> Bool {
        !isInitialSession && previousActorID != nextActorID
    }
}

enum ProfileEditorSavePolicy {
    static func canSubmit(
        isReady: Bool,
        hasPendingRetry: Bool,
        isUploadingMedia: Bool,
        hasInFlightRequest: Bool = false
    ) -> Bool {
        !isUploadingMedia && !hasInFlightRequest && (isReady || hasPendingRetry)
    }

    static func reserveRequestID(
        activeRequestID: UUID?, requestedRequestID: UUID
    ) -> UUID? {
        guard activeRequestID == nil else { return nil }
        return requestedRequestID
    }

    static func ownsRequest(activeRequestID: UUID?, requestID: UUID) -> Bool {
        activeRequestID == requestID
    }
}

enum ProfileEditorDismissalPolicy {
    static func requiresConfirmation(
        isDirty: Bool, hasPendingSave: Bool, hasPendingMedia: Bool
    ) -> Bool {
        isDirty || hasPendingSave || hasPendingMedia
    }
}

private enum CreatorProfileEditorField: Hashable {
    case displayName
    case handle
    case bio
    case experience
    case workExample(Int)
}

private enum BrandProfileEditorField: Hashable {
    case displayName
    case handle
    case website
    case yearsInBusiness
    case industry
    case about
    case partnershipGoal
}

enum ProfileEditorSelectionPolicy {
    static func allowsToggle(
        value: String, in selection: [String], minimum: Int, maximum: Int, locked: Bool
    ) -> Bool {
        guard !locked, minimum >= 0, maximum >= minimum else { return false }
        return selection.contains(value) ? selection.count > minimum : selection.count < maximum
    }

    static func toggled(
        _ value: String, in selection: [String], minimum: Int, maximum: Int
    ) -> [String]? {
        guard allowsToggle(
            value: value, in: selection, minimum: minimum, maximum: maximum, locked: false
        ) else { return nil }
        if selection.contains(value) { return selection.filter { $0 != value } }
        return selection + [value]
    }
}

/// Keep a selected chip's state legible when its deselection is temporarily
/// disabled to enforce the minimum selection count.
private struct ProfileChoiceChipButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(!isEnabled && !selected ? 0.55 : (configuration.isPressed ? 0.86 : 1))
    }
}

enum ProfileEditorImageInputPolicy {
    enum Encoding: Equatable {
        case preserve(contentType: String)
        case convertToJPEG
    }

    static func encoding(for data: Data) -> Encoding? {
        guard !data.isEmpty else { return nil }
        let header = Array(data.prefix(12))

        if header.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return .preserve(contentType: "image/png")
        }
        if header.starts(with: [0xFF, 0xD8]) {
            return .preserve(contentType: "image/jpeg")
        }
        if header.count >= 12,
           Array(header[0..<4]) == Array("RIFF".utf8),
           Array(header[8..<12]) == Array("WEBP".utf8) {
            return .preserve(contentType: "image/webp")
        }
        return .convertToJPEG
    }
}

struct CreatorProfileEditorView: View {
    @Binding private var appearance: CosignAppearance
    let onOpenAppearance: () -> Void
    let onSignOutRequested: () -> Void
    private let navigationDock: AnyView?

    init(appearance: Binding<CosignAppearance>,
         onOpenAppearance: @escaping () -> Void = {},
         onSignOutRequested: @escaping () -> Void = {},
         navigationDock: AnyView? = nil) {
        _appearance = appearance
        self.onOpenAppearance = onOpenAppearance
        self.onSignOutRequested = onSignOutRequested
        self.navigationDock = navigationDock
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @FocusState private var focusedField: CreatorProfileEditorField?
    @State private var profile: CreatorEditableProfile?
    @State private var profileID: UUID?
    @State private var actorUserID: UUID?
    @State private var loadGeneration = 0
    @State private var mediaGeneration = 0
    @State private var mediaUploading = false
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
    @State private var saveInFlightRequestID: UUID?
    @State private var pendingUpload: ProfileMediaUploadPlan?
    @State private var pendingUploadData: Data?
    @State private var fileImporterVisible = false
    @State private var phase: ProfileEditorPhase = .loading
    @State private var message: String?
    @State private var validationMessage: String?
    @State private var settingsExpanded = false
    @State private var showingExitConfirmation = false

    private let campaignOptions = ["tiktok_shop", "ugc", "meta_ads"]
    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var warningInk: Color { dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var locked: Bool { [.loading, .saving, .uncertain, .conflict, .unavailable, .failed].contains(phase) }
    private var dirty: Bool { fields != savedFields }
    private var canSubmitProfile: Bool {
        ProfileEditorSavePolicy.canSubmit(
            isReady: phase == .ready,
            hasPendingRetry: phase == .uncertain && pendingSave != nil,
            isUploadingMedia: mediaUploading,
            hasInFlightRequest: saveInFlightRequestID != nil
        )
    }
    private var hasUnconfirmedSave: Bool {
        pendingSave != nil || phase == .saving || phase == .uncertain
    }
    private var hasUnconfirmedMedia: Bool {
        pendingUpload != nil || mediaUploading
    }
    private var requiresExitConfirmation: Bool {
        ProfileEditorDismissalPolicy.requiresConfirmation(
            isDirty: dirty,
            hasPendingSave: hasUnconfirmedSave,
            hasPendingMedia: hasUnconfirmedMedia
        )
    }
    private var exitConfirmationTitle: String {
        hasUnconfirmedSave ? "Leave while your save is being confirmed?" : "Discard unsaved changes?"
    }
    private var exitConfirmationMessage: String {
        if hasUnconfirmedSave {
            return "Cosign keeps the exact save available to retry if its result is unclear."
        }
        if dirty && hasUnconfirmedMedia {
            return "Your unsaved profile changes will be lost. The photo upload can be finished when you return."
        }
        if dirty {
            return "Your unsaved profile changes will be lost."
        }
        return "You can return to finish confirming the profile photo."
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editorHeader
                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(
                            title: "Creator profile",
                            detail: nil,
                            isDark: dark
                        )
                        .padding(.vertical, 2)
                    }

                    if phase == .loading {
                        ProgressView("Loading your profile…")
                            .frame(maxWidth: .infinity, minHeight: 130)
                            .tint(accent)
                    } else if phase == .unavailable {
                        unavailablePanel
                    } else if phase == .failed {
                        failurePanel
                    } else {
                        profileForm
                    }
                    moreSection
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 18)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // Keep editable fields from reading through the floating glass
            // dock while scrolling. This fades only the profile's scroll
            // content; the dock itself remains the shared approved artwork.
            .overlay(alignment: .bottom) {
                if workspaceHeaderIsPresented, navigationDock != nil {
                    CosignWorkspaceDockContentFade(
                        isDark: dark,
                        dynamicTypeSize: dynamicTypeSize
                    )
                }
            }
            // This editor owns a long scrolling form. Attach the real dock to
            // the ScrollView so SwiftUI keeps the last fields and save action
            // above it, including when opened from Office's nested profile link.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if workspaceHeaderIsPresented, let navigationDock {
                    navigationDock
                }
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .navigationBarBackButtonHidden(true)
        .interactiveDismissDisabled(requiresExitConfirmation)
        .confirmationDialog(
            exitConfirmationTitle,
            isPresented: $showingExitConfirmation,
            titleVisibility: .visible
        ) {
            if hasUnconfirmedSave {
                Button("Leave editor") { dismiss() }
            } else if dirty {
                Button("Discard changes", role: .destructive) { dismiss() }
            } else {
                Button("Leave editor") { dismiss() }
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text(exitConfirmationMessage)
        }
        .fileImporter(isPresented: $fileImporterVisible,
                      allowedContentTypes: [.jpeg, .png, .webP, .heic, .heif], allowsMultipleSelection: false) { result in
            Task { await importImage(result) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
                    .accessibilityIdentifier("creator-profile.keyboard-done")
            }
        }
        .task { await load() }
        .task { await watchAuthChanges() }
    }

    private var editorHeader: some View {
        HStack {
            Button(action: requestExit) {
                Label("Back", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .buttonStyle(.plain).foregroundStyle(accent)
            .accessibilityHint(requiresExitConfirmation
                ? "Checks for unsaved changes before returning to the previous workspace screen."
                : "Returns to the previous workspace screen.")
            .accessibilityIdentifier("creator-profile.back")
            Spacer()
        }
    }

    private func requestExit() {
        if requiresExitConfirmation {
            showingExitConfirmation = true
        } else {
            dismiss()
        }
    }

    private var identitySection: some View {
        editorSection("Your identity") {
            avatarControls(required: false)
            editorField("Display name") {
                TextField(
                    "Display name",
                    text: binding(\.displayName),
                    axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
                )
                    .textContentType(.name).font(.body).disabled(locked)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...4 : 1...1)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                    .focused($focusedField, equals: .displayName)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .handle }
                    .accessibilityLabel("Display name")
            }
            editorField("Handle") {
                HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 5) {
                    Text("@").foregroundStyle(muted)
                    TextField(
                        "Handle",
                        text: binding(\.handle),
                        axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
                    )
                        .font(.body).textInputAutocapitalization(.never)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...4 : 1...1)
                        .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                        .autocorrectionDisabled().disabled(locked)
                        .focused($focusedField, equals: .handle)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .bio }
                        .accessibilityLabel("Handle")
                }
            }
            editorField("About you") {
                TextField("Describe your work in a sentence or two.", text: optionalStringBinding(\.bio), axis: .vertical)
                    .font(.body).lineLimit(3...6).disabled(locked)
                    .focused($focusedField, equals: .bio)
                    .accessibilityLabel("About you")
            }
            editorField("Your experience") {
                TextField("Describe your experience", text: binding(\.experience), axis: .vertical)
                    .font(.body).lineLimit(3...6).disabled(locked)
                    .focused($focusedField, equals: .experience)
                    .accessibilityLabel("Your experience")
            }
        }
    }

    private var profileForm: some View {
        VStack(alignment: .leading, spacing: 17) {
            identitySection
            formDivider
            accountsSection
            formDivider
            creativeSection
            saveControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var formDivider: some View {
        Rectangle()
            .fill(borderColor.opacity(dark ? 0.72 : 0.62))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var creativeSection: some View {
        editorSection("Work and creative style") {
            choiceGrid("Campaign types", values: campaignOptions, selected: fields.campaignTypes,
                       labels: ["tiktok_shop": "TikTok Shop", "ugc": "UGC", "meta_ads": "Meta Ads"],
                       minimum: 1, maximum: 3) { toggle($0, in: \.campaignTypes, minimum: 1, maximum: 3) }
            choiceGrid("Niches", values: mergedOptions(CreatorProfileOptions.niches, selected: fields.niches),
                       selected: fields.niches, minimum: 1, maximum: 5) { toggle($0, in: \.niches, minimum: 1, maximum: 5) }
            choiceGrid("Creative signature", values: mergedOptions(CreatorProfileOptions.signatureTraits, selected: fields.creativeSignature),
                       selected: fields.creativeSignature, minimum: 3, maximum: 5) { toggle($0, in: \.creativeSignature, minimum: 3, maximum: 5) }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Work examples").font(.headline.weight(.semibold)).foregroundStyle(ink)
                    Spacer(minLength: 8)
                    Text("\(fields.workExampleURLs.count) / 6")
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                                    in: Capsule())
                        .accessibilityLabel("\(fields.workExampleURLs.count) of 6 work example links")
                }
                Text("Share 3–6 public links to your work.")
                    .font(.caption).foregroundStyle(muted)
                ForEach(Array(fields.workExampleURLs.indices), id: \.self) { index in
                    workExampleRow(index)
                }
                if fields.workExampleURLs.count < 6 {
                    Button("Add another link", systemImage: "plus") {
                        fields.workExampleURLs.append("")
                        clearSaveFeedback()
                        focusedField = .workExample(fields.workExampleURLs.count - 1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46).disabled(locked)
                    .buttonStyle(.bordered).tint(accent)
                }
            }
        }
    }

    @ViewBuilder private func workExampleRow(_ index: Int) -> some View {
        let canRemoveExample = !locked && fields.workExampleURLs.count > 3
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                workExampleField(index)
                if canRemoveExample {
                    workExampleRemoveButton(index, expanded: true)
                }
            }
        } else {
            HStack(spacing: 8) {
                workExampleField(index)
                if canRemoveExample {
                    workExampleRemoveButton(index, expanded: false)
                }
            }
        }
    }

    private func workExampleField(_ index: Int) -> some View {
        TextField(
            "Work example \(index + 1)",
            text: listBinding(index),
            axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
        )
            .font(.body)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...6 : 1...1)
            .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .disabled(locked)
            .focused($focusedField, equals: .workExample(index))
            .submitLabel(index < fields.workExampleURLs.count - 1 ? .next : .done)
            .onSubmit {
                if fields.workExampleURLs.indices.contains(index + 1) {
                    focusedField = .workExample(index + 1)
                } else {
                    focusedField = nil
                }
            }
            .accessibilityLabel("Work example link \(index + 1)")
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(canvas, in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius))
            .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius)
                .strokeBorder(borderColor, lineWidth: 1))
    }

    private func workExampleRemoveButton(_ index: Int, expanded: Bool) -> some View {
        return Button { removeWorkExample(index) } label: {
            Group {
                if expanded {
                    Label("Remove work example \(index + 1)", systemImage: "minus.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .padding(.horizontal, 12)
                } else {
                    Text("Remove")
                        .font(.footnote.weight(.semibold))
                        .frame(minWidth: 64, minHeight: 44)
                }
            }
            .foregroundStyle(accent)
            .background(
                accent.opacity(dark ? 0.16 : 0.10),
                in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: CosignTheme.fieldRadius)
                    .strokeBorder(accent.opacity(0.46), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove work example \(index + 1)")
    }

    private var accountsSection: some View {
        editorSection("Public accounts") {
            NavigationLink {
                CreatorProfileAccountsView(appearance: appearance, profileID: profileID)
            } label: {
                HStack {
                    Label("Choose accounts shown on profile", systemImage: "checkmark.seal")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.plain).foregroundStyle(ink)
            .accessibilityIdentifier("creator-profile.public-accounts")
            .accessibilityHint("Choose connected, verified social accounts to show on your public profile.")
        }
    }

    private var moreSection: some View {
        DisclosureGroup(isExpanded: $settingsExpanded) {
            VStack(alignment: .leading, spacing: 0) {
                Link(destination: CosignSupportLinks.discordInviteURL) {
                    settingsRow("Cosign on Discord", symbol: "bubble.left.and.bubble.right", external: true)
                }
                .accessibilityHint("Opens Discord")
                NavigationLink {
                    SupportTicketsView(appearance: appearance, mode: .bugReport)
                } label: {
                    settingsRow("Report an issue", symbol: "ladybug")
                }
                .accessibilityIdentifier("creator-profile.report-issue")
                .accessibilityHint(
                    "Opens Cosign’s in-app support status. Email and push delivery are off while setup and acceptance are pending."
                )
                if CosignBackend.notificationPreferencesEnabled {
                    NavigationLink {
                        NotificationPreferencesView(role: .creator)
                    } label: {
                        settingsRow("Notifications", symbol: "bell.badge")
                    }
                    .buttonStyle(.plain).foregroundStyle(ink)
                    .accessibilityIdentifier("creator-profile.notification-settings")
                    .accessibilityHint("Manage Creator notification preferences.")
                }
                Button(action: onOpenAppearance) {
                    settingsRow("Appearance", symbol: "circle.lefthalf.filled")
                }
                .buttonStyle(.plain).foregroundStyle(ink)
                .accessibilityIdentifier("creator-appearance-profile-entry")
                NavigationLink {
                    ProductAnalyticsSettingsView()
                } label: {
                    settingsRow("Usage analytics", symbol: "chart.bar.xaxis")
                }
                .buttonStyle(.plain).foregroundStyle(ink)
                NavigationLink {
                    AccountLifecycleView(appearance: appearance, onSignOutRequested: onSignOutRequested)
                } label: {
                    settingsRow("Account & data", symbol: "lock.shield")
                }
                .buttonStyle(.plain).foregroundStyle(ink)
                .accessibilityIdentifier("creator-profile.account-data")
                .accessibilityHint("Manage account access, request a data export, or request account deletion.")
            }
            .padding(.top, 7)
        } label: {
            HStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Account and app")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        .accessibilityIdentifier("creator-profile.account-and-app")
                    Text(accountAndAppSummary)
                        .font(.caption).foregroundStyle(muted)
                        .accessibilityIdentifier("creator-profile.settings-summary")
                }
            }
            .frame(minHeight: 44, alignment: .leading)
        }
        .tint(accent)
        .padding(15)
        .background(profileCardSurface(cornerRadius: 20))
    }

    private var accountAndAppSummary: String {
        CosignBackend.notificationPreferencesEnabled
            ? "Notifications, appearance, support, and account"
            : "Appearance, support, and account"
    }

    private func settingsRow(_ title: String, symbol: String, external: Bool = false) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Image(systemName: external ? "arrow.up.right" : "chevron.right").font(.caption.weight(.bold))
                .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }

    private var saveControls: some View {
        VStack(spacing: 10) {
            if phase == .ready && dirty {
                Label("Unsaved changes", systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(warningInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("creator-profile.save-status")
            }
            if let message, message != "Public profile updated." {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(errorInk)
                        .accessibilityHidden(true)
                    Text(message).font(.footnote.weight(.semibold))
                        .foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(errorInk
                    .opacity(dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 13))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if let validationMessage {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(errorInk).accessibilityHidden(true)
                    Text(validationMessage).font(.footnote).foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(errorInk.opacity(dark ? 0.16 : 0.08),
                            in: RoundedRectangle(cornerRadius: 13))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if phase == .conflict {
                Button("Reload the latest profile") { Task { await reloadLatestProfile() } }
                    .buttonStyle(.bordered).tint(accent)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            if phase == .ready && !dirty {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(successInk)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .accessibilityElement(children: .combine)
            } else if phase != .conflict {
                Button {
                    Task { await submit() }
                } label: {
                    HStack(spacing: 9) {
                        if phase == .saving {
                            ProgressView().tint(.white).accessibilityHidden(true)
                        }
                        Text(phase == .saving ? "Saving…" : phase == .uncertain ? "Retry save" : "Save changes")
                    }
                    .font(.subheadline.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
                .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
                .disabled(!canSubmitProfile)
                .accessibilityLabel(phase == .saving ? "Saving profile" : phase == .uncertain ? "Retry save" : "Save changes")
                .accessibilityHint(saveButtonHint)
                .accessibilityIdentifier("creator-profile.save")
            }

            if profile != nil {
                NavigationLink {
                    PublishedProfileView(handle: savedFields.handle)
                } label: {
                    Label(dirty ? "Preview saved version" : "Preview public profile",
                          systemImage: "arrow.up.right.square")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(accent)
                        .background(
                            dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(borderColor, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .disabled(phase != .ready || savedFields.handle.isEmpty)
                .accessibilityHint("Shows the latest saved version; unsaved edits aren’t included")
            }
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { formDivider }
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your profile could not load", systemImage: "exclamationmark.circle.fill")
                .font(.headline).foregroundStyle(ink)
            Text(message ?? "Your saved profile is unchanged. Check your connection and retry.")
                .font(.body).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await retryProfileLoad() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 46)
                .accessibilityIdentifier("creator-profile.load-retry")
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(profileCardSurface(cornerRadius: 20))
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Creator profile unavailable", systemImage: "person.crop.circle.badge.questionmark")
                .font(.headline).foregroundStyle(ink)
            Text("No editable Creator profile is linked to this account.")
                .font(.body).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button("Back") { dismiss() }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(profileCardSurface(cornerRadius: 20))
    }

    private func avatarControls(required: Bool) -> some View {
        let photoActions = VStack(alignment: .leading, spacing: 7) {
            Text("Profile photo").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Button(fields.avatarPath == nil ? "Add a photo" : "Change photo") {
                mediaGeneration += 1
                fileImporterVisible = true
            }
            .frame(minHeight: 44)
            .buttonStyle(.bordered).tint(accent)
            .disabled(locked || pendingUpload != nil || mediaUploading)
            .accessibilityIdentifier("creator-profile.photo-picker")
            if !required, fields.avatarPath != nil {
                Button("Remove photo") {
                    mediaGeneration += 1
                    fields.avatarPath = nil
                    avatarURL = nil
                    uploadMessage = nil
                    clearSaveFeedback()
                }
                    .font(.caption.weight(.semibold)).frame(minHeight: 44)
                    .buttonStyle(.plain).foregroundStyle(accent)
                    .disabled(locked || pendingUpload != nil || mediaUploading)
            }
            Text("JPEG, PNG, WebP, HEIC or HEIF · under 5 MB · optional")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if mediaUploading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Uploading photo…").font(.caption).foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if let uploadMessage {
                Text(uploadMessage).font(.caption).foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("creator-profile.photo-status")
            }
            if let pendingUpload {
                if fields.avatarPath == pendingUpload.storagePath,
                   savedFields.avatarPath != pendingUpload.storagePath {
                    Text("Save changes to apply this photo.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button(savedFields.avatarPath == pendingUpload.storagePath
                           ? "Finish photo confirmation" : "Retry image upload") {
                        Task { await retryImageUpload() }
                    }
                        .font(.caption.weight(.semibold)).frame(minHeight: 44)
                        .buttonStyle(.bordered).tint(accent).disabled(locked || mediaUploading)
                        .accessibilityIdentifier("creator-profile.photo-retry")
                        .accessibilityHint("Continues the pending photo upload")
                }
            }
        }
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    avatarView(path: fields.avatarPath, url: avatarURL, fallback: "C")
                    photoActions
                }
            } else {
                HStack(alignment: .center, spacing: 15) {
                    avatarView(path: fields.avatarPath, url: avatarURL, fallback: "C")
                    photoActions
                }
            }
        }
        .padding(.vertical, 2)
    }

    @State private var uploadMessage: String?

    private func importImage(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first,
              let profileID, let actorUserID else { return }
        guard url.startAccessingSecurityScopedResource() else {
            uploadMessage = "Cosign couldn't open that image. Choose it again."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let sourceData = try Data(contentsOf: url)
            guard let encoding = ProfileEditorImageInputPolicy.encoding(for: sourceData) else {
                throw ProfileMediaError.invalidImage
            }
            let data: Data
            let contentType: String
            switch encoding {
            case .preserve(let imageContentType):
                guard UIImage(data: sourceData) != nil else {
                    throw ProfileMediaError.invalidImage
                }
                data = sourceData
                contentType = imageContentType
            case .convertToJPEG:
                guard let image = UIImage(data: sourceData) else {
                    throw ProfileMediaError.invalidImage
                }
                guard let jpegData = image.jpegData(compressionQuality: 0.85) else {
                    throw ProfileMediaError.invalidImage
                }
                data = jpegData
                contentType = "image/jpeg"
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: profileID, kind: .creator,
                contentType: contentType, byteCount: data.count
            )
            try ProfileMediaService.savePendingUpload(
                data: data, plan: plan, actorID: actorUserID, kind: .creator
            )
            pendingUpload = plan
            pendingUploadData = data
            await retryImageUpload()
        } catch ProfileMediaError.invalidImage {
            uploadMessage = "Choose an image under 5 MB."
        } catch {
            uploadMessage = "The image couldn’t be prepared for a safe retry. Try again."
        }
    }

    private func retryImageUpload() async {
        guard !mediaUploading, let plan = pendingUpload, let data = pendingUploadData,
              let profileID, let actorUserID else { return }
        mediaGeneration += 1
        let request = mediaGeneration
        let requestProfileID = profileID
        let requestActorID = actorUserID
        mediaUploading = true
        defer {
            if request == mediaGeneration { mediaUploading = false }
        }
        uploadMessage = nil
        do {
            let activeOwnerID = profileEditorActiveOwnerID()
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            guard activeOwnerID == requestActorID else {
                uploadMessage = "Sign in to the account that started this upload to continue."
                return
            }
            let path = try await ProfileMediaService.uploadAndRegister(
                data: data, plan: plan, expectedOwnerID: requestActorID
            )
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            let signedURL = try await ProfileMediaService.previewURL(
                storagePath: path, expectedOwnerID: requestActorID
            )
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            fields.avatarPath = path
            avatarURL = signedURL
            clearSaveFeedback()
            if savedFields.avatarPath == path {
                do {
                    try ProfileMediaService.clearPendingUpload(
                        plan: plan, actorID: requestActorID, kind: .creator
                    )
                } catch {
                    uploadMessage = "This photo is saved. Retry to finish confirming it."
                    return
                }
                pendingUpload = nil
                pendingUploadData = nil
            }
        } catch {
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            uploadMessage = "The image could not be confirmed. Retry the same upload."
        }
    }

    private func mediaResponseIsCurrent(
        generation: Int, profileID requestProfileID: UUID,
        actorID requestActorID: UUID, requestID: UUID? = nil
    ) -> Bool {
        let authenticatedActorID: UUID?
        do { authenticatedActorID = try CosignBackend.client.auth.currentSession?.user.id }
        catch { authenticatedActorID = nil }
        guard ProfileEditorRequestPolicy.actorMatches(
            requestActorID: requestActorID, currentActorID: authenticatedActorID
        ) else {
            discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")
            return false
        }
        return ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: generation,
            currentGeneration: mediaGeneration,
            requestProfileID: requestProfileID,
            currentProfileID: profileID,
            requestActorID: requestActorID,
            currentActorID: actorUserID,
            authenticatedActorID: authenticatedActorID,
            requestID: requestID,
            currentRequestID: pendingUpload?.requestID
        )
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
        .frame(width: 78, height: 78)
        .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(borderColor, lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel(path == nil ? "No profile photo selected" : "Current profile photo")
    }

    private func editorSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func editorField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            content()
                .font(.body)
                .textFieldStyle(.plain)
                .tint(accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .frame(minHeight: 48, alignment: .leading)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius))
                .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius)
                    .strokeBorder(borderColor, lineWidth: 1))
        }
    }

    private func choiceGrid(_ title: String, values: [String], selected: [String],
                            labels: [String: String] = [:], minimum: Int, maximum: Int,
                            toggleSelection: @escaping (String) -> Void) -> some View {
        // Keep two predictable columns so longer choices such as “Informative”
        // never get squeezed into a third column at phone or split-screen widths.
        // Accessibility text sizes use one column so labels remain comfortable.
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 8)]
            : Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
        return VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
            Text("Choose \(minimum)–\(maximum); \(selected.count) selected")
                .font(.footnote).foregroundStyle(muted)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let active = selected.contains(value)
                    let disabled = !ProfileEditorSelectionPolicy.allowsToggle(
                        value: value, in: selected, minimum: minimum, maximum: maximum, locked: locked
                    )
                    Button { toggleSelection(value) } label: {
                        HStack(spacing: 4) {
                            Text(labels[value] ?? value)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .minimumScaleFactor(0.82)
                                .allowsTightening(!dynamicTypeSize.isAccessibilitySize)
                                .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark").font(.caption.bold())
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(active ? CosignTheme.selectionAccent(isDark: dark) : ink)
                        .padding(.horizontal, 11).frame(
                            maxWidth: .infinity,
                            minHeight: dynamicTypeSize.isAccessibilitySize ? 56 : 46
                        )
                        .background(active ? CosignTheme.selectionSurface(isDark: dark) : canvas,
                                    in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            active ? CosignTheme.selectionAccent(isDark: dark) : borderColor,
                            lineWidth: 1
                        ))
                    }
                    .buttonStyle(ProfileChoiceChipButtonStyle(selected: active))
                    .disabled(disabled)
                    .accessibilityLabel("\(title): \(labels[value] ?? value)")
                    .accessibilityValue(active ? "Selected" : "Not selected")
                    .accessibilityHint(selectionHint(
                        isSelected: active, selectedCount: selected.count,
                        minimum: minimum, maximum: maximum
                    ))
                    .accessibilityAddTraits(active ? .isSelected : [])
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
            validationMessage = nil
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

    private func toggle(
        _ value: String, in keyPath: WritableKeyPath<CreatorProfileSave, [String]>,
        minimum: Int, maximum: Int
    ) {
        guard let values = ProfileEditorSelectionPolicy.toggled(
            value, in: fields[keyPath: keyPath], minimum: minimum, maximum: maximum
        ) else { return }
        fields[keyPath: keyPath] = values
        clearSaveFeedback()
    }

    private func selectionHint(isSelected: Bool, selectedCount: Int, minimum: Int, maximum: Int) -> String {
        if locked { return "Selection is temporarily unavailable." }
        if isSelected && selectedCount <= minimum { return "Keep at least \(minimum) selected." }
        if !isSelected && selectedCount >= maximum { return "Choose up to \(maximum)." }
        return "Double-tap to change this selection."
    }

    private func removeWorkExample(_ index: Int) {
        guard fields.workExampleURLs.count > 3 else { return }
        focusedField = nil
        fields.workExampleURLs.remove(at: index)
        clearSaveFeedback()
    }

    private func clearSaveFeedback() {
        message = nil
        validationMessage = nil
    }

    private var saveButtonHint: String {
        if mediaUploading { return "Wait for the profile photo upload to finish before saving." }
        if phase == .uncertain { return "Retries the same save request to confirm its result." }
        if phase == .saving { return "Your profile changes are being saved." }
        if dirty { return "Saves your profile changes." }
        return "All profile changes are saved."
    }

    private func mergedOptions(_ source: [String], selected: [String]) -> [String] {
        source + selected.filter { !source.contains($0) }
    }

    private var borderColor: Color { CosignTheme.controlBorder(isDark: dark) }

    private func profileCardSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                // Keep large profile content plates on an authored surface;
                // the floating workspace navigation owns the glass effect.
                shape.fill(surface)
                    .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.07)) }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(borderColor, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }

    @MainActor private func reloadLatestProfile() async {
        let draft = fields
        guard let actorUserID else {
            await load()
            return
        }
        let activeOwnerID = profileEditorActiveOwnerID()
        await load(preservingDraft: activeOwnerID == actorUserID ? draft : nil)
    }

    @MainActor private func retryProfileLoad() async {
        if profile != nil { await reloadLatestProfile() }
        else { await load() }
    }

    @MainActor private func load(preservingDraft: CreatorProfileSave? = nil) async {
        loadGeneration += 1
        let request = loadGeneration
        mediaGeneration += 1
        mediaUploading = false
        phase = .loading
        message = nil
        var requestActorID: UUID?
        do {
            guard let ownerID = profileEditorActiveOwnerID() else {
                throw ProfileEditorServiceError.unavailable
            }
            requestActorID = ownerID
            guard profileLoadResponseIsCurrent(request, actorID: ownerID) else { return }
            let resume = try await OnboardingResumeService.creator()
            guard profileLoadResponseIsCurrent(request, actorID: ownerID) else { return }
            guard case .ready(let id) = resume else {
                throw ProfileEditorServiceError.unavailable
            }
            let loaded = try await ProfileEditorService.loadCreator(
                profileID: id, expectedOwnerID: ownerID
            )
            guard profileLoadResponseIsCurrent(request, actorID: ownerID) else { return }
            let recoveredAttempt: PendingCreatorProfileSave?
            do {
                recoveredAttempt = try ProfileEditAttemptStore.loadCreator(
                    userID: ownerID, profileID: id
                )
            } catch {
                throw ProfileEditorServiceError.pendingSaveUnavailable
            }
            let recoveredMedia: ProfileMediaPendingUpload?
            do {
                recoveredMedia = try ProfileMediaService.loadPendingUpload(
                    profileID: id, actorID: ownerID, kind: .creator
                )
            } catch {
                throw ProfileEditorServiceError.pendingMediaUnavailable
            }
            profile = loaded
            profileID = id
            actorUserID = ownerID
            revision = loaded.profile_revision
            let serverFields = CreatorProfileSave(
                handle: loaded.handle, displayName: loaded.display_name,
                avatarPath: loaded.avatar_path, bio: loaded.bio,
                experience: loaded.experience, campaignTypes: loaded.campaign_types,
                niches: loaded.niches, creativeSignature: loaded.creative_signature,
                workExampleURLs: loaded.work_example_urls
            )
            savedFields = serverFields
            fields = preservingDraft ?? serverFields
            pendingUpload = nil
            pendingUploadData = nil
            uploadMessage = nil
            if let recoveredAttempt {
                pendingSave = recoveredAttempt
                fields = recoveredAttempt.values
                phase = .uncertain
                message = "A previous save is not confirmed. Retry to finish it."
            } else {
                pendingSave = nil
                phase = .ready
            }
            if let recoveredMedia {
                if loaded.avatar_path == recoveredMedia.plan.storagePath {
                    do {
                        try ProfileMediaService.clearPendingUpload(
                            plan: recoveredMedia.plan, actorID: ownerID, kind: .creator
                        )
                    } catch {
                        pendingUpload = recoveredMedia.plan
                        pendingUploadData = recoveredMedia.data
                        uploadMessage = "This photo is saved. Retry to finish confirming it."
                    }
                } else {
                    pendingUpload = recoveredMedia.plan
                    pendingUploadData = recoveredMedia.data
                    uploadMessage = "A previous photo upload needs confirmation. Retry it to continue."
                }
            }
            avatarURL = nil
            if let path = loaded.avatar_path {
                mediaGeneration += 1
                let previewRequest = mediaGeneration
                let previewURL = try? await ProfileMediaService.previewURL(
                    storagePath: path, expectedOwnerID: ownerID
                )
                guard profileLoadResponseIsCurrent(request, actorID: ownerID),
                      mediaResponseIsCurrent(
                        generation: previewRequest, profileID: id, actorID: ownerID
                      ), fields.avatarPath == path else { return }
                avatarURL = previewURL
            }
        } catch ProfileEditorServiceError.unavailable {
            guard profileLoadResponseIsCurrent(request, actorID: requestActorID) else { return }
            phase = .unavailable
        } catch ProfileEditorServiceError.pendingSaveUnavailable {
            guard profileLoadResponseIsCurrent(request, actorID: requestActorID) else { return }
            phase = .failed
            message = "A previous profile save couldn’t be checked. Retry before editing."
        } catch ProfileEditorServiceError.pendingMediaUnavailable {
            guard profileLoadResponseIsCurrent(request, actorID: requestActorID) else { return }
            phase = .failed
            message = "A previous photo upload couldn’t be checked. Retry before editing."
        } catch {
            guard profileLoadResponseIsCurrent(request, actorID: requestActorID) else { return }
            phase = .failed
            message = "Your saved profile is unchanged. Check your connection and retry."
        }
    }

    @MainActor private func profileLoadResponseIsCurrent(
        _ request: Int, actorID requestActorID: UUID? = nil
    ) -> Bool {
        guard request == loadGeneration, !Task.isCancelled else { return false }
        guard let requestActorID else { return true }
        let currentActorID: UUID?
        do { currentActorID = try CosignBackend.client.auth.currentSession?.user.id }
        catch { currentActorID = nil }
        guard ProfileEditorRequestPolicy.actorMatches(
            requestActorID: requestActorID, currentActorID: currentActorID
        ) else {
            discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")
            return false
        }
        return request == loadGeneration && !Task.isCancelled
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextActorID = session?.user.id
            guard nextActorID != actorUserID else { continue }

            discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")
            if nextActorID != nil { await load() }
        }
    }

    @MainActor private func profileSaveResponseIsCurrent(
        profileID requestProfileID: UUID, actorID requestActorID: UUID
    ) -> Bool {
        let currentActorID: UUID?
        do { currentActorID = try CosignBackend.client.auth.currentSession?.user.id }
        catch { currentActorID = nil }
        let matches = ProfileEditorRequestPolicy.saveMatchesCurrentContext(
            requestProfileID: requestProfileID, currentProfileID: profileID,
            requestActorID: requestActorID, currentActorID: currentActorID
        ) && actorUserID == requestActorID
        guard matches else {
            discardStaleProfileContext("Your sign-in or profile changed. Reload before continuing.")
            return false
        }
        return true
    }

    @MainActor private func discardStaleProfileContext(_ reason: String) {
        loadGeneration += 1
        mediaGeneration += 1
        profile = nil
        profileID = nil
        actorUserID = nil
        pendingSave = nil
        saveInFlightRequestID = nil
        pendingUpload = nil
        pendingUploadData = nil
        avatarURL = nil
        uploadMessage = nil
        phase = .failed
        message = reason
    }

    @MainActor private func submit() async {
        guard canSubmitProfile else { return }
        if phase == .uncertain, let pendingSave {
            guard let reservedRequestID = ProfileEditorSavePolicy.reserveRequestID(
                activeRequestID: saveInFlightRequestID,
                requestedRequestID: pendingSave.requestID
            ) else { return }
            saveInFlightRequestID = reservedRequestID
            focusedField = nil
            await performSave(pendingSave)
            return
        }
        guard phase == .ready, profileID != nil else { return }
        clearSaveFeedback()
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
        focusedField = nil
        let attempt = PendingCreatorProfileSave(revision: revision, requestID: UUID(), values: normalized)
        guard let actorUserID, let profileID else { return }
        guard let reservedRequestID = ProfileEditorSavePolicy.reserveRequestID(
            activeRequestID: saveInFlightRequestID,
            requestedRequestID: attempt.requestID
        ) else { return }
        saveInFlightRequestID = reservedRequestID
        do {
            try ProfileEditAttemptStore.saveCreator(attempt, userID: actorUserID, profileID: profileID)
        } catch {
            if ProfileEditorSavePolicy.ownsRequest(
                activeRequestID: saveInFlightRequestID, requestID: attempt.requestID
            ) {
                saveInFlightRequestID = nil
            }
            message = "Couldn’t prepare this save safely. Retry when device storage is available."
            return
        }
        pendingSave = attempt
        await performSave(attempt)
    }

    @MainActor private func performSave(_ attempt: PendingCreatorProfileSave) async {
        guard ProfileEditorSavePolicy.ownsRequest(
            activeRequestID: saveInFlightRequestID, requestID: attempt.requestID
        ) else { return }
        defer {
            if ProfileEditorSavePolicy.ownsRequest(
                activeRequestID: saveInFlightRequestID, requestID: attempt.requestID
            ) {
                saveInFlightRequestID = nil
            }
        }
        guard let profileID, let actorUserID else {
            phase = .failed
            message = "This profile is unavailable to this account."
            return
        }
        phase = .saving
        message = nil
        do {
            guard profileEditorActiveOwnerID() == actorUserID else {
                discardStaleProfileContext("Sign in to the account that started this save to continue.")
                return
            }
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            let next = try await ProfileEditorService.saveCreator(
                profileID: profileID, attempt: attempt, expectedOwnerID: actorUserID
            )
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            revision = next
            fields = attempt.values
            savedFields = attempt.values
            do {
                try ProfileEditAttemptStore.clearCreator(
                    attempt, userID: actorUserID, profileID: profileID
                )
            } catch {
                pendingSave = attempt
                phase = .uncertain
                message = "Your profile was saved. Retry once to finish confirming it."
                return
            }
            Task {
                await ProductAnalyticsService.record(
                    .profileSaved,
                    at: .creatorDesk,
                    eventID: attempt.requestID,
                    expectedActorID: actorUserID
                )
            }
            if let plan = pendingUpload,
               let avatarPath = attempt.values.avatarPath,
               avatarPath == plan.storagePath {
                do {
                    try ProfileMediaService.clearPendingUpload(
                        plan: plan, actorID: actorUserID, kind: .creator
                    )
                    pendingUpload = nil
                    pendingUploadData = nil
                    uploadMessage = nil
                } catch {
                    uploadMessage = "Your photo is saved. Retry once to finish confirming it."
                }
            }
            pendingSave = nil
            phase = .ready
            message = "Public profile updated."
        } catch let error as PostgrestError {
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            resolve(error, attempt: attempt, actorID: actorUserID, profileID: profileID)
        } catch {
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t confirm the save. Retry the same changes."
        }
    }

    @MainActor private func resolve(
        _ error: PostgrestError, attempt: PendingCreatorProfileSave,
        actorID: UUID, profileID: UUID
    ) {
        guard let code = error.code, ["40001", "42501", "23505", "22023"].contains(code) else {
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t confirm the save. Retry the same changes."
            return
        }
        do {
            try ProfileEditAttemptStore.clearCreator(
                attempt, userID: actorID, profileID: profileID
            )
        } catch {
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t finish confirming the save. Retry the same changes."
            return
        }
        if code == "40001" {
            phase = .conflict
            pendingSave = nil
            message = "Profile changed elsewhere. Reload before saving."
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
            message = PublicProfileTextRejection(postgresCode: code, message: error.message)?.localizedDescription
                ?? "The server could not save these details. Check the handle, required fields and links."
        } else {
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t confirm the save. Retry the same changes."
        }
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance { case .light: .light; case .dark: .dark; case .system: nil }
    }
}

struct BrandProfileEditorView: View {
    let workspaceID: UUID
    let brandProfileID: UUID
    @State private var appearance: CosignAppearance
    @State private var activeWorkspaceID: UUID?
    let onAppearanceChanged: (CosignAppearance) -> Void
    let onSignOutRequested: () -> Void

    init(workspaceID: UUID, brandProfileID: UUID, appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in },
         onSignOutRequested: @escaping () -> Void = {}) {
        self.workspaceID = workspaceID
        self.brandProfileID = brandProfileID
        _appearance = State(initialValue: appearance)
        _activeWorkspaceID = State(initialValue: workspaceID)
        self.onAppearanceChanged = onAppearanceChanged
        self.onSignOutRequested = onSignOutRequested
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @FocusState private var focusedField: BrandProfileEditorField?
    @State private var profile: BrandEditableProfile?
    @State private var profileID: UUID?
    @State private var actorUserID: UUID?
    @State private var loadGeneration = 0
    @State private var mediaGeneration = 0
    @State private var mediaUploading = false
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
    @State private var saveInFlightRequestID: UUID?
    @State private var pendingUpload: ProfileMediaUploadPlan?
    @State private var pendingUploadData: Data?
    @State private var fileImporterVisible = false
    @State private var phase: ProfileEditorPhase = .loading
    @State private var message: String?
    @State private var validationMessage: String?
    @State private var uploadMessage: String?
    @State private var billingScope: BrandBillingScope?
    @State private var settingsExpanded = false

    private let campaignOptions = ["tiktok_shop", "ugc", "meta_ads"]
    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var warningInk: Color { dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var locked: Bool { [.loading, .saving, .uncertain, .conflict, .unavailable, .failed].contains(phase) }
    private var dirty: Bool { fields != savedFields }
    private var canSubmitProfile: Bool {
        workspaceID == activeWorkspaceID && profileID == brandProfileID &&
            ProfileEditorSavePolicy.canSubmit(
            isReady: phase == .ready,
            hasPendingRetry: phase == .uncertain && pendingSave != nil,
            isUploadingMedia: mediaUploading,
            hasInFlightRequest: saveInFlightRequestID != nil
        )
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editorHeader
                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(
                            title: "Brand profile",
                            detail: nil,
                            isDark: dark
                        )
                        .padding(.vertical, 2)
                    }
                    if phase == .loading {
                        ProgressView("Loading your profile…")
                            .frame(maxWidth: .infinity, minHeight: 130)
                            .tint(accent)
                    } else if phase == .unavailable { unavailablePanel }
                    else if phase == .failed { failurePanel }
                    else {
                        profileForm
                    }
                    moreSection
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 18)
                // The Brand workspace keeps its dock on screen while this
                // route is pushed. Leave enough scrollable tail for the last
                // settings rows to move clear of that dock.
                .padding(.bottom, workspaceHeaderIsPresented ? 110 : 34)
            }
            .accessibilityIdentifier("brand-profile.scroll-view")
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .onChange(of: workspaceID) { _, nextWorkspaceID in
            activeWorkspaceID = nextWorkspaceID
            billingScope = nil
            loadGeneration += 1
            mediaGeneration += 1
            mediaUploading = false
            phase = .loading
            message = nil
            validationMessage = nil
        }
        .fileImporter(isPresented: $fileImporterVisible,
                      allowedContentTypes: [.jpeg, .png, .webP], allowsMultipleSelection: false) { result in
            Task { await importImage(result) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
                    .accessibilityIdentifier("brand-profile.keyboard-done")
            }
        }
        .task(id: workspaceID) { await load() }
        .task { await watchAuthChanges() }
    }

    private var editorHeader: some View {
        HStack {
            Button { dismiss() } label: {
                Label("Back to Desk", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .buttonStyle(.plain).foregroundStyle(accent)
            Spacer()
        }
    }

    private var identitySection: some View {
        editorSection("Company identity") {
            avatarControls
            editorField("Company name") {
                TextField(
                    "Company name",
                    text: binding(\.displayName),
                    axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
                )
                    .textContentType(.organizationName).disabled(locked)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...4 : 1...1)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                    .focused($focusedField, equals: .displayName)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .handle }
                    .accessibilityLabel("Company name")
            }
            editorField("Handle") {
                HStack(spacing: 5) {
                    Text("@").foregroundStyle(muted)
                    TextField("Handle", text: binding(\.handle))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(locked)
                        .focused($focusedField, equals: .handle)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .website }
                        .accessibilityLabel("Handle")
                }
            }
            workEmailSummary
            editorField("Website (optional)") {
                HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 8) {
                    TextField(
                        "https://",
                        text: optionalStringBinding(\.website),
                        axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
                    )
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(locked)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...6 : 1...1)
                        .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                        .focused($focusedField, equals: .website)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .yearsInBusiness }
                        .accessibilityLabel("Website")
                    if !(fields.website ?? "").isEmpty {
                        Button {
                            clearOptionalBrandString(\.website)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(muted)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear website")
                        .accessibilityIdentifier("brand-profile.website-clear")
                        .disabled(locked)
                    }
                }
            }
        }
    }

    private var businessSection: some View {
        editorSection("Business details") {
            editorField("Years in business") {
                TextField("Years in business", value: binding(\.yearsInBusiness), format: .number)
                    .keyboardType(.numberPad).disabled(locked)
                    .focused($focusedField, equals: .yearsInBusiness)
                    .accessibilityLabel("Years in business")
            }
            editorField("Industry or focus") {
                TextField("Industry or focus", text: binding(\.industry)).disabled(locked)
                    .focused($focusedField, equals: .industry)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .about }
                    .accessibilityLabel("Industry or focus")
            }
            editorField("About the brand (optional)") {
                TextField("Tell creators about the brand", text: optionalStringBinding(\.about), axis: .vertical)
                    .lineLimit(3...7).disabled(locked)
                    .focused($focusedField, equals: .about)
                    .accessibilityLabel("About the brand")
            }
            editorField("Partnership goal (optional)") {
                TextField("What do you want to achieve?", text: optionalStringBinding(\.partnershipGoal), axis: .vertical)
                    .lineLimit(3...6).disabled(locked)
                    .focused($focusedField, equals: .partnershipGoal)
                    .accessibilityLabel("Partnership goal")
            }
            choiceGrid("Campaign types", values: campaignOptions, selected: fields.campaignTypes,
                       labels: ["tiktok_shop": "TikTok Shop", "ugc": "UGC", "meta_ads": "Meta Ads"],
                       minimum: 1, maximum: 3) { toggleCampaign($0) }
        }
    }

    private var workEmailSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Work email")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(profile?.contact_email ?? "No work email on file")
                .font(.body).foregroundStyle(ink).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Label(profile?.work_email_verified == true ? "Verified" : "Needs verification",
                  systemImage: profile?.work_email_verified == true ? "checkmark.seal.fill" : "exclamationmark.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(profile?.work_email_verified == true ? successInk : warningInk)
            Text("Read-only · private to this workspace")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("brand-profile.work-email-status")
    }

    private var profileForm: some View {
        VStack(alignment: .leading, spacing: 17) {
            identitySection
            formDivider
            businessSection
            saveControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var formDivider: some View {
        Rectangle()
            .fill(borderColor.opacity(dark ? 0.72 : 0.62))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var moreSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                settingsExpanded.toggle()
            } label: {
                HStack(spacing: 11) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workspace settings")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text("Team access, preferences, and account")
                            .font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: settingsExpanded ? "chevron.down" : "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("brand-profile.workspace-settings")
            .accessibilityLabel("Workspace settings")
            .accessibilityValue(settingsExpanded ? "Expanded" : "Collapsed")

            if settingsExpanded { settingsRows }
        }
        .tint(accent)
        .padding(15)
        .background(profileCardSurface(cornerRadius: 20))
    }

    private var settingsRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                BrandTeamMembersView(workspaceID: workspaceID, appearance: appearance)
            } label: {
                settingsRow("Team members", symbol: "person.2", isExternal: false)
            }
            .buttonStyle(.plain).foregroundStyle(ink)
            .accessibilityIdentifier("brand-profile.team-members")
            .accessibilityHint("Check your access to this Brand workspace.")
            Link(destination: CosignSupportLinks.discordInviteURL) {
                settingsRow("Cosign on Discord", symbol: "bubble.left.and.bubble.right", isExternal: true)
            }
            .accessibilityHint("Opens Discord")
            NavigationLink {
                SupportTicketsView(
                    appearance: appearance,
                    mode: SupportTicketsAvailability.ready ? .bugReport : .contact
                )
            } label: {
                settingsRow(
                    SupportTicketsAvailability.ready ? "Report an issue" : "Contact support",
                    symbol: SupportTicketsAvailability.ready ? "ladybug" : "questionmark.circle",
                    isExternal: false
                )
            }
            .accessibilityHint(
                SupportTicketsAvailability.ready
                    ? "Send a private report to Cosign"
                    : "View Cosign’s in-app support status"
            )
            if BrandBillingAvailability.verificationStatusReady, let actorUserID {
                let surface = BrandBillingAvailability.billingSurface ?? .verificationStatus
                Button {
                    guard profileEditorActiveOwnerID() == actorUserID else { return }
                    billingScope = BrandBillingScope(workspaceID: workspaceID, ownerID: actorUserID)
                } label: {
                    settingsRow(
                        surface == .billingPreview ? "Billing and plan" : surface.title,
                        symbol: surface == .verificationStatus ? "checkmark.shield" : "creditcard", isExternal: false
                    )
                }
                .buttonStyle(.plain).foregroundStyle(ink)
                .accessibilityIdentifier("brand-profile.business-verification")
                .sheet(item: $billingScope) { scope in
                    if scope.workspaceID == workspaceID, scope.ownerID == actorUserID {
                        BrandBillingView(
                            workspaceID: scope.workspaceID, expectedOwnerID: scope.ownerID,
                            surface: surface
                        )
                    }
                }
            }
            if CosignBackend.notificationPreferencesEnabled {
                NavigationLink {
                    NotificationPreferencesView(role: .brand)
                } label: {
                    settingsRow("Notifications", symbol: "bell.badge", isExternal: false)
                }
                .buttonStyle(.plain).foregroundStyle(ink)
                .accessibilityIdentifier("brand-profile.notification-settings")
                .accessibilityHint("Manage Brand notification preferences.")
            }
            NavigationLink {
                AppearanceSettingsView(onApplied: { value in
                    appearance = value
                    onAppearanceChanged(value)
                })
            } label: {
                settingsRow("Appearance", symbol: "circle.lefthalf.filled", isExternal: false)
            }
            .buttonStyle(.plain).foregroundStyle(ink)
            NavigationLink {
                ProductAnalyticsSettingsView()
            } label: {
                settingsRow("Usage analytics", symbol: "chart.bar.xaxis", isExternal: false)
            }
            .buttonStyle(.plain).foregroundStyle(ink)
            NavigationLink {
                AccountLifecycleView(appearance: appearance, onSignOutRequested: onSignOutRequested)
            } label: {
                settingsRow("Account & data", symbol: "lock.shield", isExternal: false)
            }
            .buttonStyle(.plain).foregroundStyle(ink)
            .accessibilityIdentifier("brand-profile.account-data")
            .accessibilityHint("Manage account access, request a data export, or request account deletion.")
        }
        .padding(.top, 7)
    }

    private func settingsRow(_ title: String, symbol: String, isExternal: Bool = true) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Image(systemName: isExternal ? "arrow.up.right" : "chevron.right")
                .font(.caption.weight(.bold)).accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }

    private var avatarControls: some View {
        let photoActions = VStack(alignment: .leading, spacing: 7) {
            Text("Company logo").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Button(fields.avatarPath.isEmpty ? "Add a logo" : "Change logo") {
                mediaGeneration += 1
                fileImporterVisible = true
            }
            .frame(minHeight: 44).buttonStyle(.bordered).tint(accent)
            .disabled(locked || pendingUpload != nil || mediaUploading)
            .accessibilityIdentifier("brand-profile.logo-picker")
            Text("JPEG, PNG or WebP · under 5 MB · required")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if mediaUploading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Uploading logo…").font(.caption).foregroundStyle(muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if let uploadMessage {
                Text(uploadMessage).font(.caption).foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("brand-profile.logo-status")
            }
            if let pendingUpload {
                if fields.avatarPath == pendingUpload.storagePath,
                   savedFields.avatarPath != pendingUpload.storagePath {
                    Text("Save changes to apply this logo.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button(savedFields.avatarPath == pendingUpload.storagePath
                           ? "Finish logo confirmation" : "Retry logo upload") {
                        Task { await retryImageUpload() }
                    }
                    .font(.caption.weight(.semibold)).frame(minHeight: 44)
                    .buttonStyle(.bordered).tint(accent).disabled(locked || mediaUploading)
                    .accessibilityIdentifier("brand-profile.logo-retry")
                    .accessibilityHint("Continues the pending logo upload")
                }
            }
        }
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    avatarView(path: fields.avatarPath, url: avatarURL)
                    photoActions
                }
            } else {
                HStack(spacing: 15) {
                    avatarView(path: fields.avatarPath, url: avatarURL)
                    photoActions
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var saveControls: some View {
        VStack(spacing: 10) {
            if phase == .ready && dirty {
                Label("Unsaved changes", systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(warningInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("brand-profile.save-status")
            }
            if let message, message != "Public profile updated." {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(errorInk)
                        .accessibilityHidden(true)
                    Text(message).font(.footnote.weight(.semibold))
                        .foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(errorInk.opacity(dark ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if let validationMessage {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(errorInk)
                        .accessibilityHidden(true)
                    Text(validationMessage).font(.footnote).foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(errorInk.opacity(dark ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
            }
            if phase == .conflict {
                Button("Reload the latest profile") { Task { await reloadLatestProfile() } }
                    .buttonStyle(.bordered).tint(accent).frame(maxWidth: .infinity, minHeight: 46)
            }
            if phase == .ready && !dirty {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(successInk)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .accessibilityElement(children: .combine)
            } else if phase != .conflict {
                Button {
                    Task { await submit() }
                } label: {
                    HStack(spacing: 9) {
                        if phase == .saving {
                            ProgressView().tint(.white).accessibilityHidden(true)
                        }
                        Text(phase == .saving ? "Saving…" : phase == .uncertain ? "Retry save" : "Save changes")
                    }
                    .font(.subheadline.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
                .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
                .disabled(!canSubmitProfile)
                .accessibilityLabel(phase == .saving ? "Saving profile" : phase == .uncertain ? "Retry save" : "Save changes")
                .accessibilityHint(saveButtonHint)
                .accessibilityIdentifier("brand-profile.save")
            }

            if profile != nil {
                NavigationLink {
                    PublishedProfileView(handle: savedFields.handle)
                } label: {
                    Label(dirty ? "Preview saved version" : "Preview public profile",
                          systemImage: "arrow.up.right.square")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered).tint(accent)
                .disabled(phase != .ready || savedFields.handle.isEmpty)
                .accessibilityHint("Shows the latest saved version; unsaved edits aren’t included")
            }
        }
        .padding(.top, 14)
        .overlay(alignment: .top) { formDivider }
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your profile could not load", systemImage: "exclamationmark.circle.fill")
                .font(.headline).foregroundStyle(ink)
            Text(message ?? "Your saved profile is unchanged. Check your connection and retry.")
                .font(.body).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await retryProfileLoad() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(maxWidth: .infinity, minHeight: 46)
                .accessibilityIdentifier("brand-profile.load-retry")
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(profileCardSurface(cornerRadius: 20))
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Brand profile unavailable", systemImage: "building.2.crop.circle")
                .font(.headline).foregroundStyle(ink)
            Text("This workspace has no editable Brand profile.")
                .font(.body).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button("Back to Desk") { dismiss() }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(maxWidth: .infinity, minHeight: 46)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(profileCardSurface(cornerRadius: 20))
    }

    private func avatarView(path: String, url: URL?) -> some View {
        Group {
            if !path.isEmpty, let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { Text(fields.displayName.first.map(String.init) ?? "B").font(.title.bold()).foregroundStyle(accent) }
                }
            } else {
                Text(fields.displayName.first.map(String.init) ?? "B")
                    .font(.title.bold()).foregroundStyle(accent)
            }
        }
        .frame(width: 78, height: 78)
        .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(borderColor, lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel(path.isEmpty ? "No brand logo selected" : "Current brand logo")
    }

    private func editorSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func editorField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            content()
                .font(.body).textFieldStyle(.plain).tint(accent)
                .padding(.horizontal, 12).padding(.vertical, 11)
                .frame(minHeight: 48, alignment: .leading)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: CosignTheme.fieldRadius))
                .overlay(RoundedRectangle(cornerRadius: CosignTheme.fieldRadius)
                    .strokeBorder(borderColor, lineWidth: 1))
        }
    }

    private func choiceGrid(_ title: String, values: [String], selected: [String],
                            labels: [String: String], minimum: Int, maximum: Int,
                            toggleSelection: @escaping (String) -> Void) -> some View {
        // Match the Creator editor: a fixed two-column layout prevents longer
        // campaign-type labels from being squeezed into narrow adaptive chips.
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 8)]
            : Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
        return VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
            Text("Choose \(minimum)–\(maximum); \(selected.count) selected")
                .font(.footnote).foregroundStyle(muted)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let active = selected.contains(value)
                    Button { toggleSelection(value) } label: {
                        HStack(spacing: 4) {
                            Text(labels[value] ?? value)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .allowsTightening(true)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark").font(.caption.bold())
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(active ? CosignTheme.selectionAccent(isDark: dark) : ink)
                        .padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 46)
                        .background(active ? CosignTheme.selectionSurface(isDark: dark) : canvas, in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            active ? CosignTheme.selectionAccent(isDark: dark) : borderColor,
                            lineWidth: 1
                        ))
                    }
                    .buttonStyle(ProfileChoiceChipButtonStyle(selected: active))
                    .disabled(!ProfileEditorSelectionPolicy.allowsToggle(
                        value: value, in: selected, minimum: minimum, maximum: maximum, locked: locked
                    ))
                    .accessibilityLabel("\(title): \(labels[value] ?? value)")
                    .accessibilityValue(active ? "Selected" : "Not selected")
                    .accessibilityHint(selectionHint(
                        isSelected: active, selectedCount: selected.count,
                        minimum: minimum, maximum: maximum
                    ))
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
            validationMessage = nil
            message = nil
        })
    }

    private func clearOptionalBrandString(_ keyPath: WritableKeyPath<BrandProfileSave, String?>) {
        fields[keyPath: keyPath] = nil
        validationMessage = nil
        message = nil
    }

    private func toggleCampaign(_ value: String) {
        guard let values = ProfileEditorSelectionPolicy.toggled(
            value, in: fields.campaignTypes, minimum: 1, maximum: 3
        ) else { return }
        fields.campaignTypes = values
        clearSaveFeedback()
    }

    private func selectionHint(isSelected: Bool, selectedCount: Int, minimum: Int, maximum: Int) -> String {
        if locked { return "Selection is temporarily unavailable." }
        if isSelected && selectedCount <= minimum { return "Keep at least \(minimum) selected." }
        if !isSelected && selectedCount >= maximum { return "Choose up to \(maximum)." }
        return "Double-tap to change this selection."
    }

    private func clearSaveFeedback() {
        message = nil
        validationMessage = nil
    }

    private var saveButtonHint: String {
        if mediaUploading { return "Wait for the logo upload to finish before saving." }
        if phase == .uncertain { return "Retries the same save request to confirm its result." }
        if phase == .saving { return "Your profile changes are being saved." }
        if dirty { return "Saves your profile changes." }
        return "All profile changes are saved."
    }

    private var borderColor: Color { CosignTheme.controlBorder(isDark: dark) }

    private func profileCardSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                // Use the same stable plate treatment for Creator and Brand
                // profile editors instead of a gray-prone material layer.
                shape.fill(surface)
                    .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.07)) }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(borderColor, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }

    @MainActor private func reloadLatestProfile() async {
        let draft = fields
        guard let actorUserID else {
            await load()
            return
        }
        let activeOwnerID = profileEditorActiveOwnerID()
        await load(preservingDraft: activeOwnerID == actorUserID ? draft : nil)
    }

    @MainActor private func retryProfileLoad() async {
        if profile != nil { await reloadLatestProfile() }
        else { await load() }
    }

    @MainActor private func load(preservingDraft: BrandProfileSave? = nil) async {
        loadGeneration += 1
        let request = loadGeneration
        let requestWorkspaceID = workspaceID
        mediaGeneration += 1
        mediaUploading = false
        phase = .loading
        message = nil
        var requestActorID: UUID?
        do {
            guard let ownerID = profileEditorActiveOwnerID() else {
                throw ProfileEditorServiceError.unavailable
            }
            requestActorID = ownerID
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: ownerID
            ) else { return }
            let resume = try await OnboardingResumeService.brand(
                selectedWorkspaceID: workspaceID
            )
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: ownerID
            ) else { return }
            guard case .ready(let resolvedWorkspaceID, let resolvedProfileID, _) = resume,
                  resolvedWorkspaceID == workspaceID,
                  resolvedProfileID == brandProfileID else {
                throw ProfileEditorServiceError.unavailable
            }
            let loaded = try await ProfileEditorService.loadBrand(
                profileID: brandProfileID, expectedOwnerID: ownerID
            )
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: ownerID
            ) else { return }
            let recoveredAttempt: PendingBrandProfileSave?
            do {
                recoveredAttempt = try ProfileEditAttemptStore.loadBrand(
                    userID: ownerID, profileID: brandProfileID
                )
            } catch {
                throw ProfileEditorServiceError.pendingSaveUnavailable
            }
            let recoveredMedia: ProfileMediaPendingUpload?
            do {
                recoveredMedia = try ProfileMediaService.loadPendingUpload(
                    profileID: brandProfileID, actorID: ownerID, kind: .brand
                )
            } catch {
                throw ProfileEditorServiceError.pendingMediaUnavailable
            }
            profile = loaded
            profileID = brandProfileID
            actorUserID = ownerID
            revision = loaded.profile_revision
            let serverFields = BrandProfileSave(
                handle: loaded.handle, displayName: loaded.display_name,
                avatarPath: loaded.avatar_path, website: loaded.website,
                yearsInBusiness: loaded.years_in_business, industry: loaded.industry,
                about: loaded.about, campaignTypes: loaded.campaign_types,
                partnershipGoal: loaded.partnership_goal
            )
            savedFields = serverFields
            fields = preservingDraft ?? serverFields
            pendingUpload = nil
            pendingUploadData = nil
            uploadMessage = nil
            if let recoveredAttempt {
                pendingSave = recoveredAttempt
                fields = recoveredAttempt.values
                phase = .uncertain
                message = "A previous save is not confirmed. Retry to finish it."
            } else {
                pendingSave = nil
                phase = .ready
            }
            if let recoveredMedia {
                if loaded.avatar_path == recoveredMedia.plan.storagePath {
                    do {
                        try ProfileMediaService.clearPendingUpload(
                            plan: recoveredMedia.plan, actorID: ownerID, kind: .brand
                        )
                    } catch {
                        pendingUpload = recoveredMedia.plan
                        pendingUploadData = recoveredMedia.data
                        uploadMessage = "This logo is saved. Retry to finish confirming it."
                    }
                } else {
                    pendingUpload = recoveredMedia.plan
                    pendingUploadData = recoveredMedia.data
                    uploadMessage = "A previous logo upload needs confirmation. Retry it to continue."
                }
            }
            avatarURL = nil
            if !loaded.avatar_path.isEmpty {
                let path = loaded.avatar_path
                mediaGeneration += 1
                let previewRequest = mediaGeneration
                let previewURL = try? await ProfileMediaService.previewURL(
                    storagePath: path, expectedOwnerID: ownerID
                )
                guard brandWorkspaceLoadResponseIsCurrent(
                          request, workspaceID: requestWorkspaceID, actorID: ownerID
                      ),
                      mediaResponseIsCurrent(
                        generation: previewRequest, profileID: brandProfileID, actorID: ownerID
                      ), fields.avatarPath == path else { return }
                avatarURL = previewURL
            }
        } catch ProfileEditorServiceError.unavailable {
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: requestActorID
            ) else { return }
            phase = .unavailable
        } catch ProfileEditorServiceError.pendingSaveUnavailable {
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: requestActorID
            ) else { return }
            phase = .failed
            message = "A previous profile save couldn’t be checked. Retry before editing."
        } catch ProfileEditorServiceError.pendingMediaUnavailable {
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: requestActorID
            ) else { return }
            phase = .failed
            message = "A previous logo upload couldn’t be checked. Retry before editing."
        } catch {
            guard brandWorkspaceLoadResponseIsCurrent(
                request, workspaceID: requestWorkspaceID, actorID: requestActorID
            ) else { return }
            phase = .failed
            message = "Your saved profile is unchanged. Check your connection and retry."
        }
    }

    @MainActor private func brandWorkspaceLoadResponseIsCurrent(
        _ request: Int, workspaceID requestWorkspaceID: UUID, actorID: UUID? = nil
    ) -> Bool {
        guard request == loadGeneration, !Task.isCancelled,
              ProfileEditorRequestPolicy.workspaceMatches(
                  requestWorkspaceID: requestWorkspaceID,
                  currentWorkspaceID: workspaceID,
                  activeWorkspaceID: activeWorkspaceID
              ) else { return false }
        return profileLoadResponseIsCurrent(request, actorID: actorID)
    }

    @MainActor private func profileLoadResponseIsCurrent(
        _ request: Int, actorID requestActorID: UUID? = nil
    ) -> Bool {
        guard request == loadGeneration, !Task.isCancelled else { return false }
        guard let requestActorID else { return true }
        let currentActorID: UUID?
        do { currentActorID = try CosignBackend.client.auth.currentSession?.user.id }
        catch { currentActorID = nil }
        guard ProfileEditorRequestPolicy.actorMatches(
            requestActorID: requestActorID, currentActorID: currentActorID
        ) else {
            discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")
            return false
        }
        return request == loadGeneration && !Task.isCancelled
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextActorID = session?.user.id
            guard ProfileEditorAuthContextPolicy.shouldReset(
                isInitialSession: event == .initialSession,
                previousActorID: actorUserID,
                nextActorID: nextActorID
            ) else { continue }

            discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")
            if nextActorID != nil { await load() }
        }
    }

    @MainActor private func profileSaveResponseIsCurrent(
        profileID requestProfileID: UUID, actorID requestActorID: UUID
    ) -> Bool {
        guard ProfileEditorRequestPolicy.workspaceMatches(
            requestWorkspaceID: workspaceID,
            currentWorkspaceID: workspaceID,
            activeWorkspaceID: activeWorkspaceID
        ), requestProfileID == profileID else { return false }
        let currentActorID: UUID?
        do { currentActorID = try CosignBackend.client.auth.currentSession?.user.id }
        catch { currentActorID = nil }
        let matches = ProfileEditorRequestPolicy.saveMatchesCurrentContext(
            requestProfileID: requestProfileID, currentProfileID: profileID,
            requestActorID: requestActorID, currentActorID: currentActorID
        ) && actorUserID == requestActorID
        guard matches else {
            discardStaleProfileContext("Your sign-in or profile changed. Reload before continuing.")
            return false
        }
        return true
    }

    @MainActor private func discardStaleProfileContext(_ reason: String) {
        loadGeneration += 1
        mediaGeneration += 1
        profile = nil
        profileID = nil
        actorUserID = nil
        billingScope = nil
        pendingSave = nil
        saveInFlightRequestID = nil
        pendingUpload = nil
        pendingUploadData = nil
        avatarURL = nil
        uploadMessage = nil
        phase = .failed
        message = reason
    }

    @MainActor private func submit() async {
        guard canSubmitProfile else { return }
        if phase == .uncertain, let pendingSave {
            guard let reservedRequestID = ProfileEditorSavePolicy.reserveRequestID(
                activeRequestID: saveInFlightRequestID,
                requestedRequestID: pendingSave.requestID
            ) else { return }
            saveInFlightRequestID = reservedRequestID
            focusedField = nil
            await performSave(pendingSave)
            return
        }
        guard phase == .ready, profileID != nil else { return }
        clearSaveFeedback()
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
        focusedField = nil
        let attempt = PendingBrandProfileSave(revision: revision, requestID: UUID(), values: normalized)
        guard let actorUserID, let profileID else { return }
        guard let reservedRequestID = ProfileEditorSavePolicy.reserveRequestID(
            activeRequestID: saveInFlightRequestID,
            requestedRequestID: attempt.requestID
        ) else { return }
        saveInFlightRequestID = reservedRequestID
        do {
            try ProfileEditAttemptStore.saveBrand(attempt, userID: actorUserID, profileID: profileID)
        } catch {
            if ProfileEditorSavePolicy.ownsRequest(
                activeRequestID: saveInFlightRequestID, requestID: attempt.requestID
            ) {
                saveInFlightRequestID = nil
            }
            message = "Couldn’t prepare this save safely. Retry when device storage is available."
            return
        }
        pendingSave = attempt
        await performSave(attempt)
    }

    @MainActor private func performSave(_ attempt: PendingBrandProfileSave) async {
        guard ProfileEditorSavePolicy.ownsRequest(
            activeRequestID: saveInFlightRequestID, requestID: attempt.requestID
        ) else { return }
        defer {
            if ProfileEditorSavePolicy.ownsRequest(
                activeRequestID: saveInFlightRequestID, requestID: attempt.requestID
            ) {
                saveInFlightRequestID = nil
            }
        }
        guard let profileID, let actorUserID else {
            phase = .failed
            message = "This profile is unavailable to this account."
            return
        }
        phase = .saving
        message = nil
        do {
            guard profileEditorActiveOwnerID() == actorUserID else {
                discardStaleProfileContext("Sign in to the account that started this save to continue.")
                return
            }
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            let next = try await ProfileEditorService.saveBrand(
                profileID: profileID, attempt: attempt, expectedOwnerID: actorUserID
            )
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            revision = next
            fields = attempt.values
            savedFields = attempt.values
            do {
                try ProfileEditAttemptStore.clearBrand(
                    attempt, userID: actorUserID, profileID: profileID
                )
            } catch {
                pendingSave = attempt
                phase = .uncertain
                message = "Your profile was saved. Retry once to finish confirming it."
                return
            }
            Task {
                await ProductAnalyticsService.record(
                    .profileSaved,
                    at: .brandDesk,
                    eventID: attempt.requestID,
                    expectedActorID: actorUserID
                )
            }
            if let plan = pendingUpload, attempt.values.avatarPath == plan.storagePath {
                do {
                    try ProfileMediaService.clearPendingUpload(
                        plan: plan, actorID: actorUserID, kind: .brand
                    )
                    pendingUpload = nil
                    pendingUploadData = nil
                    uploadMessage = nil
                } catch {
                    uploadMessage = "Your logo is saved. Retry once to finish confirming it."
                }
            }
            pendingSave = nil
            phase = .ready
            message = "Public profile updated."
        } catch let error as PostgrestError {
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            resolve(error, attempt: attempt, actorID: actorUserID, profileID: profileID)
        } catch {
            guard profileSaveResponseIsCurrent(profileID: profileID, actorID: actorUserID) else { return }
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t confirm the save. Retry the same changes."
        }
    }

    @MainActor private func resolve(
        _ error: PostgrestError, attempt: PendingBrandProfileSave,
        actorID: UUID, profileID: UUID
    ) {
        guard let code = error.code, ["40001", "42501", "23505", "22023"].contains(code) else {
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t confirm the save. Retry the same changes."
            return
        }
        do {
            try ProfileEditAttemptStore.clearBrand(
                attempt, userID: actorID, profileID: profileID
            )
        } catch {
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t finish confirming the save. Retry the same changes."
            return
        }
        if code == "40001" {
            phase = .conflict
            pendingSave = nil
            message = "Profile changed elsewhere. Reload before saving."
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
            message = PublicProfileTextRejection(postgresCode: code, message: error.message)?.localizedDescription
                ?? "The server could not save these details. Check the handle, industry, years and website."
        } else {
            phase = .uncertain
            pendingSave = attempt
            message = "We couldn’t confirm the save. Retry the same changes."
        }
    }

    private func importImage(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first,
              let profileID, let actorUserID else { return }
        guard url.startAccessingSecurityScopedResource() else {
            uploadMessage = "Cosign couldn't open that image. Choose it again."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let sourceData = try Data(contentsOf: url)
            guard let encoding = ProfileEditorImageInputPolicy.encoding(for: sourceData) else {
                throw ProfileMediaError.invalidImage
            }
            let data: Data
            let contentType: String
            switch encoding {
            case .preserve(let imageContentType):
                guard UIImage(data: sourceData) != nil else {
                    throw ProfileMediaError.invalidImage
                }
                data = sourceData
                contentType = imageContentType
            case .convertToJPEG:
                guard let image = UIImage(data: sourceData),
                      let jpegData = image.jpegData(compressionQuality: 0.85) else {
                    throw ProfileMediaError.invalidImage
                }
                data = jpegData
                contentType = "image/jpeg"
            }
            let plan = try ProfileMediaService.makePlan(
                profileID: profileID, kind: .brand,
                contentType: contentType, byteCount: data.count
            )
            try ProfileMediaService.savePendingUpload(
                data: data, plan: plan, actorID: actorUserID, kind: .brand
            )
            pendingUpload = plan
            pendingUploadData = data
            await retryImageUpload()
        } catch ProfileMediaError.invalidImage {
            uploadMessage = "Choose a JPEG, PNG, or WebP image under 5 MB."
        } catch {
            uploadMessage = "The logo couldn’t be prepared for a safe retry. Try again."
        }
    }

    private func retryImageUpload() async {
        guard !mediaUploading, let plan = pendingUpload, let data = pendingUploadData,
              let profileID, let actorUserID else { return }
        mediaGeneration += 1
        let request = mediaGeneration
        let requestProfileID = profileID
        let requestActorID = actorUserID
        mediaUploading = true
        defer {
            if request == mediaGeneration { mediaUploading = false }
        }
        uploadMessage = nil
        do {
            let activeOwnerID = profileEditorActiveOwnerID()
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            guard activeOwnerID == requestActorID else {
                uploadMessage = "Sign in to the account that started this upload to continue."
                return
            }
            let path = try await ProfileMediaService.uploadAndRegister(
                data: data, plan: plan, expectedOwnerID: requestActorID
            )
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            let signedURL = try await ProfileMediaService.previewURL(
                storagePath: path, expectedOwnerID: requestActorID
            )
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            fields.avatarPath = path
            avatarURL = signedURL
            clearSaveFeedback()
            if savedFields.avatarPath == path {
                do {
                    try ProfileMediaService.clearPendingUpload(
                        plan: plan, actorID: actorUserID, kind: .brand
                    )
                } catch {
                    uploadMessage = "This logo is saved. Retry to finish confirming it."
                    return
                }
                pendingUpload = nil
                pendingUploadData = nil
            }
        } catch {
            guard mediaResponseIsCurrent(
                generation: request, profileID: requestProfileID,
                actorID: requestActorID, requestID: plan.requestID
            ) else { return }
            uploadMessage = "The image could not be confirmed. Retry the same upload."
        }
    }

    private func mediaResponseIsCurrent(
        generation: Int, profileID requestProfileID: UUID,
        actorID requestActorID: UUID, requestID: UUID? = nil
    ) -> Bool {
        let authenticatedActorID: UUID?
        do { authenticatedActorID = try CosignBackend.client.auth.currentSession?.user.id }
        catch { authenticatedActorID = nil }
        guard ProfileEditorRequestPolicy.actorMatches(
            requestActorID: requestActorID, currentActorID: authenticatedActorID
        ) else {
            discardStaleProfileContext("Your sign-in changed. Reload this profile to continue.")
            return false
        }
        return ProfileMediaRequestPolicy.responseBelongsToCurrentContext(
            requestGeneration: generation,
            currentGeneration: mediaGeneration,
            requestProfileID: requestProfileID,
            currentProfileID: profileID,
            requestActorID: requestActorID,
            currentActorID: actorUserID,
            authenticatedActorID: authenticatedActorID,
            requestID: requestID,
            currentRequestID: pendingUpload?.requestID
        )
    }

    private func isWebURL(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.url != nil else { return false }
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
