import Foundation
import Security

enum BrandApplicantDecisionOperation: String, Codable, CaseIterable {
    case accept
    case markUnderReview = "mark_under_review"
    case pass
}

struct BrandApplicantDecisionAttempt: Codable, Equatable {
    let actorID: UUID
    let campaignID: UUID
    let workspaceID: UUID?
    let applicationID: UUID
    let campaignVersion: Int?
    let operation: BrandApplicantDecisionOperation
    let expectedState: CosignApplicationState
    let requestID: UUID
}

enum BrandApplicantDecisionAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// One device-only Keychain record per operation and expected state. It keeps
// the exact idempotency key available after the review view is recreated.
enum BrandApplicantDecisionAttemptStore {
    private static let servicePrefix = "com.cosign.brand-applicant-decision"
    private static func expectedStates(
        for operation: BrandApplicantDecisionOperation
    ) -> [CosignApplicationState] {
        operation == .markUnderReview ? [.submitted] : [.submitted, .underReview]
    }

    private static func service(actorID: UUID, campaignID: UUID, applicationID: UUID) -> String {
        "\(servicePrefix).\(actorID.uuidString.lowercased()).\(campaignID.uuidString.lowercased()).\(applicationID.uuidString.lowercased())"
    }

    private static func account(
        operation: BrandApplicantDecisionOperation,
        expectedState: CosignApplicationState
    ) -> String {
        "\(operation.rawValue):\(expectedState.rawValue)"
    }

    private static func query(
        actorID: UUID,
        campaignID: UUID,
        applicationID: UUID,
        operation: BrandApplicantDecisionOperation,
        expectedState: CosignApplicationState
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(
                actorID: actorID, campaignID: campaignID, applicationID: applicationID
            ),
            kSecAttrAccount as String: account(
                operation: operation, expectedState: expectedState
            )
        ]
    }

    static func load(
        actorID: UUID, campaignID: UUID, applicationID: UUID
    ) throws -> [BrandApplicantDecisionAttempt] {
        var attempts: [BrandApplicantDecisionAttempt] = []
        for operation in BrandApplicantDecisionOperation.allCases {
            for expectedState in expectedStates(for: operation) {
                if let attempt = try loadOne(
                    actorID: actorID,
                    campaignID: campaignID,
                    applicationID: applicationID,
                    operation: operation,
                    expectedState: expectedState
                ) {
                    attempts.append(attempt)
                }
            }
        }
        return attempts
    }

    private static func loadOne(
        actorID: UUID,
        campaignID: UUID,
        applicationID: UUID,
        operation: BrandApplicantDecisionOperation,
        expectedState: CosignApplicationState
    ) throws -> BrandApplicantDecisionAttempt? {
        var request = query(
            actorID: actorID, campaignID: campaignID, applicationID: applicationID,
            operation: operation, expectedState: expectedState
        )
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw BrandApplicantDecisionAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(
                BrandApplicantDecisionAttempt.self, from: data
              ),
              attempt.actorID == actorID,
              attempt.campaignID == campaignID,
              attempt.applicationID == applicationID,
              attempt.operation == operation,
              attempt.expectedState == expectedState,
              expectedStates(for: operation).contains(attempt.expectedState),
              attempt.workspaceID != nil,
              (attempt.campaignVersion ?? 0) > 0 else {
            throw BrandApplicantDecisionAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: BrandApplicantDecisionAttempt) throws {
        guard expectedStates(for: attempt.operation).contains(attempt.expectedState) else {
            throw BrandApplicantDecisionAttemptStoreError.invalidSavedAttempt
        }
        guard attempt.workspaceID != nil,
              (attempt.campaignVersion ?? 0) > 0 else {
            throw BrandApplicantDecisionAttemptStoreError.invalidSavedAttempt
        }
        let existing = try load(
            actorID: attempt.actorID,
            campaignID: attempt.campaignID,
            applicationID: attempt.applicationID
        )
        if existing.count == 1, let saved = existing.first, saved == attempt { return }
        guard existing.isEmpty else {
            // Never replace another unresolved operation with a fresh ID.
            throw BrandApplicantDecisionAttemptStoreError.invalidSavedAttempt
        }

        let data = try JSONEncoder().encode(attempt)
        var add = query(
            actorID: attempt.actorID,
            campaignID: attempt.campaignID,
            applicationID: attempt.applicationID,
            operation: attempt.operation,
            expectedState: attempt.expectedState
        )
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw BrandApplicantDecisionAttemptStoreError.unavailable(status)
        }
    }

    static func clear(_ attempt: BrandApplicantDecisionAttempt) throws {
        guard let stored = try loadOne(
            actorID: attempt.actorID,
            campaignID: attempt.campaignID,
            applicationID: attempt.applicationID,
            operation: attempt.operation,
            expectedState: attempt.expectedState
        ) else { return }
        guard stored == attempt else {
            throw BrandApplicantDecisionAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(query(
            actorID: attempt.actorID,
            campaignID: attempt.campaignID,
            applicationID: attempt.applicationID,
            operation: attempt.operation,
            expectedState: attempt.expectedState
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrandApplicantDecisionAttemptStoreError.unavailable(status)
        }
    }

    static func clearAll(actorID: UUID, campaignID: UUID, applicationID: UUID) throws {
        let status = SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(
                actorID: actorID, campaignID: campaignID, applicationID: applicationID
            )
        ] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrandApplicantDecisionAttemptStoreError.unavailable(status)
        }
    }
}
