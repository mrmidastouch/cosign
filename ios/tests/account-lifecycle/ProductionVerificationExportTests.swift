import Foundation

enum AccountLifecycleBackendPolicy {
    static let isEnabledForCurrentBundle = true
}

enum AccountLifecycleServiceError: Error {
    case unavailable
    case invalidRequest
}

struct AccountLifecycleCancellationPolicy {
    let policy_version: String
    let cancellation_days: Int
}

struct FixtureUser {
    let id: UUID
    let email: String?
}

struct FixtureSession {
    let user: FixtureUser
    let accessToken: String
}

@MainActor
final class FixtureAuth {
    var currentSession: FixtureSession?
    var verifiedJWTs: [String] = []
    var afterVerification: (() -> Void)?

    func user(jwt: String) async throws -> FixtureUser {
        verifiedJWTs.append(jwt)
        guard let currentSession, currentSession.accessToken == jwt else {
            throw CocoaError(.fileReadNoPermission)
        }
        afterVerification?()
        return currentSession.user
    }
}

struct FixtureRPCResponse<Value: Decodable> {
    let value: Value
}

struct FixtureRPC {
    let payload: Data

    @MainActor
    func execute<Value: Decodable>() async throws -> FixtureRPCResponse<Value> {
        FixtureRPCResponse(value: try JSONDecoder().decode(Value.self, from: payload))
    }
}

@MainActor
final class FixtureClient {
    let auth = FixtureAuth()
    var fixture = Data()
    var rpcName: String?
    var rpcParameters: Data?

    func rpc(_ name: String) -> FixtureRPC {
        rpcName = name
        rpcParameters = nil
        return FixtureRPC(payload: fixture)
    }

    func rpc<Parameters: Encodable>(_ name: String, params: Parameters) throws -> FixtureRPC {
        rpcName = name
        rpcParameters = try JSONEncoder().encode(params)
        return FixtureRPC(payload: fixture)
    }
}

@MainActor
enum CosignBackend {
    static let fixtureClient = FixtureClient()
    static var pinnedTokens: [String] = []

    static var client: FixtureClient {
        get throws { fixtureClient }
    }

    static func client(accessToken: String) throws -> FixtureClient {
        pinnedTokens.append(accessToken)
        return fixtureClient
    }
}

@MainActor
final class ExportShareHarness {
    enum ScenePhase { case active, background }
    enum Outcome { case verificationChanged }

    var scenePhase: ScenePhase = .active
    var preparedExport: AccountDataPreparedExport?
    var exportShare: AccountDataExportShare?
    var exportGeneration = 1
    var rejectedShares: [UUID] = []

    func finishExportShare(_ share: AccountDataExportShare, outcome: Outcome) {
        rejectedShares.append(share.id)
    }
}

@main
enum ProductionVerificationExportTests {
    @MainActor
    static func main() async throws {
        let owner = FixtureUser(id: UUID(), email: "brand-owner@example.test")
        let requestID = UUID()
        let workspace = "97000000-0000-0000-0000-000000000001"
        let anotherWorkspace = "97000000-0000-0000-0000-000000000002"
        let readyAt = "2026-12-03T18:00:00+00:00"
        let initialAt = "2026-12-03T17:00:00+00:00"
        let base: [String: Any] = [
            "brand_business_verifications": [
                ["workspace_id": workspace, "provider_code": "persona", "status": "verified"]
            ],
            "brand_business_verification_attempts": [
                ["workspace_id": workspace, "status": "pending", "provider_occurred_at": NSNull()]
            ],
            "payments": [],
        ]
        let current = [
            ["workspace_id": workspace, "status": "verified", "provider_code": "persona_production", "updated_at": readyAt],
            ["workspace_id": anotherWorkspace, "status": "not_started"],
        ]
        let history = [
            ["workspace_id": workspace, "status": "superseded", "created_at": initialAt, "updated_at": readyAt],
            ["workspace_id": workspace, "status": "verified", "created_at": initialAt, "updated_at": readyAt,
             "provider_occurred_at": readyAt],
        ]
        let payloads: [(String, [String: Any])] = [
            ("2026-11-13.v1", base),
            ("2026-12-03.v1", base.merging([
                "brand_business_verifications_live": current,
                "brand_business_verification_live_attempts": history,
            ], uniquingKeysWith: { $1 })),
            ("2026-12-03.v1", base.merging([
                "brand_business_verifications_live": current,
                "brand_business_verification_live_attempts": [],
            ], uniquingKeysWith: { $1 })),
        ]

        var issuedFiles = Set<URL>()
        for (version, data) in payloads {
            let fixture = try JSONSerialization.data(withJSONObject: [
                "status": "ready", "export_version": version, "request_id": requestID.uuidString,
                "generated_at": readyAt, "account": ["id": owner.id.uuidString], "data": data,
            ])
            CosignBackend.fixtureClient.fixture = fixture
            CosignBackend.pinnedTokens = []
            let session = FixtureSession(user: owner, accessToken: "verified-export-token")
            CosignBackend.fixtureClient.auth.currentSession = session
            let file = try await AccountLifecycleService.exportAccountData(
                requestID: requestID, accessToken: session.accessToken
            )
            defer { AccountDataExportFileStore.remove(file) }

            precondition(issuedFiles.insert(file).inserted, "A replayed request ID must have a fresh local file.")
            precondition(CosignBackend.pinnedTokens == [session.accessToken])
            precondition(CosignBackend.fixtureClient.rpcName == "export_my_account_data")
            let params = try JSONDecoder().decode([String: UUID].self, from: CosignBackend.fixtureClient.rpcParameters!)
            precondition(params == ["p_request_id": requestID])

            let stored = try Data(contentsOf: file)
            let inputJSON = try JSONDecoder().decode(AnyJSON.self, from: fixture)
            let outputJSON = try JSONDecoder().decode(AnyJSON.self, from: stored)
            precondition(outputJSON == inputJSON, "The generic native export must preserve every server-supplied value.")
            let exported = outputJSON.objectValue!
            precondition(exported["export_version"]?.stringValue == version)
            precondition(exported["request_id"]?.stringValue == requestID.uuidString)
            let sections = exported["data"]!.objectValue!
            precondition(sections["brand_business_verifications"]?.arrayValue?.count == 1)
            precondition(sections["brand_business_verification_attempts"]?.arrayValue?.count == 1)
            if version == "2026-11-13.v1" {
                precondition(sections["brand_business_verifications_live"] == nil)
                precondition(sections["brand_business_verification_live_attempts"] == nil)
            } else {
                let current = sections["brand_business_verifications_live"]!.arrayValue!
                let attempts = sections["brand_business_verification_live_attempts"]!.arrayValue!
                precondition(current.count == 2)
                precondition(current.first?.objectValue?["provider_code"]?.stringValue == "persona_production")
                precondition(current.last?.objectValue?["provider_code"] == nil)
                precondition(attempts.count == (data["brand_business_verification_live_attempts"] as! [[String: String]]).count)
                for row in current {
                    precondition(Set(row.objectValue!.keys).isSubset(of: ["workspace_id", "status", "provider_code", "updated_at"]))
                }
                for row in attempts {
                    precondition(Set(row.objectValue!.keys).isSubset(of: [
                        "workspace_id", "status", "created_at", "updated_at", "provider_occurred_at",
                    ]))
                }
            }

            let host = ExportShareHarness()
            let prepared = AccountDataPreparedExport(fileURL: file, ownerID: owner.id, email: owner.email)
            let share = AccountDataExportShare(
                id: UUID(), export: prepared, generation: host.exportGeneration,
                verifiedCredential: host.exportCredential(session.accessToken)
            )
            host.preparedExport = prepared
            host.exportShare = share
            CosignBackend.fixtureClient.auth.verifiedJWTs = []
            let shared = try await host.loadExportShareData(share)
            precondition(shared == stored, "The share boundary must publish the same bytes without schema rewriting.")
            precondition(CosignBackend.fixtureClient.auth.verifiedJWTs == [session.accessToken])

            host.scenePhase = .background
            do {
                _ = try await host.loadExportShareData(share)
                preconditionFailure("A backgrounded share must not provide data.")
            } catch let error as CocoaError {
                precondition(error.code == .fileReadNoPermission)
            }
            precondition(CosignBackend.fixtureClient.auth.verifiedJWTs == [session.accessToken])
            host.scenePhase = .active
            host.rejectedShares = []

            CosignBackend.fixtureClient.auth.afterVerification = {
                CosignBackend.fixtureClient.auth.currentSession = FixtureSession(
                    user: owner, accessToken: "different-credential-same-owner"
                )
            }
            do {
                _ = try await host.loadExportShareData(share)
                preconditionFailure("A rotated credential must not inherit the pending share.")
            } catch let error as CocoaError {
                precondition(error.code == .fileReadNoPermission)
            }
            CosignBackend.fixtureClient.auth.afterVerification = nil
            precondition(host.rejectedShares == [share.id])
        }
        print("Native account export fixtures passed for legacy, Production owner, and Production member payloads.")
    }
}
