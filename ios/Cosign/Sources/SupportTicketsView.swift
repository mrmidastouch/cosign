import SwiftUI

enum SupportTicketComposeMode: Equatable {
    case contact
    case bugReport
}

struct SupportTicketsView: View {
    let appearance: CosignAppearance
    let mode: SupportTicketComposeMode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var userID: UUID?
    @State private var tickets: [SupportTicket] = []
    @State private var cursor: SupportTicketCursor?
    @State private var hasMore = false
    @State private var category: SupportTicketCategory
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var pending: SupportTicketCreateAttempt?
    @State private var receipt: UUID?
    @State private var isLoading = true
    @State private var isBusy = false
    @State private var notice: (text: String, isError: Bool)?

    init(appearance: CosignAppearance, mode: SupportTicketComposeMode = .contact) {
        self.appearance = appearance
        self.mode = mode
        _category = State(initialValue: mode == .bugReport ? .technical : .account)
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var pageTitle: String { mode == .bugReport ? "Report a bug" : "Contact support" }
    private var normalizedBody: String { bodyText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var normalizedSubject: String {
        if mode == .contact { return subject.trimmingCharacters(in: .whitespacesAndNewlines) }
        let summary = String(normalizedBody.prefix(120))
        return "Bug: \(summary)"
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    pageHeader
                    Text(pageTitle).font(.system(size: 30, weight: .bold))
                        .tracking(-0.7).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text(mode == .bugReport
                         ? "Tell us what went wrong, what you expected, and the steps that led to it."
                         : "Send a private message to Cosign Support or check a previous case.")
                        .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

                    if !SupportTicketsAvailability.previewReady {
                        unavailablePanel
                    } else if isLoading && userID == nil {
                        ProgressView("Checking your account…")
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else if userID == nil {
                        accountRequiredPanel
                    } else {
                        privacyNote
                        composeForm
                        if let receipt { receiptPanel(receipt) }
                        if mode == .contact { caseHistory }
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await initialize() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, userID != nil else { return }
            Task { await refresh() }
        }
    }

    private var pageHeader: some View {
        HStack {
            Button { dismiss() } label: {
                Label("Back to settings", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .accessibilityHint("Returns to profile settings")
            Spacer()
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 95).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
        }
    }

    private var privacyNote: some View {
        Label("Do not include passwords, full bank or card details, or tax ID numbers. Replies appear here; email and push alerts are not connected.",
              systemImage: "lock.shield")
            .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var composeForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode == .bugReport ? "What went wrong?" : "Send a message")
                .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            if mode == .contact {
                Text("What is this about?").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Picker("What is this about?", selection: $category) {
                    ForEach(SupportTicketCategory.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.menu).disabled(isBusy || pending != nil)
                Text("Subject").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                TextField("A short description", text: $subject)
                    .textFieldStyle(.plain).padding(13)
                    .foregroundStyle(ink)
                    .background(canvas, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    .disabled(isBusy || pending != nil)
                    .accessibilityLabel("Support case subject")
            }
            TextEditor(text: $bodyText)
                .frame(minHeight: 155).scrollContentBackground(.hidden).foregroundStyle(ink)
                .padding(8).background(canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                .disabled(isBusy || pending != nil)
                .accessibilityLabel(mode == .bugReport ? "Bug report details" : "Support message")
                .accessibilityHint("Up to 4,000 characters")
            HStack {
                Text("\((pending?.body ?? bodyText).unicodeScalars.count)/4,000")
                    .font(.caption).foregroundStyle(muted)
                Spacer()
                Button(buttonTitle) { Task { await submit() } }
                    .font(.subheadline.weight(.bold)).frame(minWidth: 150, minHeight: 48)
                    .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
                    .disabled(isBusy || !canSubmit)
            }
            if let notice {
                Text(notice.text).font(.footnote.weight(.semibold))
                    .foregroundStyle(notice.isError ? .red : .green)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 19))
    }

    private var buttonTitle: String {
        if isBusy { return "Sending…" }
        if pending != nil { return "Retry same submission" }
        return mode == .bugReport ? "Submit report" : "Send to support"
    }

    private var canSubmit: Bool {
        if pending != nil { return true }
        return normalizedBody.unicodeScalars.count >= 10
            && normalizedBody.unicodeScalars.count <= 4000
            && normalizedSubject.unicodeScalars.count >= 5
            && normalizedSubject.unicodeScalars.count <= 140
    }

    private var caseHistory: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your cases").font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Refresh") { Task { await refresh() } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .disabled(isBusy || isLoading)
            }
            if tickets.isEmpty {
                Text(isLoading ? "Loading cases…" : "You have no support cases yet.")
                    .font(.subheadline).foregroundStyle(muted).padding(.vertical, 12)
            } else {
                ForEach(tickets) { ticket in
                    NavigationLink {
                        SupportTicketConversationView(ticket: ticket, appearance: appearance)
                    } label: {
                        ticketCard(ticket)
                    }
                    .buttonStyle(.plain)
                }
            }
            if hasMore {
                Button(isLoading ? "Loading…" : "Load older cases") {
                    Task { await refresh(before: cursor, append: true) }
                }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .disabled(isLoading || isBusy)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 19))
    }

    private func ticketCard(_ ticket: SupportTicket) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top) {
                Text(ticket.subject).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(ticket.status.title).font(.caption.weight(.semibold)).foregroundStyle(CosignTheme.purple)
            }
            Text("Case \(reference(ticket.ticket_id)) · \(ticket.category.title) · Updated \(date(ticket.updated_at))")
                .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(13)
        .background(canvas, in: RoundedRectangle(cornerRadius: 13))
        .contentShape(Rectangle())
        .accessibilityHint("Open this private support conversation")
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Support is not connected yet").font(.headline).foregroundStyle(ink)
            Text("There is no staffed email or phone channel available here, so we can’t promise a reply time.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var accountRequiredPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to contact support").font(.headline).foregroundStyle(ink)
            Text("Your support cases and replies are private to your Cosign account.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if let notice {
                Text(notice.text).font(.footnote).foregroundStyle(notice.isError ? .red : muted)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.updatesFrequently)
            }
            Button("Try again") { Task { await initialize() } }
                .font(.subheadline.weight(.semibold)).frame(minWidth: 110, minHeight: 44)
                .disabled(isLoading)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func receiptPanel(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(mode == .bugReport ? "Report submitted" : "Message sent")
                .font(.headline).foregroundStyle(ink)
            Text("Reference: \(reference(id)). Replies will appear in Your cases.")
                .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if mode == .bugReport {
                NavigationLink {
                    SupportTicketsView(appearance: appearance)
                } label: {
                    Label("View your cases", systemImage: "text.bubble")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor
    private func initialize() async {
        isLoading = true
        userID = nil
        guard SupportTicketsAvailability.previewReady else { isLoading = false; return }
        do {
            userID = try await CosignBackend.client.auth.user().id
            if let userID, let saved = try SupportTicketAttemptStore.loadCreate(userID: userID) {
                pending = saved
                category = saved.category
                subject = saved.subject
                bodyText = saved.body
                notice = ("A previous submission may have reached Cosign. Retry it to confirm; its details are locked until we can verify it.", false)
            }
            await refresh()
        } catch {
            userID = nil
            notice = ("Your support cases could not load. Check your connection and retry.", true)
            isLoading = false
        }
    }

    @MainActor
    private func refresh(before: SupportTicketCursor? = nil, append: Bool = false) async {
        guard userID != nil else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await SupportTicketsService.listMine(before: append ? before : nil)
            if append {
                let known = Set(tickets.map(\.ticket_id))
                tickets.append(contentsOf: page.items.filter { !known.contains($0.ticket_id) })
            } else {
                tickets = page.items
            }
            cursor = page.nextCursor
            hasMore = page.hasMore
            if let notice, notice.isError { self.notice = nil }
        } catch let error as SupportTicketServiceError {
            notice = (error.userMessage, true)
            if !append { tickets = [] }
        } catch {
            notice = ("Your support cases could not load. Retry to check the server again.", true)
        }
    }

    @MainActor
    private func submit() async {
        guard !isBusy, canSubmit, let userID else { return }
        let attempt: SupportTicketCreateAttempt
        if let pending {
            attempt = pending
        } else {
            attempt = SupportTicketCreateAttempt(
                requestID: UUID(), category: category,
                subject: normalizedSubject, body: normalizedBody,
                clientVersion: SupportTicketsAvailability.clientVersion
            )
            do {
                try SupportTicketAttemptStore.saveCreate(attempt, userID: userID)
                pending = attempt
            } catch {
                notice = ("The device could not securely save retry details, so nothing was submitted. Try again.", true)
                return
            }
        }
        isBusy = true
        notice = nil
        defer { isBusy = false }
        do {
            let result = try await SupportTicketsService.create(attempt)
            try? SupportTicketAttemptStore.clearCreate(userID: userID)
            pending = nil
            subject = ""
            bodyText = ""
            receipt = result.ticket_id
            await refresh()
        } catch let error as SupportTicketServiceError {
            if error.shouldDiscardAttempt {
                try? SupportTicketAttemptStore.clearCreate(userID: userID)
                pending = nil
            }
            notice = (error.userMessage, true)
        } catch {
            notice = (SupportTicketServiceError.retryable.userMessage, true)
        }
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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var ticket: SupportTicket
    @State private var userID: UUID?
    @State private var messages: [SupportTicketMessage] = []
    @State private var cursor: SupportTicketMessageCursor?
    @State private var hasMore = false
    @State private var pending: SupportTicketReplyAttempt?
    @State private var replyText = ""
    @State private var loading = true
    @State private var busy = false
    @State private var notice: (text: String, isError: Bool)?
    let appearance: CosignAppearance

    init(ticket: SupportTicket, appearance: CosignAppearance) {
        _ticket = State(initialValue: ticket)
        self.appearance = appearance
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var normalizedReply: String { replyText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button { dismiss() } label: {
                            Label("Back to cases", systemImage: "chevron.left")
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }
                        Spacer()
                    }
                    Text("Case \(reference(ticket.ticket_id))")
                        .font(.caption.weight(.bold)).tracking(1).foregroundStyle(CosignTheme.purple)
                    Text(ticket.subject).font(.system(size: 28, weight: .bold))
                        .tracking(-0.5).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    HStack {
                        Text(ticket.category.title).font(.caption.weight(.semibold)).foregroundStyle(muted)
                        Spacer()
                        Text(ticket.status.title).font(.caption.weight(.bold)).foregroundStyle(CosignTheme.purple)
                    }
                    conversation
                    replyComposer
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await initialize() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, userID != nil else { return }
            Task { await reload() }
        }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Conversation").font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Refresh") { Task { await reload() } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .disabled(loading || busy)
            }
            if loading && messages.isEmpty {
                ProgressView("Loading conversation…").frame(maxWidth: .infinity, minHeight: 80)
            } else if messages.isEmpty {
                Text("No messages are available for this case.")
                    .font(.subheadline).foregroundStyle(muted).padding(.vertical, 10)
            } else {
                ForEach(messages) { message in messageCard(message) }
            }
            if hasMore {
                Button(loading ? "Loading…" : "Load earlier messages") {
                    Task { await loadMessages(before: cursor, append: true) }
                }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .disabled(loading || busy)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func messageCard(_ message: SupportTicketMessage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(message.author_role == .staff ? "Cosign Support" : "You")
                    .font(.caption.weight(.bold)).foregroundStyle(ink)
                Spacer()
                Text(date(message.created_at)).font(.caption2).foregroundStyle(muted)
            }
            Text(message.body).font(.subheadline).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(message.author_role == .staff ? CosignTheme.selectionSurface(isDark: dark) : canvas,
                    in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    private var replyComposer: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(ticket.status == .resolved ? "Reply to reopen this case" : "Add a reply")
                .font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            TextEditor(text: $replyText)
                .frame(minHeight: 125).scrollContentBackground(.hidden).foregroundStyle(ink)
                .padding(8).background(canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                .disabled(busy || pending != nil)
                .accessibilityLabel("Your reply")
                .accessibilityHint("Up to 4,000 characters")
            HStack {
                Text("\((pending?.body ?? replyText).unicodeScalars.count)/4,000")
                    .font(.caption).foregroundStyle(muted)
                Spacer()
                Button(busy ? "Sending…" : pending == nil ? "Send reply" : "Retry same reply") {
                    Task { await sendReply() }
                }
                .font(.subheadline.weight(.bold)).frame(minWidth: 135, minHeight: 48)
                .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
                .disabled(busy || (pending == nil && (normalizedReply.isEmpty || normalizedReply.unicodeScalars.count > 4000)))
            }
            if let notice {
                Text(notice.text).font(.footnote.weight(.semibold))
                    .foregroundStyle(notice.isError ? .red : .green)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if ticket.status == .resolved {
                Text("Email and push alerts are not connected. Check your cases for replies.")
                    .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    @MainActor
    private func initialize() async {
        do {
            userID = try await CosignBackend.client.auth.user().id
            if let userID {
                pending = try SupportTicketAttemptStore.loadReply(userID: userID, ticketID: ticket.ticket_id)
                replyText = pending?.body ?? ""
            }
            await loadMessages()
        } catch {
            notice = ("This case could not be loaded. Check your connection and retry.", true)
            loading = false
        }
    }

    @MainActor
    private func reload() async {
        await refreshTicket()
        await loadMessages()
    }

    @MainActor
    private func refreshTicket() async {
        do {
            let page = try await SupportTicketsService.listMine()
            if let latest = page.items.first(where: { $0.ticket_id == ticket.ticket_id }) {
                ticket = latest
            }
        } catch {
            notice = ("Case status could not be refreshed. Try again before sending a new reply.", true)
        }
    }

    @MainActor
    private func loadMessages(before cursor: SupportTicketMessageCursor? = nil, append: Bool = false) async {
        loading = true
        defer { loading = false }
        do {
            let page = try await SupportTicketsService.messages(ticketID: ticket.ticket_id, before: cursor)
            if append {
                let known = Set(messages.map(\.message_id))
                messages = page.items.filter { !known.contains($0.message_id) } + messages
            } else {
                messages = page.items
            }
            self.cursor = page.nextCursor
            hasMore = page.hasMore
            if let notice, notice.isError { self.notice = nil }
        } catch let error as SupportTicketServiceError {
            notice = (error.userMessage, true)
            if !append { messages = [] }
        } catch {
            notice = ("This conversation could not load. Retry to check the server again.", true)
        }
    }

    @MainActor
    private func sendReply() async {
        guard !busy, let userID else { return }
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
                notice = ("The device could not securely save retry details, so nothing was sent. Try again.", true)
                return
            }
        }
        busy = true
        notice = nil
        defer { busy = false }
        do {
            let result = try await SupportTicketsService.reply(attempt)
            try? SupportTicketAttemptStore.clearReply(userID: userID, ticketID: ticket.ticket_id)
            pending = nil
            replyText = ""
            ticket = SupportTicket(
                ticket_id: ticket.ticket_id, category: ticket.category, subject: ticket.subject,
                status: result.status, version: result.version,
                created_at: ticket.created_at, updated_at: result.updated_at
            )
            await loadMessages()
            await refreshTicket()
            notice = ("Reply sent.", false)
        } catch let error as SupportTicketServiceError {
            if error.shouldDiscardAttempt {
                try? SupportTicketAttemptStore.clearReply(userID: userID, ticketID: ticket.ticket_id)
                pending = nil
                if error == .conflict {
                    await refreshTicket()
                    await loadMessages()
                }
            }
            notice = (error.userMessage, true)
        } catch {
            notice = (SupportTicketServiceError.retryable.userMessage, true)
        }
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
