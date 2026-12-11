import SwiftUI

@MainActor
final class CreatorDraftAutosave: ObservableObject {
    enum Status: Equatable {
        case saved, unsaved, saving, error, conflict
    }

    private enum SaveError: Error {
        case changedElsewhere
    }

    @Published private(set) var status: Status = .saved
    private(set) var draft: CreatorOnboardingDraft
    private var fields: CreatorOnboardingDraftFields
    private let save: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    private let reload: (CreatorOnboardingDraft) async throws -> CreatorOnboardingDraft?
    private let rebase: (CreatorOnboardingDraftFields, CreatorOnboardingDraft) -> CreatorOnboardingDraftFields
    private var version = 0
    private var savedVersion = 0
    private var timer: Task<Void, Never>?
    private var inFlight: Task<CreatorOnboardingDraft, Error>?

    init(
        draft: CreatorOnboardingDraft,
        fields: CreatorOnboardingDraftFields,
        reload: @escaping (CreatorOnboardingDraft) async throws -> CreatorOnboardingDraft?,
        rebase: @escaping (CreatorOnboardingDraftFields, CreatorOnboardingDraft) -> CreatorOnboardingDraftFields,
        save: @escaping (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    ) {
        self.draft = draft
        self.fields = fields
        self.reload = reload
        self.rebase = rebase
        self.save = save
    }

    func update(_ fields: CreatorOnboardingDraftFields, delay: Duration = .milliseconds(700)) {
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

    func flush() async throws -> CreatorOnboardingDraft {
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

    func applyChangesToLatestDraft() async throws -> CreatorOnboardingDraft {
        if let inFlight {
            _ = try? await inFlight.value
            while self.inFlight != nil { await Task.yield() }
        }
        guard status == .conflict else { return try await flush() }
        fields = rebase(fields, draft)
        status = .unsaved
        return try await flush()
    }

    private func drain() async throws -> CreatorOnboardingDraft {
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
        _ draft: CreatorOnboardingDraft, fields: CreatorOnboardingDraftFields
    ) -> Bool {
        fields == CreatorOnboardingDraftFields(
            currentScreen: draft.current_screen,
            avatarPath: draft.avatar_path,
            experience: draft.experience,
            campaignTypes: draft.campaign_types,
            bio: draft.bio,
            niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }
}
