import PhotosUI
import SwiftUI
import Supabase
import UIKit

private func currentSupportTicketOwnerID() -> UUID? {
    guard let client = try? CosignBackend.client else { return nil }
    return client.auth.currentSession?.user.id
}

enum SupportTicketConversationRealtimePolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let refreshIntervalNanoseconds: UInt64 = 15_000_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(
        isSceneActive: Bool,
        isCancelled: Bool,
        caseAccessConfirmed: Bool
    ) -> Bool {
        isSceneActive && !isCancelled && caseAccessConfirmed
    }

    static func isOwnerScoped(viewerOwnerID: UUID?, channelOwnerID: UUID) -> Bool {
        viewerOwnerID == channelOwnerID
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool,
        caseAccessConfirmed: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed &&
            shouldListen(
                isSceneActive: isSceneActive,
                isCancelled: isCancelled,
                caseAccessConfirmed: caseAccessConfirmed
            )
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        caseAccessConfirmed: Bool,
        isLoading: Bool,
        isSending: Bool
    ) -> Bool {
        shouldListen(
            isSceneActive: isSceneActive,
            isCancelled: isCancelled,
            caseAccessConfirmed: caseAccessConfirmed
        ) && !isLoading && !isSending
    }
}

enum SupportTicketOwnerIdentityPolicy {
    static func requiresReset(
        nextOwnerID: UUID?, currentOwnerID: UUID?, loadedOwnerID: UUID?
    ) -> Bool {
        // Auth can emit a same-owner update while the list temporarily clears
        // its unverified `userID` during foreground revalidation. The loaded
        // owner remains the authority for whether cached private rows survive.
        if let loadedOwnerID, nextOwnerID == loadedOwnerID { return false }
        return nextOwnerID != currentOwnerID || nextOwnerID != loadedOwnerID
    }
}

enum SupportTicketActionCompletionPolicy {
    static func matchesOwner(expectedOwnerID: UUID, authenticatedOwnerID: UUID) -> Bool {
        expectedOwnerID == authenticatedOwnerID
    }

    static func shouldFinish(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?,
        loadedOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestOwnerID == currentOwnerID &&
            requestOwnerID == loadedOwnerID
    }
}

struct SupportTicketsView: View {
    private enum ComposeField: Hashable {
        case subject
        case message
    }

    let appearance: CosignAppearance
    let mode: SupportTicketComposeMode
    let initialTicketID: UUID?
    let linkedOwnerID: UUID?
    let showsOpenCasesOnly: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var focusedComposeField: ComposeField?
    @State private var userID: UUID?
    @State private var tickets: [SupportTicket] = []
    @State private var cursor: SupportTicketCursor?
    @State private var hasMore = false
    @State private var category: SupportTicketCategory
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var selectedScreenshot: PhotosPickerItem?
    @State private var screenshotData: Data?
    @State private var screenshotConsent = false
    @State private var screenshotLoadError: String?
    @State private var attachmentPolicyAvailable = false
    @State private var isLoadingScreenshot = false
    @State private var screenshotLoadGeneration = 0
    @State private var pendingAttachmentRestoreFailed = false
    @State private var pending: SupportTicketCreateAttempt?
    @State private var pendingRequestMode: SupportTicketComposeMode?
    @State private var pendingAttemptCleanupRequired = false
    @State private var createAttemptRestoreFailed = false
    @State private var receipt: UUID?
    @State private var isLoading = true
    @State private var isBusy = false
    @State private var createActionGeneration = 0
    @State private var historyGeneration = 0
    @State private var initializationGeneration = 0
    @State private var loadedUserID: UUID?
    @State private var notice: (text: String, isError: Bool)?
    @State private var caseHistoryError: String?
    @State private var olderCasesError: String?
    @State private var didResolveInitialTicket = false
    @State private var requestedTicketForNavigation: (ticket: SupportTicket, ownerID: UUID)?
    @State private var showingRequestedTicket = false
    @State private var requestedTicketNotice: String?

    init(
        appearance: CosignAppearance,
        mode: SupportTicketComposeMode = .contact,
        initialTicketID: UUID? = nil,
        linkedOwnerID: UUID? = nil,
        showsOpenCasesOnly: Bool = false
    ) {
        self.appearance = appearance
        self.mode = mode
        self.initialTicketID = initialTicketID
        self.linkedOwnerID = linkedOwnerID
        self.showsOpenCasesOnly = showsOpenCasesOnly
        _category = State(initialValue: mode == .bugReport ? .technical : .account)
    }

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var actionFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var actionForeground: Color { dark ? CosignTheme.darkCanvas : .white }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var stacksControls: Bool {
        horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
    }
    private var shouldPinKeyboardActions: Bool {
        !showsOpenCasesOnly && focusedComposeField != nil && userID != nil && !createAttemptRestoreFailed
            && (pendingRequestMode == nil || pendingRequestMode == mode)
    }
    private var pageTitle: String {
        if showsOpenCasesOnly { return "Open support cases" }
        return mode == .bugReport ? "Report a bug" : "Contact support"
    }
    private var pageDetail: String {
        if showsOpenCasesOnly { return "Follow up on the cases that are still open." }
        return mode == .bugReport
            ? "Tell us what happened and what you expected."
            : "Ask a question or follow up on a case."
    }
    private var normalizedBody: String { bodyText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var normalizedSubject: String {
        if mode == .contact { return subject.trimmingCharacters(in: .whitespacesAndNewlines) }
        let summary = String(normalizedBody.prefix(120))
        return "Bug: \(summary)"
    }

    private func supportCardSurface(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Group {
            if dark {
                shape.fill(CosignTheme.darkSurface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            shape.strokeBorder(
                CosignTheme.contentBorderStyle(isDark: dark),
                lineWidth: 1
            )
        }
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CosignWorkspacePageHeading(
                        title: pageTitle,
                        detail: pageDetail,
                        isDark: dark
                    )

                    if !SupportTicketsAvailability.ready {
                        unavailablePanel
                    } else if isLoading && userID == nil {
                        ProgressView("Checking your account…")
                            .tint(accent)
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else if userID == nil || currentSupportTicketOwnerID() != userID ||
                                (linkedOwnerID != nil && linkedOwnerID != userID) {
                        accountRequiredPanel
                    } else {
                        if let requestedTicketNotice {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(requestedTicketNotice)
                                    .font(.subheadline).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityAddTraits(.updatesFrequently)
                                if !didResolveInitialTicket {
                                    Button("Retry opening this case") { Task { await refresh() } }
                                        .frame(minHeight: 44)
                                }
                            }
                        }
                        if !showsOpenCasesOnly {
                            privacyNote
                            if createAttemptRestoreFailed {
                                createAttemptRestoreCard
                            } else if let pendingRequestMode, pendingRequestMode != mode {
                                pendingRequestModeCard(pendingRequestMode)
                            } else {
                                composeForm
                            }
                            if let receipt { receiptPanel(receipt) }
                        }
                        if mode == .contact || showsOpenCasesOnly { caseHistory }
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 18).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if shouldPinKeyboardActions {
                VStack(alignment: .leading, spacing: 8) {
                    if let composeValidationHint {
                        Text(composeValidationHint)
                            .font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    composeActions
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(canvas)
                .overlay(alignment: .top) {
                    Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                }
            }
        }
        .onChange(of: selectedScreenshot) { _, item in
            Task { await loadScreenshot(item) }
        }
        .navigationDestination(isPresented: $showingRequestedTicket) {
            if let requestedTicketForNavigation,
               currentSupportTicketOwnerID() == requestedTicketForNavigation.ownerID {
                SupportTicketConversationView(
                    ticket: requestedTicketForNavigation.ticket, appearance: appearance,
                    expectedOwnerID: requestedTicketForNavigation.ownerID
                )
            } else {
                Text("That support case isn’t available in your account.")
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .navigationTitle("Support")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedComposeField == .subject {
                    Button("Next") { focusedComposeField = .message }
                        .accessibilityHint("Moves to the support message")
                }
                Spacer()
                Button("Done") { focusedComposeField = nil }
                    .accessibilityIdentifier("support.compose.keyboard-done")
            }
        }
        .task { await initialize() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, userID != nil else { return }
            Task { await initialize() }
        }
    }

    private var privacyNote: some View {
        Label("Don’t include passwords or payment or tax details.",
              systemImage: "lock.shield")
            .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private var composeForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode == .bugReport ? "What happened?" : "Your message")
                .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            if mode == .contact {
                Picker("Category", selection: $category) {
                    ForEach(SupportTicketCategory.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu).disabled(isBusy || pending != nil)
                if category == .moderationAppeal {
                    Text("Include the moderation action you’re appealing and its case reference, if available.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(category == .moderationAppeal ? "Decision you’re appealing" : "Subject")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                TextField(category == .moderationAppeal
                    ? "For example, an account restriction" : "A short description", text: $subject)
                    .textFieldStyle(.plain).padding(13)
                    .foregroundStyle(ink)
                    .background(canvas, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    .focused($focusedComposeField, equals: .subject)
                    .submitLabel(.next)
                    .onSubmit { focusedComposeField = .message }
                    .disabled(isBusy || pending != nil)
                .accessibilityLabel(category == .moderationAppeal
                    ? "Decision you’re appealing" : "Subject")
                .accessibilityIdentifier("support.compose.subject")
                HStack {
                    Text("5–140 characters")
                    Spacer(minLength: 8)
                    Text("\(normalizedSubject.unicodeScalars.count)/140")
                        .accessibilityLabel("Subject length")
                        .accessibilityValue("\(normalizedSubject.unicodeScalars.count) of 140 characters")
                }
                .font(.caption).foregroundStyle(muted)
            }
            TextEditor(text: $bodyText)
                .frame(minHeight: 155).scrollContentBackground(.hidden).foregroundStyle(ink)
                .focused($focusedComposeField, equals: .message)
                .padding(8).background(canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                .disabled(isBusy || pending != nil)
                .accessibilityLabel(mode == .bugReport ? "Bug report details"
                    : category == .moderationAppeal ? "Appeal details" : "Support message")
                .accessibilityHint("Up to 4,000 characters")
                .accessibilityIdentifier("support.compose.message")
                .overlay(alignment: .topLeading) {
                    if bodyText.isEmpty {
                        Text(mode == .bugReport ? "What were you doing when it happened?"
                            : category == .moderationAppeal
                                ? "Why do you think this decision should be reviewed?"
                                : "What do you need help with?")
                            .font(.body)
                            .foregroundStyle(muted.opacity(0.8))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
            if mode == .bugReport, attachmentPolicyAvailable {
                screenshotComposer
            }
            if let composeValidationHint {
                Text(composeValidationHint)
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if focusedComposeField == nil {
                composeActions
            }
            if let notice {
                Text(notice.text).font(.footnote.weight(.semibold))
                    .foregroundStyle(notice.isError ? errorInk : successInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var screenshotComposer: some View {
        let screenshotIsSelected = screenshotData != nil
        let screenshotByteCount = screenshotData?.count ?? 0
        return VStack(alignment: .leading, spacing: 9) {
            PhotosPicker(selection: $selectedScreenshot, matching: .images) {
                Label(screenshotIsSelected ? "Change screenshot" : "Add a screenshot",
                      systemImage: "photo")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(accent)
            .disabled(isBusy || pending != nil || isLoadingScreenshot)
            .accessibilityHint("Choose one image to include with this bug report")

            if isLoadingScreenshot {
                ProgressView("Preparing image…").font(.caption).tint(accent)
            } else if screenshotData != nil {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        screenshotReadyLabel(byteCount: screenshotByteCount)
                        removeScreenshotButton
                    }
                } else {
                    HStack(spacing: 8) {
                        screenshotReadyLabel(byteCount: screenshotByteCount)
                        Spacer(minLength: 4)
                        removeScreenshotButton
                    }
                }
            }

            Button {
                screenshotConsent.toggle()
            } label: {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: screenshotConsent ? "checkmark.square.fill" : "square")
                        .foregroundStyle(screenshotConsent ? accent : muted)
                    Text("I agree to send this screenshot to Cosign Support.")
                    .font(.caption).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(screenshotConsent ? "Selected" : "Not selected")
            .disabled(screenshotData == nil || isBusy || pending != nil)

            Text("One image, up to 2 MB. Remove passwords, payment details, or anything private before sending.")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(supportCardSurface(radius: 13))
    }

    private func screenshotReadyLabel(byteCount: Int) -> some View {
        Label("Screenshot ready · \(ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file))",
              systemImage: "checkmark.circle.fill")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }

    private var removeScreenshotButton: some View {
        Button("Remove") {
            selectedScreenshot = nil
            screenshotData = nil
            screenshotConsent = false
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(accent)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .disabled(isBusy || pending != nil)
    }

    @ViewBuilder
    private var composeActions: some View {
        let count = (pending?.body ?? bodyText).unicodeScalars.count
        if stacksControls {
            VStack(alignment: .leading, spacing: 10) {
                messageCount(count)
                submitButton.frame(maxWidth: .infinity)
            }
        } else {
            HStack {
                messageCount(count)
                Spacer(minLength: 8)
                submitButton
            }
        }
    }

    private func messageCount(_ count: Int) -> some View {
        Text("\(count)/4,000")
            .font(.caption).foregroundStyle(muted)
            .accessibilityLabel("Message length")
            .accessibilityValue("\(count) of 4,000 characters")
    }

    private var submitButton: some View {
        Button(buttonTitle) {
            if pendingAttemptCleanupRequired {
                retryPendingAttemptCleanup()
            } else {
                Task { await submit() }
            }
        }
            .font(.subheadline.weight(.bold))
            .frame(minWidth: stacksControls ? 0 : 150, maxWidth: stacksControls ? .infinity : nil,
                   minHeight: 48)
            .foregroundStyle(actionForeground).background(actionFill, in: Capsule())
            .disabled(isBusy || !canSubmit)
            .accessibilityHint(submitButtonHint)
        .accessibilityIdentifier("support.compose.send")
    }

    @MainActor
    private func loadScreenshot(_ item: PhotosPickerItem?) async {
        screenshotLoadGeneration += 1
        let generation = screenshotLoadGeneration
        screenshotLoadError = nil
        guard let item else {
            screenshotData = nil
            screenshotConsent = false
            isLoadingScreenshot = false
            return
        }
        isLoadingScreenshot = true
        do {
            guard let source = try await item.loadTransferable(type: Data.self) else {
                throw SupportTicketAttachmentError.invalidImage
            }
            let jpeg = try SupportTicketAttachmentImage.jpeg(from: source)
            guard generation == screenshotLoadGeneration else { return }
            screenshotData = jpeg
            screenshotConsent = false
        } catch {
            guard generation == screenshotLoadGeneration else { return }
            screenshotData = nil
            screenshotConsent = false
            screenshotLoadError = "Couldn’t prepare that image. Choose a smaller screenshot and try again."
        }
        if generation == screenshotLoadGeneration { isLoadingScreenshot = false }
    }

    private var submitButtonHint: String {
        if pendingAttemptCleanupRequired {
            return "Clears the rejected saved draft so you can edit and send it again."
        }
        if pending != nil {
            return "Checks this saved request without creating a second case."
        }
        return mode == .bugReport ? "Sends your report to support." : "Sends your message to support."
    }

    private var buttonTitle: String {
        if isBusy { return "Sending…" }
        if pendingAttemptCleanupRequired { return "Retry draft cleanup" }
        if pending != nil { return "Check submission" }
        return mode == .bugReport ? "Submit report" : "Send to support"
    }

    private var canSubmit: Bool {
        if pending != nil {
            guard !pendingAttachmentRestoreFailed, !isLoadingScreenshot else { return false }
            return pending?.attachmentRequestID == nil || screenshotData != nil
        }
        guard !isLoadingScreenshot, !pendingAttachmentRestoreFailed else { return false }
        if screenshotData != nil && !screenshotConsent { return false }
        return normalizedBody.unicodeScalars.count >= 10
            && normalizedBody.unicodeScalars.count <= 4000
            && normalizedSubject.unicodeScalars.count >= 5
            && normalizedSubject.unicodeScalars.count <= 140
    }

    private var composeValidationHint: String? {
        if pendingAttachmentRestoreFailed {
            return "The screenshot for this saved request is unavailable. The original request is preserved to prevent a duplicate."
        }
        guard pending == nil else { return nil }
        if isLoadingScreenshot { return "Preparing screenshot…" }
        if screenshotData != nil && !screenshotConsent {
            return "Confirm that Cosign Support may receive this screenshot."
        }
        if let screenshotLoadError { return screenshotLoadError }
        let bodyCount = normalizedBody.unicodeScalars.count
        let subjectCount = normalizedSubject.unicodeScalars.count
        if mode == .contact && subjectCount < 5 {
            return "Add a subject of at least 5 characters."
        }
        if subjectCount > 140 {
            return "Shorten the subject to 140 characters."
        }
        if bodyCount < 10 {
            return "Add at least 10 characters to your message."
        }
        if bodyCount > 4000 {
            return "Keep your message under 4,000 characters."
        }
        return nil
    }

    private var caseHistory: some View {
        let visibleCases = showsOpenCasesOnly ? tickets.filter { $0.status != .resolved } : tickets
        return VStack(alignment: .leading, spacing: 12) {
            caseHistoryHeader
            if let caseHistoryError {
                VStack(alignment: .leading, spacing: 7) {
                    Label(caseHistoryError, systemImage: "exclamationmark.circle")
                        .font(.subheadline).foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(isLoading ? "Loading…" : "Try again") {
                        Task { await refresh() }
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .foregroundStyle(accent)
                    .disabled(isBusy || isLoading)
                    .accessibilityHint("Retry loading your support cases")
                }
                .accessibilityElement(children: .contain)
            }
            if visibleCases.isEmpty {
                if isLoading && caseHistoryError == nil {
                    Text("Loading cases…")
                        .font(.subheadline).foregroundStyle(muted).padding(.vertical, 12)
                } else if caseHistoryError == nil {
                    Text(showsOpenCasesOnly
                         ? (hasMore ? "Load older cases to keep checking for open cases." : "No open support cases.")
                         : "No support cases yet.")
                        .font(.subheadline).foregroundStyle(muted).padding(.vertical, 12)
                }
            } else if let historyOwnerID = loadedUserID,
                      historyOwnerID == currentSupportTicketOwnerID() {
                ForEach(visibleCases) { ticket in
                    VStack(spacing: 0) {
                        NavigationLink {
                            SupportTicketConversationView(
                                ticket: ticket, appearance: appearance, expectedOwnerID: historyOwnerID
                            )
                        } label: {
                            ticketRow(ticket)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("support.case.\(ticket.ticket_id.uuidString.lowercased())")
                        if ticket.ticket_id != visibleCases.last?.ticket_id {
                            Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                        }
                    }
                }
            }
            if isLoading && !visibleCases.isEmpty {
                ProgressView("Updating cases…")
                    .tint(accent).font(.caption).padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
            }
            if let olderCasesError {
                Label(olderCasesError, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
            if hasMore {
                Button(isLoading ? "Loading…" : olderCasesError == nil ? "Load older cases" : "Try again") {
                    Task { await refresh(before: cursor, append: true) }
                }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(accent)
                .disabled(isLoading || isBusy)
                .accessibilityHint("Load older support cases")
            }
        }
        .padding(.top, 7).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
        }
    }

    @ViewBuilder
    private var caseHistoryHeader: some View {
        if showsOpenCasesOnly {
            caseRefreshButton
        } else if stacksControls {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your cases").font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                caseRefreshButton
            }
        } else {
            HStack {
                Text("Your cases").font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                caseRefreshButton
            }
        }
    }

    @ViewBuilder
    private var caseRefreshButton: some View {
        if caseHistoryError == nil {
            Button("Refresh") { Task { await refresh() } }
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                .foregroundStyle(accent)
                .disabled(isBusy || isLoading)
        }
    }

    private func ticketRow(_ ticket: SupportTicket) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if stacksControls {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ticket.subject).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ticket.status.title).font(.caption.weight(.semibold)).foregroundStyle(accent)
                }
            } else {
                HStack(alignment: .top) {
                    Text(ticket.subject).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(ticket.status.title).font(.caption.weight(.semibold)).foregroundStyle(accent)
                }
            }
            Text("Case \(reference(ticket.ticket_id)) · \(ticket.category.title) · Updated \(date(ticket.updated_at))")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Open this private support conversation")
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("In-app support cases aren’t available yet.").font(.headline).foregroundStyle(ink)
            Text("Email and push support are off while setup and acceptance are pending. Your message hasn’t been sent.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(supportCardSurface(radius: 18))
    }

    private var accountRequiredPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to contact support").font(.headline).foregroundStyle(ink)
            Text("Sign in to view your private cases.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if let notice {
                Text(notice.text).font(.footnote).foregroundStyle(notice.isError ? errorInk : muted)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.updatesFrequently)
            }
            Button("Try again") { Task { await initialize() } }
                .font(.subheadline.weight(.semibold)).frame(minWidth: 110, minHeight: 44)
                .foregroundStyle(accent)
                .disabled(isLoading)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(supportCardSurface(radius: 18))
    }

    private var createAttemptRestoreCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Couldn't restore your pending request.")
                .font(.headline).foregroundStyle(ink)
            Text("Retry before sending another message.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button(isLoading ? "Checking…" : "Try again") { Task { await initialize() } }
                .font(.subheadline.weight(.semibold)).frame(minWidth: 110, minHeight: 44)
                .foregroundStyle(accent).disabled(isLoading || isBusy)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(supportCardSurface(radius: 18))
        .accessibilityElement(children: .contain)
    }

    private func pendingRequestModeCard(_ pendingMode: SupportTicketComposeMode) -> some View {
        let destinationTitle = pendingMode == .bugReport ? "Report a bug" : "Contact support"
        return VStack(alignment: .leading, spacing: 9) {
            Text("A previous request still needs confirmation.")
                .font(.headline).foregroundStyle(ink)
            Text("Continue the same request in \(destinationTitle) before sending another.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                SupportTicketsView(appearance: appearance, mode: pendingMode)
            } label: {
                Label("Continue previous request", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .foregroundStyle(accent)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(supportCardSurface(radius: 18))
        .accessibilityElement(children: .contain)
    }

    private func receiptPanel(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(mode == .bugReport ? "Report submitted" : "Message sent")
                .font(.headline).foregroundStyle(ink)
            Text("Case \(reference(id)). Replies appear here.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if mode == .bugReport {
                NavigationLink {
                    SupportTicketsView(appearance: appearance)
                } label: {
                    Label("View your cases", systemImage: "text.bubble")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .foregroundStyle(accent)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(CosignTheme.selectionSurface(isDark: dark), in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .contain).accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor
    private func initialize() async {
        initializationGeneration += 1
        let request = initializationGeneration
        historyGeneration += 1
        isLoading = true
        userID = nil
        createAttemptRestoreFailed = false
        guard SupportTicketsAvailability.ready else {
            if request == initializationGeneration { isLoading = false }
            return
        }
        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            let actorID = session.user.id
            guard !Task.isCancelled, request == initializationGeneration else { return }
            guard !showsOpenCasesOnly || linkedOwnerID == actorID,
                  linkedOwnerID == nil || (linkedOwnerID == actorID && currentSupportTicketOwnerID() == actorID) else {
                notice = ("That support case isn’t available in your account.", true)
                isLoading = false
                return
            }
            if loadedUserID != actorID {
                tickets = []
                cursor = nil
                hasMore = false
                pending = nil
                pendingRequestMode = nil
                pendingAttemptCleanupRequired = false
                category = mode == .bugReport ? .technical : .account
                subject = ""
                bodyText = ""
                selectedScreenshot = nil
                screenshotData = nil
                screenshotConsent = false
                screenshotLoadError = nil
                pendingAttachmentRestoreFailed = false
                attachmentPolicyAvailable = false
                receipt = nil
                notice = nil
                caseHistoryError = nil
                olderCasesError = nil
            }
            userID = actorID
            loadedUserID = actorID
            if showsOpenCasesOnly {
                await refresh()
                return
            }
            do {
                attachmentPolicyAvailable = try await SupportTicketsService
                    .supportAttachmentsAvailable(expectedOwnerID: actorID)
            } catch {
                // Missing migration, provider outage, or unconfigured retention
                // all keep screenshot uploads unavailable.
                attachmentPolicyAvailable = false
            }
            guard request == initializationGeneration else { return }
            do {
                if let saved = try SupportTicketAttemptStore.loadCreate(userID: actorID) {
                    if saved.composeMode == mode {
                        let cleanupStillNeeded = pendingAttemptCleanupRequired
                            && pending?.requestID == saved.requestID
                        pending = saved
                        pendingRequestMode = nil
                        pendingAttemptCleanupRequired = cleanupStillNeeded
                        category = saved.category
                        subject = saved.subject
                        bodyText = saved.body
                        if let attachmentID = saved.attachmentRequestID {
                            do {
                                screenshotData = try SupportTicketAttachmentStore.load(
                                    userID: actorID, requestID: attachmentID
                                )
                                screenshotConsent = true
                                pendingAttachmentRestoreFailed = false
                            } catch {
                                screenshotData = nil
                                pendingAttachmentRestoreFailed = true
                            }
                        } else {
                            screenshotData = nil
                            screenshotConsent = false
                            pendingAttachmentRestoreFailed = false
                        }
                        notice = ("Your last request may have reached support. Check the submission before sending another.", false)
                    } else {
                        pending = nil
                        pendingRequestMode = saved.composeMode
                        pendingAttemptCleanupRequired = false
                        category = mode == .bugReport ? .technical : .account
                        subject = ""
                        bodyText = ""
                        screenshotData = nil
                        screenshotConsent = false
                        pendingAttachmentRestoreFailed = false
                        notice = nil
                    }
                } else {
                    pending = nil
                    pendingRequestMode = nil
                    pendingAttemptCleanupRequired = false
                    pendingAttachmentRestoreFailed = false
                }
            } catch {
                createAttemptRestoreFailed = true
                pendingAttemptCleanupRequired = false
                notice = ("Couldn't restore a pending request. Retry before sending another.", true)
            }
            await refresh()
        } catch {
            guard request == initializationGeneration else { return }
            userID = nil
            notice = ("Couldn’t load your cases. Check your connection and retry.", true)
            isLoading = false
        }
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard SupportTicketOwnerIdentityPolicy.requiresReset(
                nextOwnerID: nextOwnerID,
                currentOwnerID: userID,
                loadedOwnerID: loadedUserID
            ) else {
                // Restore a temporarily cleared auth context without discarding
                // the same account's visible cases or in-progress compose text.
                if userID != nextOwnerID { await initialize() }
                continue
            }

            // Invalidate list/create work and clear account-specific content as
            // soon as Auth reports a different owner, before another request runs.
            initializationGeneration += 1
            historyGeneration += 1
            createActionGeneration += 1
            userID = nil
            loadedUserID = nil
            tickets = []
            cursor = nil
            hasMore = false
            pending = nil
            pendingRequestMode = nil
            pendingAttemptCleanupRequired = false
            createAttemptRestoreFailed = false
            selectedScreenshot = nil
            screenshotData = nil
            screenshotConsent = false
            screenshotLoadError = nil
            pendingAttachmentRestoreFailed = false
            attachmentPolicyAvailable = false
            receipt = nil
            category = mode == .bugReport ? .technical : .account
            subject = ""
            bodyText = ""
            focusedComposeField = nil
            isBusy = false
            notice = nil
            caseHistoryError = nil
            olderCasesError = nil
            didResolveInitialTicket = false
            requestedTicketForNavigation = nil
            showingRequestedTicket = false
            requestedTicketNotice = nil
            isLoading = nextOwnerID != nil

            if nextOwnerID != nil {
                await initialize()
            } else {
                isLoading = false
            }
        }
    }

    @MainActor
    private func refresh(before: SupportTicketCursor? = nil, append: Bool = false) async {
        guard let expectedUserID = userID, loadedUserID == userID else { return }
        let context = initializationGeneration
        historyGeneration += 1
        let request = historyGeneration
        if append {
            olderCasesError = nil
        } else {
            caseHistoryError = nil
        }
        isLoading = true
        defer { if request == historyGeneration { isLoading = false } }
        async let initialRoute: Void = resolveInitialTicketIfNeeded(
            expectedUserID: expectedUserID, context: context, request: request
        )
        do {
            let page = try await SupportTicketsService.listMine(
                expectedOwnerID: expectedUserID, before: append ? before : nil
            )
            guard request == historyGeneration, context == initializationGeneration,
                  self.userID == expectedUserID, loadedUserID == expectedUserID else { return }
            if append {
                var known = Set(tickets.map(\.ticket_id))
                tickets.append(contentsOf: page.items.filter { known.insert($0.ticket_id).inserted })
            } else {
                tickets = page.items
            }
            cursor = page.nextCursor
            hasMore = page.hasMore
            caseHistoryError = nil
            olderCasesError = nil
        } catch let error as SupportTicketServiceError {
            guard request == historyGeneration, context == initializationGeneration,
                  self.userID == expectedUserID, loadedUserID == expectedUserID else { return }
            if append {
                olderCasesError = error.userMessage
            } else {
                caseHistoryError = error.userMessage
                // Keep cases already loaded for this signed-in account visible
                // when a background refresh fails. A first-load failure still
                // shows the same retry state because there are no cached cases.
            }
        } catch {
            guard request == historyGeneration, context == initializationGeneration,
                  self.userID == expectedUserID, loadedUserID == expectedUserID else { return }
            if append {
                olderCasesError = "Couldn’t load older cases."
            } else {
                caseHistoryError = "Couldn’t load cases."
                // Preserve the current account's loaded cases on transient errors.
            }
        }
        await initialRoute
    }

    @MainActor
    private func resolveInitialTicketIfNeeded(expectedUserID: UUID, context: Int, request: Int) async {
        guard !didResolveInitialTicket, let initialTicketID,
              linkedOwnerID == nil || linkedOwnerID == expectedUserID,
              request == historyGeneration, !Task.isCancelled,
              isCurrentContext(context, userID: expectedUserID) else { return }
        do {
            let ticket = try await SupportTicketsService.mine(ticketID: initialTicketID, expectedOwnerID: expectedUserID)
            guard request == historyGeneration, !Task.isCancelled,
                  isCurrentContext(context, userID: expectedUserID),
                  currentSupportTicketOwnerID() == expectedUserID else { return }
            didResolveInitialTicket = true
            guard let ticket else {
                requestedTicketNotice = "That support case isn’t available in your account."
                return
            }
            requestedTicketForNavigation = (ticket, expectedUserID)
            showingRequestedTicket = true
            requestedTicketNotice = nil
        } catch {
            guard request == historyGeneration, !Task.isCancelled,
                  isCurrentContext(context, userID: expectedUserID),
                  currentSupportTicketOwnerID() == expectedUserID else { return }
            requestedTicketNotice = "Couldn’t load that support case."
        }
    }

    @MainActor
    private func submit() async {
        guard !showsOpenCasesOnly, !isBusy, !pendingAttemptCleanupRequired, canSubmit, let userID else { return }
        let context = initializationGeneration
        guard loadedUserID == userID else { return }
        focusedComposeField = nil
        let attempt: SupportTicketCreateAttempt
        if let pending {
            if pending.attachmentRequestID != nil && screenshotData == nil {
                notice = ("The screenshot for this saved request could not be restored. The request remains saved; no duplicate was sent.", true)
                return
            }
            attempt = pending
        } else {
            let attachmentRequestID = screenshotData == nil ? nil : UUID()
            if screenshotData != nil && !screenshotConsent {
                notice = ("Confirm that Cosign Support may receive this screenshot, or remove it.", true)
                return
            }
            if let attachmentRequestID, let screenshotData {
                do {
                    try SupportTicketAttachmentStore.save(
                        screenshotData, userID: userID, requestID: attachmentRequestID
                    )
                } catch {
                    notice = ("Couldn’t securely save the screenshot for this report. Nothing was sent.", true)
                    return
                }
            }
            attempt = SupportTicketCreateAttempt(
                requestID: UUID(), category: category,
                subject: normalizedSubject, body: normalizedBody,
                clientVersion: SupportTicketsAvailability.clientVersion,
                composeMode: mode,
                attachmentRequestID: attachmentRequestID
            )
            do {
                try SupportTicketAttemptStore.saveCreate(attempt, userID: userID)
                pending = attempt
                pendingAttemptCleanupRequired = false
            } catch {
                if let attachmentRequestID {
                    try? SupportTicketAttachmentStore.clear(
                        userID: userID, requestID: attachmentRequestID
                    )
                }
                notice = ("Couldn’t save this message; nothing was sent. Try again.", true)
                return
            }
        }
        createActionGeneration += 1
        let action = createActionGeneration
        isBusy = true
        notice = nil
        defer {
            if SupportTicketActionCompletionPolicy.shouldFinish(
                requestGeneration: action,
                currentGeneration: createActionGeneration,
                requestOwnerID: userID,
                currentOwnerID: self.userID,
                loadedOwnerID: loadedUserID
            ) {
                isBusy = false
            }
        }
        do {
            guard isCurrentContext(context, userID: userID) else { return }
            let result = try await SupportTicketsService.create(attempt, expectedOwnerID: userID)
            guard isCurrentContext(context, userID: userID) else { return }
            receipt = result.ticket_id
            if let attachmentRequestID = attempt.attachmentRequestID {
                do {
                    let image = try SupportTicketAttachmentStore.load(
                        userID: userID, requestID: attachmentRequestID
                    )
                    try await SupportTicketsService.attachScreenshot(
                        image,
                        ticketID: result.ticket_id,
                        requestID: attachmentRequestID,
                        consented: true,
                        expectedOwnerID: userID
                    )
                    guard isCurrentContext(context, userID: userID) else { return }
                    try SupportTicketAttachmentStore.clear(
                        userID: userID, requestID: attachmentRequestID
                    )
                } catch {
                    guard isCurrentContext(context, userID: userID) else { return }
                    pending = attempt
                    notice = ("Your report reached support, but the screenshot didn’t attach. Tap Check submission to retry.", true)
                    await refresh()
                    return
                }
            }
            do {
                try SupportTicketAttemptStore.clearCreate(userID: userID)
                pending = nil
                pendingAttemptCleanupRequired = false
                subject = ""
                bodyText = ""
                selectedScreenshot = nil
                screenshotData = nil
                screenshotConsent = false
                screenshotLoadError = nil
                pendingAttachmentRestoreFailed = false
                notice = nil
            } catch {
                // Keep the idempotent attempt available so a later retry can
                // confirm the same ticket and finish local cleanup.
                pending = attempt
                pendingAttemptCleanupRequired = true
                notice = ("Support received your request. Tap Check submission to finish.", false)
            }
            await refresh()
        } catch let error as SupportTicketServiceError {
            guard isCurrentContext(context, userID: userID) else { return }
            if error.shouldDiscardAttempt {
                do {
                    if let attachmentRequestID = attempt.attachmentRequestID {
                        try SupportTicketAttachmentStore.clear(
                            userID: userID, requestID: attachmentRequestID
                        )
                    }
                    try SupportTicketAttemptStore.clearCreate(userID: userID)
                } catch {
                    pending = attempt
                    pendingAttemptCleanupRequired = true
                    notice = ("This request wasn’t accepted. Clear its saved draft before trying again.", true)
                    return
                }
                pending = nil
                pendingAttemptCleanupRequired = false
            }
            notice = (createErrorMessage(error), true)
        } catch {
            guard isCurrentContext(context, userID: userID) else { return }
            notice = (createErrorMessage(.retryable), true)
        }
    }

    @MainActor
    private func retryPendingAttemptCleanup() {
        guard pendingAttemptCleanupRequired,
              let ownerID = userID,
              loadedUserID == ownerID,
              let attempt = pending else { return }

        do {
            if let attachmentRequestID = attempt.attachmentRequestID {
                try SupportTicketAttachmentStore.clear(
                    userID: ownerID, requestID: attachmentRequestID
                )
            }
            try SupportTicketAttemptStore.clearCreate(userID: ownerID)
            guard userID == ownerID, loadedUserID == ownerID,
                  pending?.requestID == attempt.requestID else { return }
            pending = nil
            pendingAttemptCleanupRequired = false
            notice = ("Draft cleared. You can edit it and send again.", false)
        } catch {
            guard userID == ownerID, loadedUserID == ownerID,
                  pending?.requestID == attempt.requestID else { return }
            notice = ("Couldn’t clear the saved draft. Try again before sending another request.", true)
        }
    }

    private func createErrorMessage(_ error: SupportTicketServiceError) -> String {
        switch error {
        case .invalidInput:
            "Check the message details and try again."
        case .invalidResult, .retryable:
            "We couldn’t confirm whether support received this request. Tap Check submission to retry it."
        case .conflict:
            "Support changed while you were sending this. Refresh your cases and try again."
        case .unavailable, .signedInAccountChanged:
            error.userMessage
        }
    }

    private func isCurrentContext(_ context: Int, userID expectedUserID: UUID) -> Bool {
        context == initializationGeneration
            && userID == expectedUserID
            && loadedUserID == expectedUserID
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    private func reference(_ id: UUID) -> String { String(id.uuidString.prefix(8)).uppercased() }

    private func date(_ value: String) -> String {
        guard let parsed = parseDate(value) else { return "time unavailable" }
        return parsed.formatted(date: .abbreviated, time: .shortened)
    }
}

struct SupportTicketConversationView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var replyFieldFocused: Bool
    @State private var ticket: SupportTicket
    @State private var userID: UUID?
    @State private var loadedUserID: UUID?
    @State private var caseAccessConfirmed = false
    @State private var messages: [SupportTicketMessage] = []
    @State private var attachments: [SupportTicketAttachmentPreview] = []
    @State private var cursor: SupportTicketMessageCursor?
    @State private var hasMore = false
    @State private var pending: SupportTicketReplyAttempt?
    @State private var pendingOwnerReview: SupportTicketOwnerReviewAttempt?
    @State private var replyAttemptRestoreFailed = false
    @State private var ownerReviewAttemptRestoreFailed = false
    @State private var replyText = ""
    @State private var loading = true
    @State private var busy = false
    @State private var replyActionGeneration = 0
    @State private var ownerReviewActionGeneration = 0
    @State private var ticketRefreshFailed = false
    @State private var identityGeneration = 0
    @State private var messageGeneration = 0
    @State private var ticketRefreshGeneration = 0
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshPending = false
    @State private var realtimeRefreshInFlight = false
    @State private var realtimeDebounceTask: Task<Void, Never>?
    @State private var notice: (text: String, isError: Bool)?
    @State private var conversationLoadError: String?
    @State private var earlierMessagesError: String?
    let appearance: CosignAppearance

    private let expectedOwnerID: UUID

    init(ticket: SupportTicket, appearance: CosignAppearance, expectedOwnerID: UUID) {
        _ticket = State(initialValue: ticket)
        self.appearance = appearance
        self.expectedOwnerID = expectedOwnerID
    }

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var actionFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var actionForeground: Color { dark ? CosignTheme.darkCanvas : .white }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var realtimeTaskKey: String {
        "\(ticket.ticket_id.uuidString.lowercased()):\(loadedUserID?.uuidString.lowercased() ?? "signed-out"):\(caseAccessConfirmed):\(scenePhase == .active):\(realtimeConnectionGeneration)"
    }
    private var stacksControls: Bool {
        horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
    }
    private var normalizedReply: String { replyText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var refreshingCase: Bool { loading || realtimeRefreshInFlight }
    private var requiresReplyRefresh: Bool { ticketRefreshFailed || conversationLoadError != nil }

    private func supportCardSurface(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Group {
            if dark {
                shape.fill(CosignTheme.darkSurface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            shape.strokeBorder(
                CosignTheme.contentBorderStyle(isDark: dark),
                lineWidth: 1
            )
        }
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let userID, userID == loadedUserID, currentSupportTicketOwnerID() == userID, caseAccessConfirmed {
                        Text("Case \(reference(ticket.ticket_id))")
                            .font(.caption.weight(.bold)).tracking(1).foregroundStyle(accent)
                        Text(ticket.subject).font(.title.weight(.bold))
                            .tracking(-0.5).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                        if stacksControls {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ticket.category.title).font(.caption.weight(.semibold)).foregroundStyle(muted)
                                Text(ticket.status.title).font(.caption.weight(.bold)).foregroundStyle(accent)
                            }
                        } else {
                            HStack {
                                Text(ticket.category.title).font(.caption.weight(.semibold)).foregroundStyle(muted)
                                Spacer()
                                Text(ticket.status.title).font(.caption.weight(.bold)).foregroundStyle(accent)
                            }
                        }
                        ownerReviewPanel
                        conversation
                        if replyAttemptRestoreFailed {
                            replyAttemptRestoreCard
                        } else {
                            replyComposer
                        }
                    } else if loading {
                        ProgressView("Checking access to this case…")
                            .tint(accent).frame(maxWidth: .infinity, minHeight: 150)
                    } else {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(conversationLoadError ?? "Sign in to view this support case.")
                                .font(.subheadline).foregroundStyle(conversationLoadError == nil ? muted : errorInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Try again") { Task { await initialize() } }
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                                .foregroundStyle(accent).disabled(busy)
                                .accessibilityHint("Check access to this support case again")
                        }
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 16).padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .navigationTitle("Support case")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { replyFieldFocused = false }
                    .accessibilityIdentifier("support.reply.keyboard-done")
            }
        }
        .task { await initialize() }
        .task { await watchAuthChanges() }
        .task(id: realtimeTaskKey) { await watchRealtimeUpdates() }
        .task(id: realtimeTaskKey) { await refreshWhileActive() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await resume() }
        }
        .onChange(of: loading) { _, isLoading in
            guard !isLoading else { return }
            Task { await flushPendingRealtimeRefresh() }
        }
        .onChange(of: busy) { _, isBusy in
            guard !isBusy else { return }
            Task { await flushPendingRealtimeRefresh() }
        }
        .onChange(of: realtimeRefreshInFlight) { _, isRefreshing in
            guard !isRefreshing else { return }
            Task { await flushPendingRealtimeRefresh() }
        }
        .onDisappear {
            replyActionGeneration += 1
            ownerReviewActionGeneration += 1
            busy = false
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
    }

    private var ownerReviewPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch ticket.owner_review_state {
            case .requested:
                Label("Senior review requested", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                Text("Cosign Support will review this case. Updates will appear here.")
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                if pendingOwnerReview != nil { ownerReviewButton }
            case .reviewed:
                Label("Senior review complete", systemImage: "checkmark.seal")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                Text("A support lead has reviewed this case. Reply below if you still need help.")
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                ownerReviewButton
            case .none:
                Text("Need another look at this case?")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("Ask Cosign Support for a senior review. The request stays in the app.")
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                ownerReviewButton
            }
            if ownerReviewAttemptRestoreFailed {
                Label("A saved review request could not be restored. Refresh the case before trying again.", systemImage: "lock.trianglebadge.exclamationmark")
                    .font(.caption).foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(supportCardSurface(radius: 16))
        .accessibilityElement(children: .contain)
    }

    private var ownerReviewButton: some View {
        Button(ownerReviewButtonTitle) {
            Task { await requestOwnerReview() }
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
        .foregroundStyle(accent)
        .disabled(busy || refreshingCase || ticketRefreshFailed || ownerReviewAttemptRestoreFailed
            || !caseAccessConfirmed || userID == nil || loadedUserID != userID)
        .accessibilityIdentifier("support.owner-review.request")
        .accessibilityHint("Adds an in-app senior review request to this support case")
    }

    private var ownerReviewButtonTitle: String {
        if busy { return "Requesting review…" }
        if pendingOwnerReview != nil { return "Retry review request" }
        if ticket.owner_review_state == .reviewed { return "Request another review" }
        return "Request senior review"
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 12) {
            conversationHeader
            if let conversationLoadError {
                VStack(alignment: .leading, spacing: 7) {
                    Label(conversationLoadError, systemImage: "exclamationmark.circle")
                        .font(.subheadline).foregroundStyle(errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(loading ? "Loading…" : "Try again") {
                        Task { await resume() }
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .foregroundStyle(accent)
                    .disabled(loading || busy)
                    .accessibilityHint("Retry loading this support conversation")
                }
                .accessibilityElement(children: .contain)
            }
            if loading && messages.isEmpty {
                ProgressView("Loading conversation…")
                    .tint(accent).frame(maxWidth: .infinity, minHeight: 80)
            } else if messages.isEmpty {
                if conversationLoadError == nil {
                    Text("No messages yet.")
                        .font(.subheadline).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
                }
            } else {
                if loading {
                    ProgressView("Updating conversation…")
                        .tint(accent).font(.caption).padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                }
                ForEach(messages) { message in
                    VStack(spacing: 0) {
                        messageRow(message)
                        if message.message_id != messages.last?.message_id {
                            Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                        }
                    }
                }
            }
            if !attachments.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Screenshot").font(.caption.weight(.bold)).foregroundStyle(muted)
                    ForEach(attachments) { attachment in
                        AsyncImage(url: attachment.url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit()
                            case .failure:
                                Label("Screenshot unavailable", systemImage: "photo.badge.exclamationmark")
                                    .font(.caption).foregroundStyle(muted).padding(12)
                            default:
                                ProgressView("Loading screenshot…").tint(accent).padding(18)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: 320)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1))
                        .accessibilityLabel("Support ticket screenshot")
                    }
                }
                .padding(.vertical, 8)
            }
            if let earlierMessagesError {
                Label(earlierMessagesError, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
            if hasMore {
                Button(loading ? "Loading…" : earlierMessagesError == nil ? "Load earlier messages" : "Try again") {
                    Task { await loadMessages(before: cursor, append: true) }
                }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(accent)
                .disabled(refreshingCase || busy)
                .accessibilityHint("Load earlier messages in this support conversation")
            }
        }
        .padding(.top, 7).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
        }
    }

    @ViewBuilder
    private var conversationHeader: some View {
        if stacksControls {
            VStack(alignment: .leading, spacing: 2) {
                Text("Conversation").font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                conversationRefreshButton
            }
        } else {
            HStack {
                Text("Conversation").font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                conversationRefreshButton
            }
        }
    }

    @ViewBuilder
    private var conversationRefreshButton: some View {
        if conversationLoadError == nil {
            Button("Refresh") { Task { await resume() } }
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                .foregroundStyle(accent)
                .disabled(loading || busy)
        }
    }

    private func messageRow(_ message: SupportTicketMessage) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Capsule().fill(message.author_role == .staff ? accent : muted.opacity(0.45))
                .frame(width: 3).padding(.vertical, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                if stacksControls {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.author_role == .staff ? "Cosign Support" : "You")
                            .font(.caption.weight(.bold)).foregroundStyle(ink)
                        Text(date(message.created_at)).font(.caption2).foregroundStyle(muted)
                    }
                } else {
                    HStack {
                        Text(message.author_role == .staff ? "Cosign Support" : "You")
                            .font(.caption.weight(.bold)).foregroundStyle(ink)
                        Spacer()
                        Text(date(message.created_at)).font(.caption2).foregroundStyle(muted)
                    }
                }
                Text(message.body).font(.subheadline).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var replyAttemptRestoreCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Couldn't restore your pending reply.")
                .font(.headline).foregroundStyle(ink)
            Text("Retry before sending another reply.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button(loading ? "Checking…" : "Try again") { Task { await initialize() } }
                .font(.subheadline.weight(.semibold)).frame(minWidth: 110, minHeight: 44)
                .foregroundStyle(accent).disabled(loading || busy)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(supportCardSurface(radius: 18))
        .accessibilityElement(children: .contain)
    }

    private var replyComposer: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(ticket.status == .resolved ? "Reply to reopen this case" : "Add a reply")
                .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            TextEditor(text: $replyText)
                .frame(minHeight: 125).scrollContentBackground(.hidden).foregroundStyle(ink)
                .focused($replyFieldFocused)
                .padding(8).background(canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                .disabled(busy || pending != nil)
                .accessibilityLabel("Your reply")
                .accessibilityHint("Up to 4,000 characters")
                .accessibilityIdentifier("support.reply.editor")
            replyActions
            if let notice {
                Text(notice.text).font(.footnote.weight(.semibold))
                    .foregroundStyle(notice.isError ? errorInk : successInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
        }
    }

    @ViewBuilder
    private var replyActions: some View {
        let count = (pending?.body ?? replyText).unicodeScalars.count
        if stacksControls {
            VStack(alignment: .leading, spacing: 10) {
                replyCount(count)
                sendReplyButton.frame(maxWidth: .infinity)
            }
        } else {
            HStack {
                replyCount(count)
                Spacer(minLength: 8)
                sendReplyButton
            }
        }
    }

    private func replyCount(_ count: Int) -> some View {
        Text("\(count)/4,000")
            .font(.caption).foregroundStyle(muted)
            .accessibilityLabel("Reply length")
            .accessibilityValue("\(count) of 4,000 characters")
    }

    private var sendReplyButton: some View {
        Button(busy ? "Sending…" : pending == nil ? "Send reply" : "Retry same reply") {
            Task { await sendReply() }
        }
        .font(.subheadline.weight(.bold))
        .frame(minWidth: stacksControls ? 0 : 135, maxWidth: stacksControls ? .infinity : nil,
               minHeight: 48)
        .foregroundStyle(actionForeground).background(actionFill, in: Capsule())
        .disabled(busy || refreshingCase || (pending == nil && (requiresReplyRefresh
            || normalizedReply.isEmpty || normalizedReply.unicodeScalars.count > 4000)))
        .accessibilityIdentifier("support.reply.send")
        .accessibilityHint(pending == nil ? "Sends your reply to support." : "Retries the same saved reply.")
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != userID || nextOwnerID != loadedUserID else { continue }

            resetConversationIdentity()
            if nextOwnerID == expectedOwnerID {
                await initialize()
            }
        }
    }

    @MainActor
    private func resetConversationIdentity() {
        identityGeneration += 1
        messageGeneration += 1
        ticketRefreshGeneration += 1
        replyActionGeneration += 1
        ownerReviewActionGeneration += 1
        userID = nil
        loadedUserID = nil
        caseAccessConfirmed = false
        messages = []
        attachments = []
        cursor = nil
        hasMore = false
        pending = nil
        pendingOwnerReview = nil
        replyAttemptRestoreFailed = false
        ownerReviewAttemptRestoreFailed = false
        replyText = ""
        replyFieldFocused = false
        notice = nil
        conversationLoadError = "Sign in with the account that opened this case."
        earlierMessagesError = nil
        ticketRefreshFailed = false
        busy = false
        loading = false
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        realtimeRefreshPending = false
    }

    @MainActor
    private func watchRealtimeUpdates() async {
        guard SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            caseAccessConfirmed: caseAccessConfirmed
        ), let ownerID = loadedUserID,
        SupportTicketConversationRealtimePolicy.isOwnerScoped(
            viewerOwnerID: userID, channelOwnerID: ownerID
        ) else { return }

        while SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            caseAccessConfirmed: caseAccessConfirmed
        ) {
            do {
                let client = try CosignBackend.client
                guard isCurrentRealtimeOwner(ownerID) else { return }
                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard SupportTicketConversationRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            caseAccessConfirmed: caseAccessConfirmed
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                guard isCurrentRealtimeOwner(ownerID) else { break }
                                scheduleRealtimeRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: SupportTicketConversationRealtimePolicy
                                    .reconnectGraceNanoseconds
                            )
                        } catch {
                            return
                        }
                        let stillUnsubscribed: Bool
                        if case .unsubscribed = channel.status {
                            stillUnsubscribed = true
                        } else {
                            stillUnsubscribed = false
                        }
                        guard SupportTicketConversationRealtimePolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            caseAccessConfirmed: caseAccessConfirmed
                        ), isCurrentRealtimeOwner(ownerID) else { continue }

                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                do {
                    try await channel.subscribeWithError()
                    guard SupportTicketConversationRealtimePolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled,
                        caseAccessConfirmed: caseAccessConfirmed
                    ), isCurrentRealtimeOwner(ownerID) else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    // Refresh after joining so a staff reply between the first
                    // history read and subscription cannot be missed.
                    scheduleRealtimeRefresh()
                    for await _ in updates {
                        guard SupportTicketConversationRealtimePolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled,
                            caseAccessConfirmed: caseAccessConfirmed
                        ), isCurrentRealtimeOwner(ownerID) else { break }
                        scheduleRealtimeRefresh()
                    }
                } catch {
                    // Owner-authorized refresh and the timed fallback remain available.
                }
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Retry below if the authenticated notification channel is unavailable.
            }

            guard SupportTicketConversationRealtimePolicy.shouldListen(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                caseAccessConfirmed: caseAccessConfirmed
            ) else { return }
            do {
                try await Task.sleep(
                    nanoseconds: SupportTicketConversationRealtimePolicy.refreshIntervalNanoseconds
                )
            } catch {
                return
            }
        }
    }

    @MainActor
    private func refreshWhileActive() async {
        guard SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            caseAccessConfirmed: caseAccessConfirmed
        ), let ownerID = loadedUserID else { return }

        while SupportTicketConversationRealtimePolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            caseAccessConfirmed: caseAccessConfirmed
        ) {
            do {
                try await Task.sleep(
                    nanoseconds: SupportTicketConversationRealtimePolicy.refreshIntervalNanoseconds
                )
            } catch {
                return
            }
            guard SupportTicketConversationRealtimePolicy.shouldListen(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                caseAccessConfirmed: caseAccessConfirmed
            ) else { return }
            await refreshLatestSupportCase(ownerID: ownerID)
        }
    }

    @MainActor
    private func scheduleRealtimeRefresh() {
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: SupportTicketConversationRealtimePolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor
    private func flushPendingRealtimeRefresh() async {
        guard realtimeRefreshPending,
              let ownerID = loadedUserID,
              SupportTicketConversationRealtimePolicy.canRefresh(
                isSceneActive: scenePhase == .active,
                isCancelled: Task.isCancelled,
                caseAccessConfirmed: caseAccessConfirmed,
                isLoading: loading || realtimeRefreshInFlight,
                isSending: busy
              ) else { return }
        realtimeRefreshPending = false
        realtimeDebounceTask = nil
        await refreshLatestSupportCase(ownerID: ownerID)
    }

    @MainActor
    private func refreshLatestSupportCase(ownerID: UUID) async {
        guard SupportTicketConversationRealtimePolicy.canRefresh(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled,
            caseAccessConfirmed: caseAccessConfirmed,
            isLoading: loading || realtimeRefreshInFlight,
            isSending: busy
        ), isCurrentRealtimeOwner(ownerID) else { return }

        realtimeRefreshInFlight = true
        defer { realtimeRefreshInFlight = false }
        let context = identityGeneration
        let requestedTicketID = ticket.ticket_id
        guard await refreshTicket(), isCurrentConversationContext(
            context, userID: ownerID, ticketID: requestedTicketID
        ), caseAccessConfirmed, isCurrentRealtimeOwner(ownerID) else { return }
        await loadMessages()
    }

    @MainActor
    private func isCurrentRealtimeOwner(_ ownerID: UUID) -> Bool {
        let currentOwnerID = currentSupportTicketOwnerID()
        return SupportTicketConversationRealtimePolicy.isOwnerScoped(
            viewerOwnerID: userID, channelOwnerID: ownerID
        ) && expectedOwnerID == ownerID && loadedUserID == ownerID && currentOwnerID == ownerID
    }

    @MainActor
    private func initialize() async {
        identityGeneration += 1
        let context = identityGeneration
        messageGeneration += 1
        ticketRefreshGeneration += 1
        conversationLoadError = nil
        userID = nil
        caseAccessConfirmed = false
        replyAttemptRestoreFailed = false
        ownerReviewAttemptRestoreFailed = false
        loading = true
        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            let actorID = session.user.id
            guard !Task.isCancelled, context == identityGeneration else { return }
            guard expectedOwnerID == actorID, currentSupportTicketOwnerID() == actorID else {
                resetConversationIdentity()
                return
            }
            if loadedUserID != actorID {
                messages = []
                attachments = []
                cursor = nil
                hasMore = false
                pending = nil
                pendingOwnerReview = nil
                replyText = ""
                notice = nil
                ticketRefreshFailed = false
                conversationLoadError = nil
                earlierMessagesError = nil
            }
            userID = actorID
            loadedUserID = actorID
        } catch {
            guard !Task.isCancelled, context == identityGeneration else { return }
            if currentSupportTicketOwnerID() != expectedOwnerID {
                resetConversationIdentity()
                return
            }
            userID = nil
            conversationLoadError = "Couldn’t load this case. Check your connection and try again."
            messages = []
            attachments = []
            cursor = nil
            hasMore = false
            loading = false
            return
        }
        guard context == identityGeneration, let userID else { return }
        do {
            pending = try SupportTicketAttemptStore.loadReply(userID: userID, ticketID: ticket.ticket_id)
            replyText = pending?.body ?? replyText
            replyAttemptRestoreFailed = false
        } catch {
            replyAttemptRestoreFailed = true
            notice = ("Couldn't restore a pending reply. Retry before sending another.", true)
        }
        do {
            pendingOwnerReview = try SupportTicketAttemptStore.loadOwnerReview(
                userID: userID, ticketID: ticket.ticket_id
            )
            ownerReviewAttemptRestoreFailed = false
        } catch {
            ownerReviewAttemptRestoreFailed = true
            notice = ("Couldn't restore a pending review request. Refresh before trying again.", true)
        }
        await reload()
    }

    @MainActor
    private func resume() async {
        guard currentSupportTicketOwnerID() == expectedOwnerID else {
            resetConversationIdentity()
            return
        }
        guard !refreshingCase, !busy else {
            realtimeRefreshPending = true
            return
        }
        guard let expectedUserID = userID, caseAccessConfirmed, isCurrentRealtimeOwner(expectedUserID) else {
            await initialize()
            return
        }
        await refreshLatestSupportCase(ownerID: expectedUserID)
    }

    @MainActor
    private func reload() async {
        let context = identityGeneration
        defer { if context == identityGeneration { loading = false } }
        guard await refreshTicket() else { return }
        guard context == identityGeneration else { return }
        await loadMessages()
    }

    @MainActor
    @discardableResult private func refreshTicket() async -> Bool {
        guard let expectedUserID = userID, loadedUserID == userID else { return false }
        let context = identityGeneration
        let requestedTicketID = ticket.ticket_id
        ticketRefreshGeneration += 1
        let request = ticketRefreshGeneration
        do {
            let latest = try await SupportTicketsService.mine(ticketID: requestedTicketID, expectedOwnerID: expectedUserID)
            guard request == ticketRefreshGeneration, !Task.isCancelled,
                  currentSupportTicketOwnerID() == expectedUserID,
                  isCurrentConversationContext(context, userID: expectedUserID,
                                               ticketID: requestedTicketID) else { return false }
            guard let latest else {
                clearUnavailableCase(message: "This support case is unavailable.")
                return false
            }
            if latest.version >= ticket.version { ticket = latest }
            ticketRefreshFailed = false
            if notice?.text == "Couldn’t confirm this case’s latest status. Refresh before replying." {
                notice = nil
            }
            return true
        } catch {
            guard request == ticketRefreshGeneration, !Task.isCancelled,
                  currentSupportTicketOwnerID() == expectedUserID,
                  isCurrentConversationContext(context, userID: expectedUserID,
                                               ticketID: requestedTicketID) else { return false }
            if (error as? SupportTicketServiceError) == .unavailable {
                clearUnavailableCase(message: "This support case is unavailable.")
                return false
            }
            ticketRefreshFailed = true
            guard caseAccessConfirmed else {
                conversationLoadError = "Couldn’t confirm access to this case. Try again."
                return false
            }
            notice = ("Couldn’t confirm this case’s latest status. Refresh before replying.", true)
            return true
        }
    }

    @MainActor
    private func clearUnavailableCase(message: String) {
        messageGeneration += 1
        caseAccessConfirmed = false
        loading = false
        messages = []
        attachments = []
        cursor = nil
        hasMore = false
        replyText = ""
        replyFieldFocused = false
        pending = nil
        pendingOwnerReview = nil
        notice = nil
        earlierMessagesError = nil
        conversationLoadError = message
    }

    @MainActor
    private func loadMessages(before cursor: SupportTicketMessageCursor? = nil, append: Bool = false) async {
        guard let expectedUserID = userID, loadedUserID == userID else { return }
        if append {
            guard !refreshingCase, !busy, let cursor, cursor == self.cursor else { return }
        }
        let context = identityGeneration
        let requestedTicketID = ticket.ticket_id
        messageGeneration += 1
        let request = messageGeneration
        if append {
            earlierMessagesError = nil
        } else {
            conversationLoadError = nil
        }
        loading = true
        defer { if request == messageGeneration { loading = false } }
        do {
            let page: SupportTicketMessagePage
            var latestAttachments: [SupportTicketAttachmentPreview]?
            if append {
                page = try await SupportTicketsService.messages(
                    ticketID: requestedTicketID, expectedOwnerID: expectedUserID, before: cursor
                )
            } else {
                page = try await SupportTicketConversationHistoryPolicy.refreshedSnapshot(
                    through: messages.first?.pageCursor
                ) { before in
                    let page = try await SupportTicketsService.messages(
                        ticketID: requestedTicketID, expectedOwnerID: expectedUserID, before: before
                    )
                    guard request == messageGeneration,
                          isCurrentConversationContext(context, userID: expectedUserID,
                                                       ticketID: requestedTicketID) else {
                        throw SupportTicketServiceError.signedInAccountChanged
                    }
                    return page
                }
                do {
                    latestAttachments = try await SupportTicketsService.listAttachments(
                        ticketID: requestedTicketID, expectedOwnerID: expectedUserID
                    )
                } catch let error as SupportTicketServiceError where error == .unavailable {
                    throw error
                } catch {
                    latestAttachments = nil
                }
            }
            try Task.checkCancellation()
            guard request == messageGeneration,
                  isCurrentConversationContext(context, userID: expectedUserID,
                                               ticketID: requestedTicketID) else { return }
            if append {
                var known = Set(messages.map(\.message_id))
                messages = page.items.filter { known.insert($0.message_id).inserted } + messages
            } else {
                messages = page.items
                if let latestAttachments { attachments = latestAttachments }
                conversationLoadError = nil
            }
            self.cursor = page.nextCursor
            hasMore = page.hasMore
            caseAccessConfirmed = true
            earlierMessagesError = nil
        } catch {
            guard !Task.isCancelled, request == messageGeneration,
                  isCurrentConversationContext(context, userID: expectedUserID,
                                               ticketID: requestedTicketID) else { return }
            if (error as? SupportTicketServiceError) == .unavailable {
                clearUnavailableCase(message: "This support case is unavailable.")
            } else if append {
                earlierMessagesError = "Couldn’t load earlier messages."
            } else {
                conversationLoadError = "Couldn’t refresh this conversation. Try again."
            }
        }
    }

    @MainActor
    private func sendReply() async {
        guard !busy, !refreshingCase, !replyAttemptRestoreFailed,
              (pending != nil || !requiresReplyRefresh), caseAccessConfirmed,
              let userID, loadedUserID == userID else { return }
        if pending == nil,
           !SupportTicketMutationVersionPolicy.canAdvance(expectedVersion: ticket.version) {
            notice = ("This support case has reached its version limit and can’t accept another reply.", true)
            return
        }
        replyFieldFocused = false
        let context = identityGeneration
        let requestedTicketID = ticket.ticket_id
        let attempt: SupportTicketReplyAttempt
        if let pending {
            attempt = pending
        } else {
            let body = normalizedReply
            guard !body.isEmpty, body.unicodeScalars.count <= 4000 else { return }
            attempt = SupportTicketReplyAttempt(
                ticketID: ticket.ticket_id, expectedVersion: ticket.version,
                requestID: UUID(), body: body
            )
            do {
                try SupportTicketAttemptStore.saveReply(attempt, userID: userID)
                pending = attempt
            } catch {
                notice = ("Couldn’t save this reply; nothing was sent. Try again.", true)
                return
            }
        }
        busy = true
        notice = nil
        replyActionGeneration += 1
        let action = replyActionGeneration
        defer {
            if SupportTicketActionCompletionPolicy.shouldFinish(
                requestGeneration: action,
                currentGeneration: replyActionGeneration,
                requestOwnerID: userID,
                currentOwnerID: self.userID,
                loadedOwnerID: loadedUserID
            ) {
                busy = false
            }
        }
        do {
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            let result = try await SupportTicketsService.reply(
                attempt, expectedOwnerID: userID
            )
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            var savedAttemptNeedsRetry = false
            do {
                try SupportTicketAttemptStore.clearReply(userID: userID, ticketID: requestedTicketID)
                pending = nil
                replyText = ""
            } catch {
                pending = attempt
                replyText = attempt.body
                savedAttemptNeedsRetry = true
            }
            if result.version >= ticket.version {
                ticket = SupportTicket(
                    ticket_id: ticket.ticket_id, category: ticket.category, subject: ticket.subject,
                    status: result.status, version: result.version,
                    created_at: ticket.created_at, updated_at: result.updated_at,
                    requester_handle: ticket.requester_handle,
                    client_version: ticket.client_version,
                    owner_review_state: ticket.owner_review_state
                )
            }
            await loadMessages()
            await refreshTicket()
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            notice = savedAttemptNeedsRetry
                ? ("Reply confirmed. Retry the same reply to clear its saved copy.", false)
                : ("Reply sent.", false)
        } catch let error as SupportTicketServiceError {
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            if error == .unavailable {
                clearUnavailableCase(message: "This support case is unavailable.")
                return
            }
            if error.shouldDiscardAttempt {
                do {
                    try SupportTicketAttemptStore.clearReply(userID: userID, ticketID: requestedTicketID)
                } catch {
                    pending = attempt
                    replyText = attempt.body
                    notice = ("Couldn't clear the saved reply. Retry the same reply to resolve it.", true)
                    return
                }
                pending = nil
                if error == .conflict {
                    await refreshTicket()
                    await loadMessages()
                }
            }
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            notice = (error.userMessage, true)
        } catch {
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            notice = (SupportTicketServiceError.retryable.userMessage, true)
        }
    }

    @MainActor
    private func requestOwnerReview() async {
        guard !busy, !refreshingCase, !ownerReviewAttemptRestoreFailed, !ticketRefreshFailed,
              caseAccessConfirmed, let userID, loadedUserID == userID else { return }
        if pendingOwnerReview == nil,
           ticket.version == Int(Int32.max),
           ticket.owner_review_state != .requested {
            notice = ("This case has reached the version limit for a new review request.", true)
            return
        }
        let context = identityGeneration
        let requestedTicketID = ticket.ticket_id
        let attempt = pendingOwnerReview ?? SupportTicketOwnerReviewAttempt(
            ticketID: requestedTicketID,
            expectedVersion: ticket.version,
            nextState: .requested,
            requestID: UUID()
        )
        do {
            try SupportTicketAttemptStore.saveOwnerReview(attempt, userID: userID)
            pendingOwnerReview = attempt
        } catch {
            notice = ("The review request couldn’t be saved securely; nothing was sent. Try again.", true)
            return
        }
        busy = true
        notice = nil
        ownerReviewActionGeneration += 1
        let action = ownerReviewActionGeneration
        defer {
            if SupportTicketActionCompletionPolicy.shouldFinish(
                requestGeneration: action,
                currentGeneration: ownerReviewActionGeneration,
                requestOwnerID: userID,
                currentOwnerID: self.userID,
                loadedOwnerID: loadedUserID
            ) {
                busy = false
            }
        }
        do {
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            let result = try await SupportTicketsService.transitionOwnerReview(
                attempt, expectedOwnerID: userID
            )
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            let savedAttemptNeedsRetry: Bool
            do {
                try SupportTicketAttemptStore.clearOwnerReview(
                    userID: userID, ticketID: requestedTicketID
                )
                pendingOwnerReview = nil
                savedAttemptNeedsRetry = false
            } catch {
                pendingOwnerReview = attempt
                savedAttemptNeedsRetry = true
            }
            ticket = SupportTicket(
                ticket_id: ticket.ticket_id,
                category: ticket.category,
                subject: ticket.subject,
                status: result.status,
                version: result.version,
                created_at: ticket.created_at,
                updated_at: result.updated_at,
                requester_handle: ticket.requester_handle,
                client_version: ticket.client_version,
                owner_review_state: result.owner_review_state ?? .requested
            )
            await refreshTicket()
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            notice = savedAttemptNeedsRetry
                ? ("Review request confirmed. Retry it to clear its saved status.", false)
                : ("Senior review requested.", false)
        } catch let error as SupportTicketServiceError {
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            if error.shouldDiscardAttempt {
                do {
                    try SupportTicketAttemptStore.clearOwnerReview(
                        userID: userID, ticketID: requestedTicketID
                    )
                    pendingOwnerReview = nil
                    if error == .conflict { await refreshTicket() }
                } catch {
                    notice = ("Couldn't clear the saved review request. Retry the same request to resolve it.", true)
                    return
                }
            }
            notice = (error.userMessage, true)
        } catch {
            guard isCurrentConversationContext(
                context, userID: userID, ticketID: requestedTicketID
            ) else { return }
            notice = (SupportTicketServiceError.retryable.userMessage, true)
        }
    }

    private func isCurrentConversationContext(
        _ context: Int, userID expectedUserID: UUID, ticketID expectedTicketID: UUID
    ) -> Bool {
        context == identityGeneration
            && self.expectedOwnerID == expectedUserID
            && userID == expectedUserID
            && loadedUserID == expectedUserID
            && currentSupportTicketOwnerID() == expectedUserID
            && ticket.ticket_id == expectedTicketID
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    private func reference(_ id: UUID) -> String { String(id.uuidString.prefix(8)).uppercased() }

    private func date(_ value: String) -> String {
        guard let parsed = parseDate(value) else { return "time unavailable" }
        return parsed.formatted(date: .abbreviated, time: .shortened)
    }
}

private func parseDate(_ value: String) -> Date? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
}
