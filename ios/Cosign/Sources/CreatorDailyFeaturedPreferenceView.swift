import SwiftUI
import Supabase

struct CreatorDailyFeaturedPreference: Equatable {
    let optedIn: Bool
}

enum CreatorDailyFeaturedDay {
    static func key(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }

    static func nextBoundary(after date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: startOfDay)
    }
}

struct CreatorDailyFeaturedProfile: Decodable, Identifiable, Equatable {
    let creator_handle: String?
    let creator_display_name: String?
    let creator_avatar_path: String?
    let creator_bio: String?
    let creator_experience: String?
    let creator_campaign_types: [String]?
    let creator_niches: [String]?
    let creator_signature: [String]?

    var id: String { creator_handle ?? "invalid" }
    var handle: String { creator_handle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    var displayName: String { creator_display_name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    var bio: String? { Self.nonEmpty(creator_bio) }
    var niches: [String] { Self.clean(creator_niches ?? []) }
    var signature: [String] { Self.clean(creator_signature ?? []) }
    var context: String? {
        [niches.first, signature.first, Self.nonEmpty(creator_experience)]
            .compactMap { $0 }
            .first
    }

    var isValid: Bool {
        !handle.isEmpty && handle.count <= 80
            && !handle.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            && !displayName.isEmpty && displayName.count <= 120
            && !displayName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func clean(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            guard let value = nonEmpty(value), seen.insert(value).inserted else { return nil }
            return value
        }
    }
}

enum CreatorDailyFeaturedPreferenceError: LocalizedError, Equatable {
    case ownerChanged
    case unconfirmed
    case invalidProfiles

    var errorDescription: String? {
        switch self {
        case .ownerChanged: "The signed-in Creator changed. Reload this setting."
        case .unconfirmed: "The featured profile setting could not be confirmed."
        case .invalidProfiles: "The daily featured profiles could not be confirmed."
        }
    }
}

private struct CreatorDailyFeaturedPreferenceParameters: Encodable {
    let p_opted_in: Bool
}

private struct CreatorDailyFeaturedRequestContext {
    let authClient: SupabaseClient
    let requestClient: SupabaseClient
    let ownerID: UUID
}

enum CreatorDailyFeaturedPreferenceService {
    static func load(expectedOwnerID: UUID) async throws -> CreatorDailyFeaturedPreference {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let optedIn: Bool = try await context.requestClient
            .rpc("get_my_daily_featured_preference")
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        return CreatorDailyFeaturedPreference(optedIn: optedIn)
    }

    static func featuredProfiles(expectedOwnerID: UUID) async throws -> [CreatorDailyFeaturedProfile] {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let profiles: [CreatorDailyFeaturedProfile] = try await context.requestClient
            .rpc("list_daily_featured_creators")
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard profiles.count <= 3,
              profiles.allSatisfy(\.isValid),
              Set(profiles.map(\.handle)).count == profiles.count else {
            throw CreatorDailyFeaturedPreferenceError.invalidProfiles
        }
        return profiles
    }

    static func save(
        optedIn: Bool,
        expectedOwnerID: UUID
    ) async throws -> CreatorDailyFeaturedPreference {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let confirmed: Bool = try await context.requestClient
            .rpc("set_my_daily_featured_preference", params:
                CreatorDailyFeaturedPreferenceParameters(p_opted_in: optedIn))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard confirmed == optedIn else {
            throw CreatorDailyFeaturedPreferenceError.unconfirmed
        }
        return CreatorDailyFeaturedPreference(optedIn: confirmed)
    }

    private static func requestContext(
        expectedOwnerID: UUID
    ) async throws -> CreatorDailyFeaturedRequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorDailyFeaturedPreferenceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorDailyFeaturedPreferenceError.ownerChanged
        }
        return CreatorDailyFeaturedRequestContext(
            authClient: authClient,
            requestClient: requestClient,
            ownerID: session.user.id
        )
    }

    private static func verifyOwner(
        _ context: CreatorDailyFeaturedRequestContext,
        expectedOwnerID: UUID
    ) async throws {
        guard context.ownerID == expectedOwnerID,
              context.authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorDailyFeaturedPreferenceError.ownerChanged
        }
    }
}

struct CreatorDailyFeaturedPreferenceView: View {
    let appearance: CosignAppearance
    let onOpenProfile: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var ownerID: UUID?
    @State private var preference: CreatorDailyFeaturedPreference?
    @State private var featuredProfiles: [CreatorDailyFeaturedProfile] = []
    @State private var loading = true
    @State private var featuredLoading = true
    @State private var featuredFailed = false
    @State private var saving = false
    @State private var message: String?
    @State private var generation = 0
    @State private var featuredGeneration = 0
    @State private var saveRequestID = UUID()
    @State private var featuredUTCDay: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !workspaceHeaderIsPresented {
                        CosignWordmarkArtwork(isDark: dark, width: 126)
                        CosignWorkspacePageHeading(
                            title: "Daily creator feature",
                            detail: "Choose whether your public profile can be highlighted.",
                            isDark: dark
                        )
                    }

                    if loading {
                        ProgressView("Loading your setting…")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
                    } else if let preference {
                        preferenceControl(preference)
                    } else {
                        unavailableState
                    }

                    featuredProfilesSection
                    rotationDetails

                    if let message {
                        Text(message)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(message.contains("couldn’t") ? CosignTheme.errorInk : muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("creator-daily-featured-message")
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .task(id: scenePhase == .active) { await refreshForDailyRotation() }
        .task { await watchAuthChanges() }
        .accessibilityIdentifier("creator-daily-featured-preference")
    }

    private func preferenceControl(_ preference: CreatorDailyFeaturedPreference) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(
                get: { self.preference?.optedIn ?? preference.optedIn },
                set: { value in Task { await save(value) } }
            )) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Include my public profile")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text(preference.optedIn ? "You’re in the daily rotation." : "Your profile stays out of the rotation.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(accent)
            .disabled(saving)
            .accessibilityIdentifier("creator-daily-featured-opt-in")

            if saving {
                ProgressView("Saving your preference…")
                    .font(.caption)
                    .tint(accent)
                    .accessibilityIdentifier("creator-daily-featured-saving")
            }
        }
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private var featuredProfilesSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Featured today")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Published Creator profiles selected for today.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if featuredLoading {
                HStack(spacing: 10) {
                    ProgressView().tint(accent).accessibilityHidden(true)
                    Text("Loading featured profiles…")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading featured Creator profiles")
                .accessibilityIdentifier("creator-daily-featured-profiles-loading")
            } else if featuredFailed {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Today’s featured profiles couldn’t load.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ink)
            Button("Try again") { Task { await retryFeaturedProfiles() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44, alignment: .leading)
                        .accessibilityIdentifier("creator-daily-featured-profiles-retry")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                    dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
                ))
                .accessibilityIdentifier("creator-daily-featured-profiles-error")
            } else if featuredProfiles.isEmpty {
                Text("No Creator profiles are available for today’s feature yet.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                    .accessibilityIdentifier("creator-daily-featured-profiles-empty")
            } else {
                VStack(spacing: 10) {
                    ForEach(featuredProfiles) { profile in
                        featuredProfileLink(profile)
                    }
                }
                .accessibilityIdentifier("creator-daily-featured-profiles-list")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featuredProfileLink(_ profile: CreatorDailyFeaturedProfile) -> some View {
        Button { onOpenProfile(profile.handle) } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(String(profile.displayName.prefix(1)).uppercased())
                    .font(.headline.weight(.bold))
                    .foregroundStyle(accent)
                    .frame(width: 42, height: 42)
                    .background(
                        (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
                        in: Circle()
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("@\(profile.handle)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                    if let bio = profile.bio {
                        Text(bio)
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let context = profile.context {
                        Text(context.replacingOccurrences(of: "_", with: " "))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.top, 3)
                    .accessibilityHidden(true)
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
            ))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View public profile for \(profile.displayName), at \(profile.handle)")
        .accessibilityHint("Opens this Creator’s published profile")
        .accessibilityIdentifier("creator-daily-featured-profile-\(profile.handle)")
    }

    private var rotationDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How selection works")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            detailRow("Equal rotation", "Eligible profiles take turns in a stable daily cycle.", icon: "arrow.triangle.2.circlepath")
            detailRow("No popularity ranking", "Views, followers, engagement, and paid placement do not affect the order.", icon: "equal")
            detailRow("You stay in control", "Only published profiles that opt in can appear. You can opt out at any time.", icon: "hand.raised")
        }
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private func detailRow(_ title: String, _ detail: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 22, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text(detail).font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var unavailableState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your setting couldn’t load.")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("No change has been made. Check your connection and try again.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .frame(minHeight: 44)
                .accessibilityIdentifier("creator-daily-featured-retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    @MainActor private func load() async {
        generation += 1
        let request = generation
        let requestedUTCDay = CreatorDailyFeaturedDay.key(for: Date())
        featuredGeneration += 1
        let featuredRequest = featuredGeneration
        loading = true
        featuredLoading = true
        featuredFailed = false
        featuredProfiles = []
        message = nil
        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            let expectedOwnerID = session.user.id
            guard !Task.isCancelled, generation == request else { return }
            ownerID = expectedOwnerID
            featuredUTCDay = requestedUTCDay

            do {
                let loaded = try await CreatorDailyFeaturedPreferenceService.load(expectedOwnerID: expectedOwnerID)
                guard !Task.isCancelled, generation == request else { return }
                guard client.auth.currentSession?.user.id == expectedOwnerID else {
                    clearForOwnerChange()
                    return
                }
                preference = loaded
            } catch {
                guard !Task.isCancelled, generation == request else { return }
                if isOwnerChanged(error) {
                    clearForOwnerChange()
                    return
                }
                preference = nil
                message = "Your setting couldn’t be confirmed. No change was made."
            }
            guard !Task.isCancelled, generation == request, ownerID == expectedOwnerID else { return }
            loading = false

            do {
                let loaded = try await CreatorDailyFeaturedPreferenceService.featuredProfiles(
                    expectedOwnerID: expectedOwnerID
                )
                guard !Task.isCancelled, generation == request,
                      featuredGeneration == featuredRequest else { return }
                guard ownerID == expectedOwnerID,
                      client.auth.currentSession?.user.id == expectedOwnerID else {
                    clearForOwnerChange()
                    return
                }
                featuredProfiles = loaded
                featuredFailed = false
            } catch {
                guard !Task.isCancelled, generation == request,
                      featuredGeneration == featuredRequest else { return }
                if isOwnerChanged(error) {
                    clearForOwnerChange()
                    return
                }
                featuredFailed = true
            }
        } catch {
            guard !Task.isCancelled, generation == request else { return }
            preference = nil
            ownerID = nil
            featuredProfiles = []
            featuredFailed = true
            message = "Your setting couldn’t be confirmed. No change was made."
        }
        if generation == request {
            loading = false
            if featuredGeneration == featuredRequest {
                featuredLoading = false
            }
        }
    }

    @MainActor private func refreshForDailyRotation() async {
        guard scenePhase == .active, !Task.isCancelled else { return }
        await load()

        while scenePhase == .active, !Task.isCancelled {
            if ownerID != nil,
               featuredUTCDay != CreatorDailyFeaturedDay.key(for: Date()) {
                await load()
                continue
            }

            guard let nextBoundary = CreatorDailyFeaturedDay.nextBoundary(after: Date()) else {
                return
            }
            let delay = max(0.1, nextBoundary.timeIntervalSinceNow)
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard scenePhase == .active, !Task.isCancelled else { return }
            if ownerID != nil,
               featuredUTCDay != CreatorDailyFeaturedDay.key(for: Date()) {
                await load()
            }
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            guard event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != ownerID else { continue }

            resetForOwnerChange(to: nextOwnerID)
            if nextOwnerID != nil { await load() }
        }
    }

    @MainActor private func retryFeaturedProfiles() async {
        guard let expectedOwnerID = ownerID else {
            await load()
            return
        }
        featuredGeneration += 1
        let request = featuredGeneration
        let pageRequest = generation
        featuredLoading = true
        featuredFailed = false
        do {
            let loaded = try await CreatorDailyFeaturedPreferenceService.featuredProfiles(
                expectedOwnerID: expectedOwnerID
            )
            guard !Task.isCancelled, featuredGeneration == request,
                  generation == pageRequest else { return }
            guard ownerID == expectedOwnerID,
                  (try? CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID else {
                clearForOwnerChange()
                return
            }
            featuredProfiles = loaded
        } catch {
            guard !Task.isCancelled, featuredGeneration == request, generation == pageRequest else { return }
            if isOwnerChanged(error) {
                clearForOwnerChange()
                return
            }
            featuredFailed = true
        }
        if featuredGeneration == request { featuredLoading = false }
    }

    private func isOwnerChanged(_ error: Error) -> Bool {
        (error as? CreatorDailyFeaturedPreferenceError) == .ownerChanged
    }

    @MainActor private func clearForOwnerChange() {
        resetForOwnerChange(to: nil)
        featuredFailed = true
        loading = false
        featuredLoading = false
        message = "The signed-in account changed. Reload this setting."
    }

    @MainActor private func resetForOwnerChange(to nextOwnerID: UUID?) {
        generation += 1
        featuredGeneration += 1
        saveRequestID = UUID()
        ownerID = nextOwnerID
        preference = nil
        featuredProfiles = []
        featuredUTCDay = nil
        saving = false
        featuredFailed = nextOwnerID == nil
        loading = nextOwnerID != nil
        featuredLoading = nextOwnerID != nil
        message = nil
    }

    @MainActor private func save(_ value: Bool) async {
        guard !saving, let ownerID else { return }
        let requestID = UUID()
        saveRequestID = requestID
        let original = preference
        saving = true
        message = nil
        defer {
            if saveRequestID == requestID { saving = false }
        }
        do {
            let saved = try await CreatorDailyFeaturedPreferenceService.save(
                optedIn: value,
                expectedOwnerID: ownerID
            )
            guard self.ownerID == ownerID, saveRequestID == requestID else { return }
            preference = saved
            message = saved.optedIn
                ? "Your public profile is included in the rotation."
                : "Your profile has been removed from the rotation."
            await retryFeaturedProfiles()
        } catch {
            guard self.ownerID == ownerID, saveRequestID == requestID else { return }
            if isOwnerChanged(error) {
                clearForOwnerChange()
                return
            }
            preference = original
            message = "Your setting couldn’t be confirmed. The previous choice is still shown."
        }
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}
