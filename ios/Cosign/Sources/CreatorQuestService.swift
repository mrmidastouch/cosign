import Foundation
import Supabase

struct CreatorQuest: Decodable, Identifiable {
    let task_key: String
    let title: String
    let description: String
    let completed_count: Int64
    let reward_credits: Int
    let repeatable: Bool

    var id: String { task_key }

    var isValid: Bool {
        task_key.range(of: "^[a-z][a-z0-9_]{0,39}$", options: .regularExpression) != nil
            && title == title.trimmingCharacters(in: .whitespacesAndNewlines)
            && !title.isEmpty
            && description == description.trimmingCharacters(in: .whitespacesAndNewlines)
            && !description.isEmpty
            && completed_count >= 0
            && (repeatable || completed_count <= 1)
            && (0...10_000).contains(reward_credits)
    }
}

struct DailyCreatorQuest: Decodable, Identifiable, Equatable {
    enum Category: String, Decodable, Equatable {
        case recurring
        case side
    }

    let task_key: String
    let title: String
    let category: Category
    let target: Int
    let progress: Int
    let reward_credits: Int
    let completed: Bool

    var id: String { task_key }
}

struct DailyCreatorQuestSnapshot: Equatable {
    let local_date: String
    let time_zone: String
    let ends_at: String
    let endsAtDate: Date
    let quests: [DailyCreatorQuest]

    func isExpired(at now: Date = Date()) -> Bool {
        now >= endsAtDate
    }

    static func reconcile(
        previous: DailyCreatorQuestSnapshot?,
        incoming: DailyCreatorQuestSnapshot?,
        failed: Bool,
        sameOwner: Bool
    ) -> DailyCreatorQuestSnapshot? {
        guard sameOwner else { return incoming }
        if failed { return previous }
        if let previous, let incoming, incoming.endsAtDate < previous.endsAtDate {
            return previous
        }
        return incoming
    }

    static func parse(from data: Data) -> DailyCreatorQuestSnapshot? {
        guard let payload = try? JSONDecoder().decode(DailyCreatorQuestSnapshotPayload.self, from: data) else {
            return nil
        }
        return validated(from: payload)
    }

    static func validated(from payload: DailyCreatorQuestSnapshotPayload) -> DailyCreatorQuestSnapshot? {
        guard payload.state == "ready",
              payload.awards_enabled == true,
              let localDate = payload.local_date,
              localDate.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil,
              let timeZone = payload.time_zone,
              (1...80).contains(timeZone.count),
              let endsAt = payload.ends_at,
              let endsAtDate = parseISO8601Date(endsAt),
              let rawQuests = payload.quests,
              (3...4).contains(rawQuests.count) else {
            return nil
        }

        var validatedQuests: [DailyCreatorQuest] = []
        var seenKeys = Set<String>()
        var sideCount = 0

        for item in rawQuests {
            guard let taskKey = item.task_key,
                  taskKey.range(of: "^[a-z][a-z0-9_]{0,79}$", options: .regularExpression) != nil,
                  seenKeys.insert(taskKey).inserted,
                  let title = item.title,
                  title == title.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...100).contains(title.count),
                  let categoryRaw = item.category,
                  let category = DailyCreatorQuest.Category(rawValue: categoryRaw),
                  let target = item.target,
                  (1...10).contains(target),
                  let rewardCredits = item.reward_credits,
                  (1...1000).contains(rewardCredits),
                  let progress = item.progress,
                  (0...target).contains(progress),
                  item.verification_available == true,
                  let completed = item.completed,
                  (!completed || progress == target) else {
                return nil
            }
            if category == .side { sideCount += 1 }
            validatedQuests.append(DailyCreatorQuest(
                task_key: taskKey,
                title: title,
                category: category,
                target: target,
                progress: progress,
                reward_credits: rewardCredits,
                completed: completed
            ))
        }

        guard sideCount == 1 else { return nil }
        return DailyCreatorQuestSnapshot(
            local_date: localDate,
            time_zone: timeZone,
            ends_at: endsAt,
            endsAtDate: endsAtDate,
            quests: validatedQuests
        )
    }

    private static func parseISO8601Date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }
}

struct DailyCreatorQuestSnapshotPayload: Decodable {
    struct QuestPayload: Decodable {
        let task_key: String?
        let title: String?
        let category: String?
        let target: Int?
        let progress: Int?
        let reward_credits: Int?
        let completed: Bool?
        let verification_available: Bool?
    }

    let state: String?
    let awards_enabled: Bool?
    let local_date: String?
    let time_zone: String?
    let ends_at: String?
    let quests: [QuestPayload]?
}

enum DailyCreatorQuestLoadResult: Equatable {
    case ready(DailyCreatorQuestSnapshot)
    case unavailable
}

private struct EmptyCreatorQuestParameters: Encodable {}

enum CreatorQuestServiceError: Error {
    case invalidResult
    case ownerChanged
}

enum CreatorQuestServiceOwnerPolicy {
    static func matches(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        activeOwnerID == expectedOwnerID
    }
}

enum CreatorQuestService {
    static func load(expectedOwnerID: UUID) async throws -> [CreatorQuest] {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id
        ) else {
            throw CreatorQuestServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorQuest] = try await requestClient
            .rpc("get_my_creator_quests", params: EmptyCreatorQuestParameters())
            .execute()
            .value

        let activeOwnerID = try? await authClient.auth.session.user.id
        guard CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: expectedOwnerID, activeOwnerID: activeOwnerID
        ) else {
            throw CreatorQuestServiceError.ownerChanged
        }

        guard rows.allSatisfy(\.isValid),
              Set(rows.map(\.task_key)).count == rows.count else {
            throw CreatorQuestServiceError.invalidResult
        }
        return rows
    }
}

enum DailyCreatorQuestService {
    static func load(expectedOwnerID: UUID) async throws -> DailyCreatorQuestLoadResult {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id
        ) else {
            throw CreatorQuestServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let payload: DailyCreatorQuestSnapshotPayload = try await requestClient
            .rpc("get_my_daily_quest_snapshot", params: EmptyCreatorQuestParameters())
            .execute()
            .value

        let activeOwnerID = try? await authClient.auth.session.user.id
        guard CreatorQuestServiceOwnerPolicy.matches(
            expectedOwnerID: expectedOwnerID, activeOwnerID: activeOwnerID
        ) else {
            throw CreatorQuestServiceError.ownerChanged
        }

        guard let snapshot = DailyCreatorQuestSnapshot.validated(from: payload) else {
            return .unavailable
        }
        return .ready(snapshot)
    }
}
