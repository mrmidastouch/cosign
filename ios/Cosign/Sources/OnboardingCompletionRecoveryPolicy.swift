import Foundation

enum OnboardingCompletionRecoveryPolicy {
    static func shouldReloadDraft(postgresCode: String?, message: String) -> Bool {
        postgresCode == "40001"
            || (postgresCode == "23505" && message == "onboarding_already_complete")
            || (postgresCode == "22023" && message == "brand_onboarding_incomplete")
    }

    static func shouldCheckReadiness(after error: Error, httpStatus: Int?) -> Bool {
        if let httpStatus {
            return httpStatus == 408 || (500...599).contains(httpStatus)
        }
        if error is DecodingError { return true }
        guard let transportError = error as? URLError else { return false }
        switch transportError.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet,
             .badServerResponse, .cannotDecodeRawData, .cannotDecodeContentData:
            return true
        default:
            return false
        }
    }

    static func recoverProfile(
        profileID: UUID,
        after completionError: Error,
        httpStatus: Int?,
        verifyOwner: () async throws -> Void,
        readReadyProfile: () async throws -> UUID?
    ) async throws -> UUID {
        guard shouldCheckReadiness(after: completionError, httpStatus: httpStatus) else {
            throw completionError
        }
        try Task.checkCancellation()
        try await verifyOwner()
        let readyProfileID = try? await readReadyProfile()
        try await verifyOwner()
        try Task.checkCancellation()
        guard readyProfileID == profileID else { throw completionError }
        return profileID
    }
}
