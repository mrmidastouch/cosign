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
