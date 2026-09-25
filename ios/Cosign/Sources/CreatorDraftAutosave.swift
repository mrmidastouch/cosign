import SwiftUI

@MainActor
final class CreatorDraftAutosave: ObservableObject {
    enum Status {
        case saved, unsaved, saving, error
    }

    @Published private(set) var status: Status = .saved
    private(set) var draft: CreatorOnboardingDraft
    private var fields: CreatorOnboardingDraftFields
    private let save: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    private var version = 0
    private var savedVersion = 0
    private var timer: Task<Void, Never>?
    private var inFlight: Task<CreatorOnboardingDraft, Error>?

    init(
        draft: CreatorOnboardingDraft,
        fields: CreatorOnboardingDraftFields,
        save: @escaping (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    ) {
        self.draft = draft
        self.fields = fields
        self.save = save
    }

    func update(_ fields: CreatorOnboardingDraftFields, delay: Duration = .milliseconds(700)) {
        self.fields = fields
        version += 1
        status = .unsaved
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
            _ = try await inFlight.value
            while self.inFlight != nil { await Task.yield() }
            return try await flush()
        }
        guard savedVersion < version else { return draft }

        let work = Task { @MainActor in try await drain() }
        inFlight = work
        defer { inFlight = nil }
        return try await work.value
    }

    func dispose() { timer?.cancel() }

    private func drain() async throws -> CreatorOnboardingDraft {
        while savedVersion < version {
            let savingVersion = version
            let savingFields = fields
            status = .saving
            do {
                draft = try await save(draft, savingFields)
                savedVersion = savingVersion
                status = savedVersion == version ? .saved : .unsaved
            } catch {
                status = .error
                throw error
            }
        }
        return draft
    }
}
