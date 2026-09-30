import Foundation
import Supabase
import SwiftUI

// A completed Creator can apply to one published version. The server owns
// account eligibility, intake, and deduplication; this sheet only prefilters.
struct CampaignApplicationView: View {
    let detail: PublicCampaignDetail
    let onReceived: (UUID) -> Void

    private struct Attempt {
        let campaignID: UUID
        let version: Int
        let accountIDs: [UUID]
        let pitch: String?
        let requestID: UUID
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var connections: [CreatorSocialConnection] = []
    @State private var selectedIDs: [UUID] = []
    @State private var pitch = ""
    @State private var loading = true
    @State private var loadError = false
    @State private var sending = false
    @State private var pending: Attempt?
    @State private var receipt: UUID?
    @State private var errorMessage: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    private var requiredPlatform: CosignSocialPlatform? {
        guard detail.campaign_type == .ugc,
              let raw = detail.ugc?.required_platform?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        let normalized = raw.lowercased() == "tiktok shop" ? "tiktok_shop" : raw.lowercased()
        return CosignSocialPlatform(rawValue: normalized)
    }

    private var ruleAvailable: Bool {
        guard detail.campaign_type == .ugc,
              let raw = detail.ugc?.required_platform?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return true }
        return requiredPlatform != nil
    }

    private var accountRequired: Bool {
        detail.campaign_type != .ugc || requiredPlatform != nil ||
            !(detail.required_two_account_platforms ?? []).isEmpty
    }

    private var requiredTwoAccountPlatforms: [CosignSocialPlatform] {
        detail.required_two_account_platforms ?? []
    }

    private var eligibleConnections: [CreatorSocialConnection] {
        connections.filter { connection in
            guard connection.ownership_verified_at != nil,
                  [.connected, .syncPending, .healthy].contains(connection.state) else {
                return false
            }
            switch detail.campaign_type {
            case .tiktokShop: return connection.platform == .tiktokShop
            case .metaAds: return connection.platform == .instagram || connection.platform == .facebook
            case .ugc:
                return requiredPlatform == nil || connection.platform == requiredPlatform
            }
        }
    }

    private var canSubmit: Bool {
        !loading && !loadError && !sending && pending == nil && receipt == nil
            && ruleAvailable && !hasExceededPlatformLimit
            && missingRequiredPlatforms.isEmpty
            && (!accountRequired || !selectedIDs.isEmpty)
            && CampaignIntakePresentation.isOpen(
                detail.application_intake, closesAt: detail.applications_close_at
            )
    }

    private var isSubmitDisabled: Bool {
        sending || (pending == nil && !canSubmit)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                canvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        Text("Apply to partnership")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(detail.title ?? "Campaign")
                            .font(.subheadline).foregroundStyle(muted)
                        if loading {
                            ProgressView("Checking your application…")
                        } else if loadError {
                            Text("Your application details couldn't load.")
                                .foregroundStyle(muted)
                            Button("Try again") { Task { await load() } }
                        } else if receipt != nil {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Application received")
                                    .font(.headline).foregroundStyle(ink)
                                Text("Your application for this campaign version is saved. The Brand will review it.")
                                    .font(.subheadline).foregroundStyle(muted)
                            }
                        } else {
                            form
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
                .scrollIndicators(.hidden)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task(id: detail.campaign_id) { await load() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Review the brief, compensation, rights, deadlines, and account requirements before submitting.")
                .font(.subheadline).foregroundStyle(muted)
            if !ruleAvailable {
                Text("The account requirement cannot be verified for this campaign yet.")
                    .font(.subheadline).foregroundStyle(.red)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(accountRequired ? "Select a verified account" : "Verified accounts (optional)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(eligibleConnections, id: \.id) { connection in
                        Button { toggle(connection.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selectedIDs.contains(connection.id)
                                      ? "checkmark.square.fill" : "square")
                                Text(platformLabel(connection.platform)
                                     + (connection.display_handle.map { " · \($0)" } ?? ""))
                                Spacer()
                            }
                            .frame(minHeight: 45)
                        }
                        .disabled(sending || pending != nil ||
                            (!selectedIDs.contains(connection.id)
                             && isPlatformAtLimit(connection.platform)))
                        .foregroundStyle(CosignTheme.purple)
                    }
                    if eligibleConnections.isEmpty {
                        Text(accountRequired
                             ? "No eligible verified accounts are connected. Connect the required provider before applying."
                            : "No verified accounts are connected. You can apply without one when the campaign does not require an account.")
                            .font(.footnote).foregroundStyle(muted)
                    }
                    ForEach(requiredTwoAccountPlatforms, id: \.self) { platform in
                        Text("\(platformLabel(platform)): select exactly two verified accounts (\(selectedAccountCount(for: platform))/2).")
                            .font(.footnote).foregroundStyle(muted)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Short pitch (optional)")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                TextEditor(text: $pitch)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .padding(7)
                    .background(surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
                        CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .disabled(sending || pending != nil)
            }
            Text("Only provider-verified accounts can be selected. A second account is available only when the Brand explicitly requires it in this brief.")
                .font(.footnote).foregroundStyle(muted)
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
                    .accessibilityAddTraits(.updatesFrequently)
                if pending != nil {
                    Text("You can close this sheet and check the campaign again later. Your application may still finish submitting.")
                        .font(.footnote).foregroundStyle(muted)
                }
            }
            Button(pending != nil ? "Confirm original application"
                   : sending ? "Submitting…" : "Submit application") {
                Task { await submit(retry: pending != nil) }
            }
            .buttonStyle(.plain)
            .disabled(isSubmitDisabled)
            .font(.headline)
            .foregroundStyle(CosignTheme.primaryActionForeground(
                isEnabled: !isSubmitDisabled, isDark: dark
            ))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(CosignTheme.purple.opacity(isSubmitDisabled ? 0.5 : 1), in: Capsule())
        }
    }

    private func toggle(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.removeAll { $0 == id }
        } else if selectedIDs.count >= 10 {
            errorMessage = "Choose up to ten accounts."
            return
        } else if let connection = connections.first(where: { $0.id == id }),
                  isPlatformAtLimit(connection.platform) {
            errorMessage = "This brief allows only the required number of accounts for that platform."
            return
        } else {
            selectedIDs.append(id)
        }
        errorMessage = nil
    }

    private var hasExceededPlatformLimit: Bool {
        Set(connections.map(\.platform)).contains { platform in
            selectedAccountCount(for: platform) >
                (requiredTwoAccountPlatforms.contains(platform) ? 2 : 1)
        }
    }

    private var missingRequiredPlatforms: [CosignSocialPlatform] {
        requiredTwoAccountPlatforms.filter { selectedAccountCount(for: $0) != 2 }
    }

    private func selectedAccountCount(for platform: CosignSocialPlatform) -> Int {
        selectedIDs.filter { id in
            connections.first(where: { $0.id == id })?.platform == platform
        }.count
    }

    private func isPlatformAtLimit(_ platform: CosignSocialPlatform) -> Bool {
        selectedAccountCount(for: platform) >=
            (requiredTwoAccountPlatforms.contains(platform) ? 2 : 1)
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

    @MainActor private func load() async {
        loading = true
        loadError = false
        do {
            let user = try await CosignBackend.client.auth.user()
            let own = try await CampaignApplicationService.receipt(
                campaignID: detail.campaign_id,
                campaignVersion: detail.published_version
            )
            let accounts = own == nil
                ? try await CampaignApplicationService.listCreatorConnections(
                    creatorUserID: user.id
                ) : []
            guard !Task.isCancelled else { return }
            receipt = own
            connections = accounts
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            loadError = true
        }
    }

    @MainActor private func submit(retry: Bool) async {
        guard !sending else { return }
        if !retry {
            guard canSubmit else {
                errorMessage = "Applications have closed or the required account is unavailable."
                return
            }
            let cleanPitch = pitch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleanPitch.count <= 1500 else {
                errorMessage = "Keep your pitch within 1,500 characters."
                return
            }
            pending = Attempt(
                campaignID: detail.campaign_id,
                version: detail.published_version,
                accountIDs: selectedIDs,
                pitch: cleanPitch.isEmpty ? nil : cleanPitch,
                requestID: UUID()
            )
        }
        guard let attempt = pending else { return }
        sending = true
        errorMessage = nil
        do {
            if retry {
                // An own receipt is not proof that this exact attempt committed.
                _ = try await CampaignApplicationService.receipt(
                    campaignID: attempt.campaignID,
                    campaignVersion: attempt.version
                )
            }
            let confirmed = try await CampaignApplicationService.submit(
                campaignID: attempt.campaignID,
                expectedPublishedVersion: attempt.version,
                selectedConnectionIDs: attempt.accountIDs,
                pitch: attempt.pitch,
                requestID: attempt.requestID
            )
            receipt = confirmed
            pending = nil
            onReceived(confirmed)
        } catch let error as PostgrestError {
            if ["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]
                .contains(error.code) {
                pending = nil
                errorMessage = switch error.code {
                case "42501": "Your Creator profile or selected account is not eligible for this campaign."
                case "55000": "Applications are closed for this campaign."
                case "P0001": "This campaign changed. Return to Board and open the latest version."
                case "23505": "The application conflicts with an existing application or account selection. Reload the campaign and review your selections."
                case "28000": "Your session expired. Sign in again before applying."
                default: "Check the selected accounts. Select two verified accounts wherever the brief requires a pair."
                }
            } else {
                errorMessage = "The submission result is uncertain. Confirm the original application."
            }
        } catch {
            errorMessage = "The submission result is uncertain. Confirm the original application."
        }
        sending = false
    }
}
