import SwiftUI
import Supabase

enum BrandApplicantDeepLinkAuthPolicy {
    static func shouldReset(previousOwnerID: UUID?, nextOwnerID: UUID?) -> Bool {
        previousOwnerID != nextOwnerID
    }

    static func canPresent(
        detailOwnerID: UUID?, stateOwnerID: UUID?, activeOwnerID: UUID?,
        detailApplicationID: UUID?, applicationID: UUID,
        detailCampaignID: UUID?, campaignID: UUID,
        detailWorkspaceID: UUID?, workspaceID: UUID
    ) -> Bool {
        guard let detailOwnerID else { return false }
        return detailOwnerID == stateOwnerID && detailOwnerID == activeOwnerID &&
            detailApplicationID == applicationID && detailCampaignID == campaignID &&
            detailWorkspaceID == workspaceID
    }

    static func acceptsResponse(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        stateOwnerID: UUID?,
        activeOwnerID: UUID?,
        requestApplicationID: UUID,
        currentApplicationID: UUID,
        requestCampaignID: UUID,
        currentCampaignID: UUID,
        requestWorkspaceID: UUID,
        currentWorkspaceID: UUID,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && requestGeneration == currentGeneration &&
            requestOwnerID == stateOwnerID && requestOwnerID == activeOwnerID &&
            requestApplicationID == currentApplicationID &&
            requestCampaignID == currentCampaignID &&
            requestWorkspaceID == currentWorkspaceID
    }
}

// Opens a specific Brand application even when it is beyond the first queue
// page or belongs to a previously published campaign version.
struct BrandApplicantDeepLinkView: View {
    let applicationID: UUID
    let campaignID: UUID
    let workspaceID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var detail: BrandApplicantDeepLink?
    @State private var detailOwnerID: UUID?
    @State private var detailApplicationID: UUID?
    @State private var detailCampaignID: UUID?
    @State private var detailWorkspaceID: UUID?
    @State private var authenticatedOwnerID: UUID?
    @State private var resolution: Resolution = .loading
    @State private var loadGeneration = 0

    private enum Resolution: Equatable {
        case loading
        case loaded
        case unavailable
        case accessDenied
        case signInRequired
        case failed
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }

    private func activeAuthenticatedOwnerID() -> UUID? {
        do { return try CosignBackend.client.auth.currentSession?.user.id }
        catch { return nil }
    }

    var body: some View {
        let activeOwnerID = activeAuthenticatedOwnerID()
        let visibleDetail = detail.flatMap { candidate in
            BrandApplicantDeepLinkAuthPolicy.canPresent(
                detailOwnerID: detailOwnerID,
                stateOwnerID: authenticatedOwnerID,
                activeOwnerID: activeOwnerID,
                detailApplicationID: detailApplicationID,
                applicationID: applicationID,
                detailCampaignID: detailCampaignID,
                campaignID: campaignID,
                detailWorkspaceID: detailWorkspaceID,
                workspaceID: workspaceID
            ) ? candidate : nil
        }
        let visibleResolution: Resolution = detail != nil && visibleDetail == nil
            ? (activeOwnerID == nil ? .signInRequired : .loading)
            : resolution

        return Group {
            if let detail = visibleDetail {
                BrandApplicantsView(
                    campaignID: campaignID,
                    workspaceID: workspaceID,
                    version: detail.applicant.campaign_version,
                    title: detail.campaignTitle,
                    kind: detail.campaignKind,
                    initialApplicant: detail.applicant
                )
            } else {
                ZStack {
                    CosignWorkspaceBackground(isDark: dark)
                    VStack(alignment: .leading, spacing: 14) {
                        if visibleResolution == .loading {
                            VStack(spacing: 14) {
                                HStack(spacing: 13) {
                                    ProgressView()
                                        .tint(accent)
                                        .accessibilityHidden(true)
                                    Text("Opening application…")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 150)
                            .cosignBrandCard(isDark: dark, padding: 20, cornerRadius: 22)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Loading application details")
                        } else {
                            resolutionCard(for: visibleResolution)
                                .cosignBrandCard(isDark: dark, padding: 20, cornerRadius: 22)

                            if visibleResolution == .failed {
                                VStack(spacing: 9) {
                                    Button { Task { await refresh() } } label: {
                                        Label("Try again", systemImage: "arrow.clockwise")
                                            .font(.subheadline.weight(.bold))
                                            .frame(maxWidth: .infinity, minHeight: 50)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CosignTheme.purple)
                                    .accessibilityHint("Reloads the application details")

                                    returnButton
                                }
                            } else {
                                returnButton
                            }
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.vertical, 24)
                }
            }
        }
        .navigationTitle("Application")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(applicationID)-\(campaignID)-\(workspaceID)") { await refresh() }
        .task { await watchAuthChanges() }
    }

    private func resolutionCard(for resolution: Resolution) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Image(systemName: resolutionIcon(for: resolution))
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(CosignTheme.selectionSurface(isDark: dark),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            Text(resolutionTitle(for: resolution))
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(resolutionMessage(for: resolution))
                .font(.body)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            requestReferences
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var requestReferences: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Campaign ref · \(shortReference(campaignID))")
            Text("Application ref · \(shortReference(applicationID))")
        }
        .font(.caption.monospaced())
        .foregroundStyle(muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(requestReferencesAccessibilityLabel)
    }

    private var requestReferencesAccessibilityLabel: String {
        "Campaign reference \(campaignID.uuidString), application reference \(applicationID.uuidString)"
    }

    private func shortReference(_ id: UUID) -> String {
        String(id.uuidString.prefix(8)).lowercased()
    }

    private var returnButton: some View {
        Button { dismiss() } label: {
            Label("Go back", systemImage: "chevron.left")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
        .tint(accent)
        .accessibilityHint("Returns to the previous screen")
    }

    private func resolutionIcon(for resolution: Resolution) -> String {
        switch resolution {
        case .loading: "doc.text.magnifyingglass"
        case .loaded: "checkmark.circle.fill"
        case .unavailable: "doc.text.magnifyingglass"
        case .accessDenied: "lock.fill"
        case .signInRequired: "person.crop.circle.badge.exclamationmark"
        case .failed: "wifi.exclamationmark"
        }
    }

    private func resolutionTitle(for resolution: Resolution) -> String {
        switch resolution {
        case .loading: "Opening application"
        case .loaded: "Application opened"
        case .unavailable: "Application unavailable"
        case .accessDenied: "Access unavailable"
        case .signInRequired: "Sign in to continue"
        case .failed: "Couldn’t load application"
        }
    }

    private func resolutionMessage(for resolution: Resolution) -> String {
        switch resolution {
        case .loading: ""
        case .loaded: ""
        case .unavailable:
            "This application could not be matched to the campaign. It may have been removed or the link is outdated."
        case .accessDenied: "This workspace can’t view applications for the campaign. Go back to the previous screen."
        case .signInRequired: "Your session needs attention. Go back, sign in, then reopen this application."
        case .failed: "The application could not be loaded. Retry to check again."
        }
    }

    @MainActor private func refresh() async {
        loadGeneration += 1
        let currentGeneration = loadGeneration
        let requestedApplicationID = applicationID
        let requestedCampaignID = campaignID
        let requestedWorkspaceID = workspaceID
        resolution = .loading
        detail = nil
        detailOwnerID = nil
        detailApplicationID = nil
        detailCampaignID = nil
        detailWorkspaceID = nil
        guard let requestOwnerID = activeAuthenticatedOwnerID() else {
            authenticatedOwnerID = nil
            resolution = .signInRequired
            return
        }
        authenticatedOwnerID = requestOwnerID
        do {
            let result = try await BrandApplicantsService.get(
                applicationID: requestedApplicationID,
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID,
                expectedOwnerID: requestOwnerID
            )
            guard responseIsCurrent(
                generation: currentGeneration,
                ownerID: requestOwnerID,
                applicationID: requestedApplicationID,
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID
            ) else { return }
            detail = result
            if result != nil {
                detailOwnerID = requestOwnerID
                detailApplicationID = requestedApplicationID
                detailCampaignID = requestedCampaignID
                detailWorkspaceID = requestedWorkspaceID
            }
            resolution = result == nil ? .unavailable : .loaded
        } catch BrandApplicantsError.mismatchedResult {
            guard responseIsCurrent(
                generation: currentGeneration,
                ownerID: requestOwnerID,
                applicationID: requestedApplicationID,
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID
            ) else { return }
            resolution = .unavailable
        } catch BrandApplicantsError.accessDenied {
            guard responseIsCurrent(
                generation: currentGeneration,
                ownerID: requestOwnerID,
                applicationID: requestedApplicationID,
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID
            ) else { return }
            resolution = .accessDenied
        } catch let error as PostgrestError {
            guard responseIsCurrent(
                generation: currentGeneration,
                ownerID: requestOwnerID,
                applicationID: requestedApplicationID,
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID
            ) else { return }
            if BrandApplicantContextPolicy.isSignInFailure(code: error.code) {
                resolution = .signInRequired
            } else {
                resolution = error.code == "42501" ? .accessDenied : .failed
            }
        } catch {
            guard responseIsCurrent(
                generation: currentGeneration,
                ownerID: requestOwnerID,
                applicationID: requestedApplicationID,
                campaignID: requestedCampaignID,
                workspaceID: requestedWorkspaceID
            ) else { return }
            resolution = .failed
        }
    }

    @MainActor private func responseIsCurrent(
        generation: Int,
        ownerID: UUID,
        applicationID requestedApplicationID: UUID,
        campaignID requestedCampaignID: UUID,
        workspaceID requestedWorkspaceID: UUID
    ) -> Bool {
        BrandApplicantDeepLinkAuthPolicy.acceptsResponse(
            requestGeneration: generation,
            currentGeneration: loadGeneration,
            requestOwnerID: ownerID,
            stateOwnerID: authenticatedOwnerID,
            activeOwnerID: activeAuthenticatedOwnerID(),
            requestApplicationID: requestedApplicationID,
            currentApplicationID: applicationID,
            requestCampaignID: requestedCampaignID,
            currentCampaignID: campaignID,
            requestWorkspaceID: requestedWorkspaceID,
            currentWorkspaceID: workspaceID,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        await synchronizeAuthenticatedOwner(to: activeAuthenticatedOwnerID())
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            if event == .initialSession || nextOwnerID != authenticatedOwnerID {
                await synchronizeAuthenticatedOwner(to: nextOwnerID)
            }
        }
    }

    @MainActor private func synchronizeAuthenticatedOwner(to nextOwnerID: UUID?) async {
        guard BrandApplicantDeepLinkAuthPolicy.shouldReset(
            previousOwnerID: authenticatedOwnerID,
            nextOwnerID: nextOwnerID
        ) else { return }

        authenticatedOwnerID = nextOwnerID
        loadGeneration += 1
        detail = nil
        detailOwnerID = nil
        detailApplicationID = nil
        detailCampaignID = nil
        detailWorkspaceID = nil
        resolution = nextOwnerID == nil ? .signInRequired : .loading
        if nextOwnerID != nil { await refresh() }
    }
}
