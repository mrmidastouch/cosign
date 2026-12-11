import WidgetKit
import Foundation
import SwiftUI
import Supabase

typealias CreatorWidgetBinding = CosignCreatorPrivateWidgetStore.Binding

private struct CreatorWidgetSessionAccessKey: EnvironmentKey {
    static let defaultValue: @MainActor (UUID, Bool) -> Void = { _, _ in }
}

extension EnvironmentValues {
    var setCreatorWidgetSessionAccess: @MainActor (UUID, Bool) -> Void {
        get { self[CreatorWidgetSessionAccessKey.self] }
        set { self[CreatorWidgetSessionAccessKey.self] = newValue }
    }
}

@MainActor
enum CreatorWidgetTimelineBridge {
    static let widgetKind = CosignCreatorWidgetSnapshotStore.widgetKind

    static func currentBinding(for ownerID: UUID) -> CreatorWidgetBinding? {
        guard let identity = EmailAuthService.activeRecoveryIdentity,
              let binding = CosignCreatorPrivateWidgetStore.shared?.activeBinding,
              identity.ownerID == ownerID, binding.ownerID == ownerID,
              binding.authSessionID == identity.sessionID else { return nil }
        return binding
    }

    static func update(snapshot: CreatorProgressionSnapshot, binding: CreatorWidgetBinding) {
        guard currentBinding(for: binding.ownerID) == binding else { return }
        let stored = CosignCreatorWidgetSnapshot(
            ownerID: binding.ownerID.uuidString.lowercased(),
            creditsBalance: snapshot.credits_balance,
            currentRankName: snapshot.current_rank_name,
            currentRankCredits: snapshot.current_rank_credits ?? 0,
            nextRankName: snapshot.next_rank_name,
            nextRankCredits: snapshot.next_rank_credits,
            updatedAt: .now
        )
        guard CosignCreatorWidgetSnapshotStore.save(stored, binding: binding) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    static func update(snapshot: CreatorRankPathSnapshot, binding: CreatorWidgetBinding) {
        guard currentBinding(for: binding.ownerID) == binding else { return }
        let current = snapshot.rank_path.last { $0.credits_required <= snapshot.credits_balance }
        let next = snapshot.rank_path.first { $0.credits_required > snapshot.credits_balance }
        let stored = CosignCreatorWidgetSnapshot(
            ownerID: binding.ownerID.uuidString.lowercased(),
            creditsBalance: snapshot.credits_balance,
            currentRankName: current?.display_name,
            currentRankCredits: current?.credits_required ?? 0,
            nextRankName: next?.display_name,
            nextRankCredits: next?.credits_required,
            updatedAt: .now
        )
        guard CosignCreatorWidgetSnapshotStore.save(stored, binding: binding) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    static func activate(identity: EmailRecoverySessionPolicy.Identity) {
        guard let authSessionID = identity.sessionID else {
            clear()
            return
        }
        guard CosignCreatorPrivateWidgetStore.shared?.activate(
            ownerID: identity.ownerID, authSessionID: authSessionID
        ) == true else { return }
        reloadPrivateTimelines()
    }

    static func clear() {
        CosignCreatorPrivateWidgetStore.shared?.invalidate()
        reloadPrivateTimelines()
    }

    @discardableResult
    static func clearIfSessionChanged(to identity: EmailRecoverySessionPolicy.Identity?) -> Bool {
        guard let binding = CosignCreatorPrivateWidgetStore.shared?.activeBinding,
              binding.ownerID != identity?.ownerID || binding.authSessionID != identity?.sessionID else {
            return false
        }
        clear()
        return true
    }

    private static func reloadPrivateTimelines() {
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: CosignCreatorDeadlineWidgetSnapshotStore.widgetKind)
    }
}

@MainActor
enum CreatorCampaignWidgetTimelineBridge {
    private static let widgetKind = CosignCreatorCampaignWidgetSnapshotStore.widgetKind

    static func update(featured card: PublicCampaignCard?) {
        guard let card else {
            clear()
            return
        }
        let now = Date.now
        guard CampaignIntakePresentation.isOpen(
            card.application_intake,
            closesAt: card.applications_close_at,
            now: now
        ) else {
            clear()
            return
        }
        let campaignTitle = card.title
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 } ?? card.brand_display_name
        let snapshot = CosignCreatorCampaignWidgetSnapshot(
            campaignID: card.campaign_id.uuidString.lowercased(),
            title: campaignTitle,
            brandName: card.brand_display_name.trimmingCharacters(in: .whitespacesAndNewlines),
            campaignType: campaignTypeLabel(card.campaign_type),
            compensation: compensationLabel(for: card),
            applicationsCloseAt: card.applications_close_at.flatMap(PublicCampaignPageRules.timestamp),
            updatedAt: now
        )
        guard CosignCreatorCampaignWidgetSnapshotStore.save(snapshot) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    static func clear() {
        CosignCreatorCampaignWidgetSnapshotStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    private static func campaignTypeLabel(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private static func compensationLabel(for card: PublicCampaignCard) -> String? {
        guard let minor = card.flat_pay_minor, minor > 0,
              let currency = card.currency_code,
              currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else {
            return nil
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: Double(minor) / 100))
    }
}

@MainActor
enum CreatorDeadlineWidgetTimelineBridge {
    private static let widgetKind = CosignCreatorDeadlineWidgetSnapshotStore.widgetKind
    private static var refreshID = UUID()

    static func refresh(
        expectedSession: EmailRecoverySessionPolicy.Identity,
        fallbackDeadlines: [CreatorCampaignDeadline]? = nil
    ) async {
        guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == expectedSession,
              let binding = CreatorWidgetTimelineBridge.currentBinding(for: expectedSession.ownerID) else { return }
        let request = UUID()
        refreshID = request

        do {
            let record = try await CreatorCampaignCalendarService.widgetDeadline(expectedSession: expectedSession)
            guard accepts(request: request, binding: binding) else { return }
            guard let record, let dueDate = record.dueDate else {
                clear(binding: binding)
                return
            }
            publish(
                dealID: record.deal_id, title: record.title, brandName: record.brand_display_name,
                dueAt: dueDate, binding: binding
            )
        } catch let error as PostgrestError where error.code == "PGRST202" {
            guard accepts(request: request, binding: binding), let fallbackDeadlines else { return }
            publishCalendarFallback(fallbackDeadlines, binding: binding)
        } catch let error as PostgrestError where ["28000", "42501"].contains(error.code ?? "") {
            guard accepts(request: request, binding: binding) else { return }
            clear(binding: binding)
        } catch {
            // A transient read failure leaves the last confirmed deadline visible.
        }
    }

    static func clear(binding: CreatorWidgetBinding) {
        guard CreatorWidgetTimelineBridge.currentBinding(for: binding.ownerID) == binding else { return }
        refreshID = UUID()
        guard CosignCreatorDeadlineWidgetSnapshotStore.clear(binding: binding) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    private static func accepts(request: UUID, binding: CreatorWidgetBinding) -> Bool {
        !Task.isCancelled && refreshID == request
            && CreatorWidgetTimelineBridge.currentBinding(for: binding.ownerID) == binding
    }

    private static func publishCalendarFallback(_ deadlines: [CreatorCampaignDeadline], binding: CreatorWidgetBinding) {
        let now = Date.now
        let validDeadlines = deadlines.compactMap { item -> (CreatorCampaignDeadline, Date)? in
            guard item.isValid, let dueAt = item.dueDate else { return nil }
            return (item, dueAt)
        }
        let next = validDeadlines
            .filter { $0.1 >= now }
            .min { $0.1 < $1.1 }
            ?? validDeadlines.filter { $0.1 < now }.max { $0.1 < $1.1 }

        guard let (deadline, dueAt) = next else {
            clear(binding: binding)
            return
        }

        publish(
            dealID: deadline.deal_id, title: deadline.title, brandName: deadline.brand_display_name,
            dueAt: dueAt, binding: binding
        )
    }

    private static func publish(
        dealID: UUID, title: String?, brandName: String, dueAt: Date, binding: CreatorWidgetBinding
    ) {
        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let snapshot = CosignCreatorDeadlineWidgetSnapshot(
            ownerID: binding.ownerID.uuidString.lowercased(),
            dealID: dealID.uuidString.lowercased(),
            title: cleanedTitle.isEmpty ? "Campaign deadline" : cleanedTitle,
            brandName: brandName.trimmingCharacters(in: .whitespacesAndNewlines),
            dueAt: dueAt,
            updatedAt: .now
        )
        if let current = CosignCreatorDeadlineWidgetSnapshotStore.load(),
           current.dealID == snapshot.dealID, current.dueAt == snapshot.dueAt,
           current.title == snapshot.title, current.brandName == snapshot.brandName { return }
        guard CosignCreatorDeadlineWidgetSnapshotStore.save(snapshot, binding: binding) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }
}
