import SwiftUI

@MainActor
final class BrandDraftAutosave: ObservableObject {
    enum Status: Equatable {
        case saved, unsaved, saving, error, conflict
    }

    private enum SaveError: Error {
        case changedElsewhere
    }

    @Published private(set) var status: Status = .saved
    private(set) var draft: BrandOnboardingDraft
    private var fields: BrandOnboardingDraftFields
    private let save: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    private let reload: (BrandOnboardingDraft) async throws -> BrandOnboardingDraft?
    private let rebase: (BrandOnboardingDraftFields, BrandOnboardingDraft) -> BrandOnboardingDraftFields
    private var version = 0
    private var savedVersion = 0
    private var timer: Task<Void, Never>?
    private var inFlight: Task<BrandOnboardingDraft, Error>?

    init(
        draft: BrandOnboardingDraft,
        fields: BrandOnboardingDraftFields,
        reload: @escaping (BrandOnboardingDraft) async throws -> BrandOnboardingDraft?,
        rebase: @escaping (BrandOnboardingDraftFields, BrandOnboardingDraft) -> BrandOnboardingDraftFields,
        save: @escaping (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    ) {
        self.draft = draft
        self.fields = fields
        self.reload = reload
        self.rebase = rebase
        self.save = save
    }

    func update(_ fields: BrandOnboardingDraftFields, delay: Duration = .milliseconds(700)) {
        self.fields = rebase(fields, draft)
        version += 1
        if status != .conflict { status = .unsaved }
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.timer = nil
            _ = try? await self.flush()
        }
    }

    func flush() async throws -> BrandOnboardingDraft {
        timer?.cancel()
        timer = nil
        if let inFlight {
            do { _ = try await inFlight.value }
            catch {
                while self.inFlight != nil { await Task.yield() }
                throw error
            }
            while self.inFlight != nil { await Task.yield() }
            return try await flush()
        }
        guard status != .conflict else { throw SaveError.changedElsewhere }
        guard savedVersion < version else { return draft }

        let work = Task { @MainActor in try await drain() }
        inFlight = work
        defer { inFlight = nil }
        return try await work.value
    }

    func dispose() { timer?.cancel() }

    func applyChangesToLatestDraft() async throws -> BrandOnboardingDraft {
        if let inFlight {
            _ = try? await inFlight.value
            while self.inFlight != nil { await Task.yield() }
        }
        guard status == .conflict else { return try await flush() }
        fields = rebase(fields, draft)
        status = .unsaved
        return try await flush()
    }

    private func drain() async throws -> BrandOnboardingDraft {
        while savedVersion < version {
            let savingVersion = version
            let savingFields = fields
            let baseDraft = draft
            status = .saving
            do {
                draft = try await save(draft, savingFields)
                savedVersion = savingVersion
                status = savedVersion == version ? .saved : .unsaved
            } catch {
                if let latest = try? await reload(baseDraft),
                   latest.profile_id == baseDraft.profile_id,
                   latest.revision > baseDraft.revision {
                    draft = latest
                    fields = rebase(fields, latest)
                    if Self.matches(latest, fields: savingFields) {
                        savedVersion = savingVersion
                        status = savedVersion == version ? .saved : .unsaved
                        continue
                    }
                    status = .conflict
                    throw SaveError.changedElsewhere
                }
                status = .error
                throw error
            }
        }
        return draft
    }

    private static func matches(
        _ draft: BrandOnboardingDraft, fields: BrandOnboardingDraftFields
    ) -> Bool {
        fields == BrandOnboardingDraftFields(
            currentScreen: draft.current_screen,
            logoPath: draft.logo_path,
            workEmail: draft.work_email,
            website: draft.website,
            phone: draft.phone,
            yearsInBusiness: draft.years_in_business,
            industry: draft.industry,
            about: draft.about,
            campaignTypes: draft.campaign_types,
            partnershipGoal: draft.partnership_goal
        )
    }
}
