import SwiftUI
import Supabase

enum StaffSupportVerificationPolicy {
    typealias Identity = EmailRecoverySessionPolicy.Identity

    static func isValidCode(_ code: String) -> Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func isElevated(_ session: Session) -> Bool {
        !session.isExpired && StaffSensitiveSessionSnapshot(
            ownerID: session.user.id, accessToken: session.accessToken
        ).assuranceLevel == "aal2"
    }

    static func acceptsSession(expected: Identity, current: Session, verified: Session) -> Bool {
        expected.sessionID != nil && EmailAuthService.recoveryIdentity(current) == expected
            && EmailAuthService.recoveryIdentity(verified) == expected
            && isElevated(verified) && !verified.refreshToken.isEmpty
    }
}

private enum StaffSupportVerificationError: Error {
    case sessionChanged
    case factorUnavailable
    case invalidCode
    case verificationInProgress

    static func message(for error: any Error) -> String {
        if let error = error as? Self {
            switch error {
            case .sessionChanged: return "Your sign-in changed. Reopen Staff verification to continue."
            case .factorUnavailable: return "This authenticator is unavailable. Reload your authenticators."
            case .invalidCode: return "Enter the six-digit code from your authenticator."
            case .verificationInProgress: return "Staff verification is already in progress."
            }
        }
        if let error = error as? AuthError {
            switch error.errorCode {
            case .mfaVerificationFailed, .mfaChallengeExpired:
                return "That code couldn’t be verified. Try a fresh code from your authenticator."
            case .overRequestRateLimit:
                return "Too many verification attempts. Wait a moment and try again."
            default: break
            }
        }
        return "Cosign couldn’t verify Staff access. Try again."
    }
}

private enum StaffSupportVerificationService {
    typealias Identity = StaffSupportVerificationPolicy.Identity
    @MainActor private static var verificationInProgress = false

    static func factors(for identity: Identity) async throws -> [Factor] {
        let (client, session) = try await currentSession(matching: identity)
        let user = try await client.auth.user(jwt: session.accessToken)
        try requireActive(identity)
        guard user.id == identity.ownerID else { throw StaffSupportVerificationError.sessionChanged }
        return verifiedTOTP(for: user)
    }

    @MainActor static func verify(code: String, factorID: String, identity: Identity) async throws {
        guard StaffSupportVerificationPolicy.isValidCode(code) else {
            throw StaffSupportVerificationError.invalidCode
        }
        guard !verificationInProgress else { throw StaffSupportVerificationError.verificationInProgress }
        verificationInProgress = true
        defer { verificationInProgress = false }

        let (client, captured) = try await currentSession(matching: identity)
        if StaffSupportVerificationPolicy.isElevated(captured) { return }
        // Complete a due refresh before verification rotates the refresh token.
        let session = captured.expiresAt - Date().timeIntervalSince1970 < 150
            ? try await client.auth.refreshSession() : captured
        try requireActive(identity)
        guard EmailAuthService.recoveryIdentity(session) == identity else {
            throw StaffSupportVerificationError.sessionChanged
        }
        if StaffSupportVerificationPolicy.isElevated(session) { return }

        // Challenge the original Auth session. Only the isolated client sees
        // the SDK's verification write. It cannot refresh the first-factor token.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        let requests = URLSession(configuration: configuration)
        defer { requests.invalidateAndCancel() }
        let isolated = try CosignBackend.ephemeralAuthClient(session: requests)
        let pinned = try await isolated.auth.setSession(accessToken: session.accessToken, refreshToken: "")
        try requireActive(identity)
        guard EmailAuthService.recoveryIdentity(pinned) == identity else {
            throw StaffSupportVerificationError.sessionChanged
        }
        guard verifiedTOTP(for: pinned.user).contains(where: { $0.id == factorID }) else {
            throw StaffSupportVerificationError.factorUnavailable
        }

        let challenge = try await isolated.auth.mfa.challenge(params: MFAChallengeParams(factorId: factorID))
        try requireActive(identity)
        guard challenge.type == "totp", UUID(uuidString: challenge.id) != nil,
              challenge.expiresAt > Date().timeIntervalSince1970 else {
            throw StaffSupportVerificationError.factorUnavailable
        }
        let verified = try await isolated.auth.mfa.verify(params: MFAVerifyParams(
            factorId: factorID, challengeId: challenge.id, code: code
        ))
        try Task.checkCancellation()
        guard try CosignBackend.installStaffAssurance(verified, expected: identity) else {
            throw StaffSupportVerificationError.sessionChanged
        }
    }

    private static func verifiedTOTP(for user: User) -> [Factor] {
        (user.factors ?? []).filter {
            $0.factorType == "totp" && $0.status == .verified && UUID(uuidString: $0.id) != nil
        }
    }

    private static func currentSession(matching identity: Identity) async throws -> (SupabaseClient, Session) {
        try requireActive(identity)
        let client = try CosignBackend.client
        let session = try await client.auth.session
        try requireActive(identity)
        guard EmailAuthService.recoveryIdentity(session) == identity else {
            throw StaffSupportVerificationError.sessionChanged
        }
        return (client, session)
    }

    private static func requireActive(_ identity: Identity) throws {
        try Task.checkCancellation()
        guard identity.sessionID != nil, EmailAuthService.activeRecoveryIdentity == identity else {
            throw StaffSupportVerificationError.sessionChanged
        }
    }
}

struct StaffSupportAssuranceView: View {
    enum Destination {
        case support
        case casework
        case completionDisputes

        var verifyTitle: String {
            switch self {
            case .support: "Verify and open Support"
            case .casework: "Verify and open Staff tools"
            case .completionDisputes: "Verify and open disputes"
            }
        }
    }

    let appearance: CosignAppearance
    var destination: Destination = .support

    private typealias Identity = StaffSupportVerificationPolicy.Identity

    private enum SessionState: Equatable {
        case checking
        case signedOut
        case needsCode(Identity)
        case verified(Identity)
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var codeFocused: Bool
    @State private var sessionState: SessionState = .checking
    @State private var factors: [Factor]?
    @State private var factorID: String?
    @State private var factorRequest = 0
    @State private var factorError: String?
    @State private var code = ""
    @State private var verificationError: String?
    @State private var verificationTask: Task<Void, Never>?

    var body: some View {
        Group {
            if case .verified(let identity) = sessionState {
                Group {
                    switch destination {
                    case .support:
                        StaffSupportQueueView(appearance: appearance)
                    case .casework:
                        StaffReleaseCaseworkView(appearance: appearance)
                    case .completionDisputes:
                        StaffDealCompletionDisputesView(appearance: appearance)
                    }
                }
                .id(identity)
            } else {
                verificationForm
                    .navigationTitle("Staff verification")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task { await watchSession() }
        .task(id: factorRequest) { await loadFactors() }
        .task(id: scenePhase) {
            guard scenePhase == .active, let client = try? CosignBackend.client else { return }
            _ = try? await client.auth.session
            guard !Task.isCancelled else { return }
            updateState(from: client.auth.currentSession)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                code = ""
                codeFocused = false
            }
        }
        .onDisappear { clearVerificationInput() }
    }

    private var verificationForm: some View {
        Form {
            switch sessionState {
            case .checking:
                ProgressView("Checking Staff sign-in…")
            case .signedOut:
                Text("Sign in with your Staff account to continue.")
            case .needsCode(let identity):
                Section {
                    if let factorError {
                        Text(factorError)
                        Button("Reload authenticators", action: requestFactors)
                    } else if let factors {
                        if factors.isEmpty {
                            Text("Set up an authenticator for your Staff account to continue.")
                            Button("Check again", action: requestFactors)
                        } else {
                            codeFields(factors, identity: identity)
                        }
                    } else {
                        ProgressView("Checking authenticators…")
                    }
                }
            case .verified:
                EmptyView()
            }
        }
    }

    @ViewBuilder private func codeFields(_ factors: [Factor], identity: Identity) -> some View {
        if factors.count > 1 {
            Picker("Authenticator", selection: $factorID) {
                ForEach(Array(factors.enumerated()), id: \.element.id) { index, factor in
                    let name = factor.friendlyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Text(name.isEmpty ? "Authenticator \(index + 1)" : name).tag(Optional(factor.id))
                }
            }
            .disabled(verificationTask != nil)
        }
        SecureField("Six-digit authenticator code", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused($codeFocused)
            .disabled(verificationTask != nil)
            .accessibilityIdentifier("staff.support.authenticator-code")

        if let verificationError {
            Text(verificationError)
                .foregroundStyle(colorScheme == .dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
        }

        Button {
            verify(identity: identity)
        } label: {
            if verificationTask != nil { ProgressView("Verifying…") }
            else { Text(destination.verifyTitle) }
        }
        .disabled(verificationTask != nil || factorID == nil || !StaffSupportVerificationPolicy.isValidCode(code))
        .accessibilityIdentifier("staff.support.verify")
    }

    private func watchSession() async {
        guard let client = try? CosignBackend.client else {
            updateState(from: nil)
            return
        }
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            updateState(from: client.auth.currentSession)
        }
    }

    private func updateState(from session: Session?) {
        let next: SessionState
        if let session, !session.isExpired {
            let identity = EmailAuthService.recoveryIdentity(session)
            if identity.sessionID == nil { next = .signedOut }
            else if StaffSupportVerificationPolicy.isElevated(session) { next = .verified(identity) }
            else { next = .needsCode(identity) }
        } else {
            next = .signedOut
        }
        guard sessionState != next else { return }
        clearVerificationInput()
        sessionState = next
        verificationError = nil
        requestFactors()
    }

    private func requestFactors() {
        factors = nil
        factorID = nil
        factorError = nil
        factorRequest += 1
    }

    private func loadFactors() async {
        guard case .needsCode(let identity) = sessionState else { return }
        let request = factorRequest
        do {
            let available = try await StaffSupportVerificationService.factors(for: identity)
            guard !Task.isCancelled, request == factorRequest, sessionState == .needsCode(identity) else { return }
            factors = available
            factorID = available.first?.id
        } catch {
            guard !Task.isCancelled, request == factorRequest, sessionState == .needsCode(identity) else { return }
            factorError = StaffSupportVerificationError.message(for: error)
        }
    }

    private func verify(identity: Identity) {
        guard sessionState == .needsCode(identity), verificationTask == nil, let factorID,
              StaffSupportVerificationPolicy.isValidCode(code) else { return }
        let submittedCode = code
        code = ""
        codeFocused = false
        verificationError = nil
        verificationTask = Task {
            defer { verificationTask = nil }
            do {
                try await StaffSupportVerificationService.verify(code: submittedCode, factorID: factorID, identity: identity)
                guard !Task.isCancelled, scenePhase == .active, sessionState == .needsCode(identity) else { return }
                updateState(from: (try? CosignBackend.client.auth.currentSession) ?? nil)
            } catch {
                guard !Task.isCancelled, sessionState == .needsCode(identity) else { return }
                verificationError = StaffSupportVerificationError.message(for: error)
                if let error = error as? StaffSupportVerificationError, case .factorUnavailable = error {
                    requestFactors()
                }
            }
        }
    }

    private func clearVerificationInput() {
        verificationTask?.cancel()
        code = ""
        codeFocused = false
    }
}
