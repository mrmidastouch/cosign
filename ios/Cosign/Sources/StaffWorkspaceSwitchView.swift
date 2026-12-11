import SwiftUI
import Supabase

private enum StaffWorkspaceSection: String, CaseIterable, Identifiable {
    case creator = "Creator"
    case brand = "Brand"

    var id: String { rawValue }
}

private struct StaffWorkspaceSectionButton: View {
    let section: StaffWorkspaceSection
    let selected: Bool
    let isDark: Bool
    let action: () -> Void

    private var accent: Color { CosignTheme.selectionAccent(isDark: isDark) }
    private var titleColor: Color {
        selected ? (isDark ? CosignTheme.darkCanvas : .white)
            : (isDark ? CosignTheme.darkMuted : CosignTheme.muted)
    }
    private var selectionBorder: Color {
        Color.white.opacity(isDark ? 0.44 : 0.32)
    }

    var body: some View {
        Button(action: action) {
            Text(section.rawValue)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(titleColor)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? accent : .clear, in: Capsule())
                .overlay {
                    if selected {
                        Capsule().strokeBorder(selectionBorder, lineWidth: 0.8)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("staffWorkspaceSection\(section.rawValue)")
    }
}

struct StaffWorkspaceEntryView: View {
    let appearance: CosignAppearance
    let onSignOutRequested: () -> Void

    var body: some View {
        if CosignBackend.isProduction {
            NavigationStack {
                Group {
                    if CreatorSafetyReportReviewAvailability.releaseReady || DealCompletionDisputeAvailability.staffReleaseReady {
                        StaffSupportAssuranceView(appearance: appearance, destination: .casework)
                    } else if SupportTicketsAvailability.ready {
                        StaffSupportAssuranceView(appearance: appearance)
                    } else {
                        ContentUnavailableView("Staff tools unavailable", systemImage: "lock.shield")
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Sign out", action: onSignOutRequested)
                    }
                }
            }
        } else {
            StaffWorkspaceSwitchView(appearance: appearance)
        }
    }
}

struct StaffReleaseCaseworkView: View {
    let appearance: CosignAppearance

    var body: some View {
        List {
            if SupportTicketsAvailability.ready {
                NavigationLink("Support cases") { StaffSupportQueueView(appearance: appearance) }
            }
            if CreatorSafetyReportReviewAvailability.releaseReady {
                NavigationLink("Safety reports") { StaffCreatorSafetyReportsView(appearance: appearance) }
            }
            if DealCompletionDisputeAvailability.staffReleaseReady {
                NavigationLink("Completion disputes") { StaffDealCompletionDisputesView(appearance: appearance) }
            }
        }
        .navigationTitle("Staff cases")
    }
}

/// Staff can navigate between the two product sections. This screen deliberately
/// does not grant access to Creator or Brand account data or private actions.
struct StaffWorkspaceSwitchView: View {
    let appearance: CosignAppearance
    @State private var section: StaffWorkspaceSection = .creator
    @State private var showingSupportQueue = false
    @State private var showingDeletionReview = false
    @State private var showingProductAnalytics = false
    @State private var showingSafetyReports = false
    @State private var showingCompletionDisputes = false
    @State private var showingStaffAccess = false
    @State private var showingPartnerAccess = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dark: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                CosignWordmarkArtwork(isDark: dark, width: 126)

                VStack(alignment: .leading, spacing: 8) {
                    Text("STAFF ACCESS")
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    Text("Choose a section")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .tracking(-0.6)
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                }

                sectionPicker

                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: section == .creator ? "person.2" : "building.2")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .frame(width: 42, height: 42)
                        .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(section.rawValue) section")
                            .font(.headline)
                            .foregroundStyle(ink)
                        Text("Private account data and actions remain protected.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))

                if SupportTicketsAvailability.previewReady {
                    Button {
                        showingSupportQueue = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "tray.full")
                                .font(.headline)
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(width: 42, height: 42)
                                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Support cases")
                                    .font(.headline)
                                    .foregroundStyle(ink)
                                Text("Review and reply using your staff permissions.")
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Support cases")
                    .accessibilityHint("Opens the staff support queue. Server permissions are checked when it loads.")
                    .accessibilityIdentifier("staffSupportQueue.open")
                }

                Button {
                    showingDeletionReview = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.xmark")
                            .font(.headline)
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                            .frame(width: 42, height: 42)
                            .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Account deletion review")
                                .font(.headline)
                                .foregroundStyle(ink)
                            Text("Read confirmed requests and current account holds.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Account deletion review")
                .accessibilityHint("Opens a read-only queue protected by account-deletion review permission and MFA.")
                .accessibilityIdentifier("staffDeletionReview.open")

                Button {
                    showingProductAnalytics = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chart.bar")
                            .font(.headline)
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                            .frame(width: 42, height: 42)
                            .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Workspace usage")
                                .font(.headline)
                                .foregroundStyle(ink)
                            Text("View opt-in activity as grouped counts from the last 30 days.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Workspace usage")
                .accessibilityHint("Opens privacy-filtered grouped analytics. Server checks staff permission and MFA.")
                .accessibilityIdentifier("staffProductAnalytics.open")

                if CreatorSafetyReportReviewAvailability.previewReady {
                    Button {
                        showingSafetyReports = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.bubble")
                                .font(.headline)
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(width: 42, height: 42)
                                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Creator safety reports")
                                    .font(.headline)
                                    .foregroundStyle(ink)
                                Text("Review report status using your staff permissions.")
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Creator safety reports")
                    .accessibilityHint("Opens a private report queue. Server permissions are checked when it loads.")
                    .accessibilityIdentifier("staffSafetyReports.open")
                }

                if DealCompletionDisputeAvailability.previewReady {
                    Button {
                        showingCompletionDisputes = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "scale.3d")
                                .font(.headline)
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(width: 42, height: 42)
                                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Completion disputes")
                                    .font(.headline)
                                    .foregroundStyle(ink)
                                Text("Review both sides and record a documented decision.")
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Completion disputes")
                    .accessibilityHint("Opens the AAL2-protected completion dispute queue.")
                    .accessibilityIdentifier("staffCompletionDisputes.open")
                }

                if SupportTicketsAvailability.previewReady {
                    Button {
                        showingStaffAccess = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.badge.key")
                                .font(.headline)
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(width: 42, height: 42)
                                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Staff access")
                                    .font(.headline)
                                    .foregroundStyle(ink)
                                Text("Manage separately provisioned staff roles.")
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Staff access")
                    .accessibilityHint("Manage separately provisioned staff accounts and permissions. Access requires an authorized staff administrator.")
                    .accessibilityIdentifier("staffAccessManagement.open")
                }

                if PartnerWorkspaceAvailability.enabled {
                    Button {
                        showingPartnerAccess = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.3")
                                .font(.headline)
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(width: 42, height: 42)
                                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Partner access")
                                    .font(.headline)
                                    .foregroundStyle(ink)
                                Text("Manage assigned Brand summaries.")
                                    .font(.subheadline)
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Partner access")
                    .accessibilityHint("Manage separately provisioned Partner accounts and assigned Brand summaries. Server permission is checked when it loads.")
                    .accessibilityIdentifier("partnerAccessManagement.open")
                }

                Spacer(minLength: 0)
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 22)
            }
            .scrollIndicators(.hidden)
        }
        .sheet(isPresented: $showingSupportQueue) {
            NavigationStack {
                StaffSupportAssuranceView(appearance: appearance)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingDeletionReview) {
            NavigationStack {
                StaffAccountDeletionReviewView(appearance: appearance)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingProductAnalytics) {
            NavigationStack {
                StaffProductAnalyticsView(appearance: appearance)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingSafetyReports) {
            NavigationStack {
                StaffCreatorSafetyReportsView(appearance: appearance)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingCompletionDisputes) {
            NavigationStack {
                StaffSupportAssuranceView(appearance: appearance, destination: .completionDisputes)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingStaffAccess) {
            NavigationStack {
                StaffAccessManagementView(appearance: appearance)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingPartnerAccess) {
            NavigationStack {
                PartnerAccessManagementView(appearance: appearance)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }

    private var sectionPicker: some View {
        HStack(spacing: 4) {
            ForEach(StaffWorkspaceSection.allCases) { option in
                let selected = section == option
                StaffWorkspaceSectionButton(
                    section: option,
                    selected: selected,
                    isDark: dark
                ) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        section = option
                    }
                }
            }
        }
        .padding(4)
        .background(
            dark
                ? AnyShapeStyle(CosignTheme.darkSoftSurface)
                : AnyShapeStyle(CosignTheme.contentGlassWash),
            in: RoundedRectangle(cornerRadius: 17, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
            .strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 0.9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Section")
        .accessibilityHint("Switch between Creator and Brand sections")
        .accessibilityIdentifier("staffWorkspaceSectionPicker")
    }
}

enum CosignStaffCapability: String, CaseIterable, Identifiable, Hashable {
    case creatorSafetyReportsReview = "creator_safety_reports:review"
    case supportTicketsReview = "support_tickets:review"
    case productAnalyticsRead = "product_analytics:read"
    case accountDeletionReview = "account_deletion:review"
    case referralProgramReview = "referral_program:review"
    case staffAccessManage = "staff_access:manage"
    case auditTrailRead = "audit_trail:read"
    case accountLookupRead = "account_lookup:read"
    case campaignDealsInvestigate = "campaign_deals:investigate"
    case notificationDeliveryRead = "notification_delivery:read"
    case integrationHealthRead = "integration_health:read"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .creatorSafetyReportsReview: "Creator safety reports"
        case .supportTicketsReview: "Support cases"
        case .productAnalyticsRead: "Aggregate product analytics"
        case .accountDeletionReview: "Deletion request review"
        case .referralProgramReview: "Referral program review"
        case .staffAccessManage: "Staff access management"
        case .auditTrailRead: "Audit trail"
        case .accountLookupRead: "Account lookup"
        case .campaignDealsInvestigate: "Campaign and deal investigation"
        case .notificationDeliveryRead: "Notification delivery health"
        case .integrationHealthRead: "Integration and job health"
        }
    }
}

struct CosignStaffAccessMember: Decodable, Identifiable, Equatable {
    let user_id: UUID
    let email: String
    let active: Bool
    let capabilities: [String]
    let granted_at: String
    let revoked_at: String?

    var id: UUID { user_id }
}

fileprivate struct CosignStaffAccessIdentity: Decodable, Equatable {
    let user_id: UUID
    let email: String
}

private struct CosignStaffIdentityLookupParameters: Encodable {
    let p_email: String
}

private struct CosignStaffAccessUpdateParameters: Encodable {
    let p_subject_user_id: UUID
    let p_active: Bool
    let p_capabilities: [String]
    let p_request_id: UUID
}

fileprivate struct CosignStaffAccessUpdateResult: Decodable {
    let user_id: UUID
    let active: Bool
    let capabilities: [String]
}

struct CosignStaffTicketAssignment: Decodable, Equatable {
    let ticket_id: UUID
    let assignee_user_id: UUID
    let assignee_email: String
}

private struct CosignStaffAssignmentListParameters: Encodable {
    let p_ticket_ids: [UUID]
}

struct StaffSupportAssignmentState: Decodable, Equatable {
    let ticket_id: UUID
    let revision: UUID?
    let assignee_user_id: UUID?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        ticket_id = try fields.decode(UUID.self, forKey: .ticket_id)
        revision = try fields.decode(UUID?.self, forKey: .revision)
        assignee_user_id = try fields.decode(UUID?.self, forKey: .assignee_user_id)
    }

    private enum CodingKeys: String, CodingKey { case ticket_id, revision, assignee_user_id }
}

struct StaffSupportAssignmentAttempt: Codable, Equatable {
    let ticketID: UUID
    let assigneeUserID: UUID?
    let expectedRevision: UUID?
    let requestID: UUID
}

private struct StaffSupportAssignmentStateParameters: Encodable {
    let p_ticket_id: UUID
}

struct CosignStaffAssignmentParameters: Encodable {
    let attempt: StaffSupportAssignmentAttempt

    private enum CodingKeys: String, CodingKey {
        case p_ticket_id, p_assignee_user_id, p_expected_revision, p_request_id
    }

    func encode(to encoder: Encoder) throws {
        var parameters = encoder.container(keyedBy: CodingKeys.self)
        try parameters.encode(attempt.ticketID, forKey: .p_ticket_id)
        try parameters.encode(attempt.assigneeUserID, forKey: .p_assignee_user_id)
        try parameters.encode(attempt.expectedRevision, forKey: .p_expected_revision)
        try parameters.encode(attempt.requestID, forKey: .p_request_id)
    }
}

struct StaffSupportAssignmentResult: Decodable {
    enum Outcome: String, Decodable {
        case applied, replayed, changed
    }

    let state: StaffSupportAssignmentState
    let outcome: Outcome

    init(from decoder: Decoder) throws {
        state = try StaffSupportAssignmentState(from: decoder)
        let result = try decoder.container(keyedBy: CodingKeys.self)
        outcome = try result.decode(Outcome.self, forKey: .outcome)
    }

    private enum CodingKeys: String, CodingKey { case outcome }
}

enum StaffSupportAssignmentError: Error {
    case rejected
}

private enum CosignStaffAccessServiceError: LocalizedError {
    case signedInAccountChanged
    case invalidInput
    case invalidResponse
    case unavailable

    var errorDescription: String? {
        switch self {
        case .signedInAccountChanged:
            "The signed-in account changed. Reload staff access before continuing."
        case .invalidInput:
            "Check the account email and selected staff permissions."
        case .invalidResponse:
            "Cosign couldn’t verify the staff access update. Refresh before continuing."
        case .unavailable:
            "Staff access management is unavailable for this account or session."
        }
    }
}

enum CosignStaffAccessService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func list(expectedOwnerID: UUID) async throws -> [CosignStaffAccessMember] {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignStaffAccessMember] = try await context.requestClient
                .rpc("list_cosign_staff_access")
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count <= 250,
                  Set(rows.map(\.user_id)).count == rows.count,
                  rows.allSatisfy(validMember) else {
                throw CosignStaffAccessServiceError.invalidResponse
            }
            return rows
        } catch let error as CosignStaffAccessServiceError {
            throw error
        } catch {
            throw CosignStaffAccessServiceError.unavailable
        }
    }

    fileprivate static func findIdentity(
        email: String, expectedOwnerID: UUID
    ) async throws -> CosignStaffAccessIdentity {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized == email.trimmingCharacters(in: .whitespacesAndNewlines),
              normalized.unicodeScalars.count <= 320,
              normalized.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil else {
            throw CosignStaffAccessServiceError.invalidInput
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignStaffAccessIdentity] = try await context.requestClient
                .rpc("find_cosign_account_for_staff_access", params: CosignStaffIdentityLookupParameters(
                    p_email: normalized
                ))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let identity = rows.first,
                  identity.email.caseInsensitiveCompare(normalized) == .orderedSame else {
                throw CosignStaffAccessServiceError.invalidResponse
            }
            return identity
        } catch let error as CosignStaffAccessServiceError {
            throw error
        } catch {
            throw CosignStaffAccessServiceError.unavailable
        }
    }

    fileprivate static func setAccess(
        userID: UUID,
        active: Bool,
        capabilities: Set<CosignStaffCapability>,
        requestID: UUID,
        expectedOwnerID: UUID
    ) async throws -> CosignStaffAccessUpdateResult {
        guard active || capabilities.isEmpty else {
            throw CosignStaffAccessServiceError.invalidInput
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignStaffAccessUpdateResult] = try await context.requestClient
                .rpc("set_cosign_staff_access", params: CosignStaffAccessUpdateParameters(
                    p_subject_user_id: userID,
                    p_active: active,
                    p_capabilities: capabilities.map(\.rawValue).sorted(),
                    p_request_id: requestID
                ))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let result = rows.first,
                  result.user_id == userID, result.active == active,
                  Set(result.capabilities) == Set(capabilities.map(\.rawValue)) else {
                throw CosignStaffAccessServiceError.invalidResponse
            }
            return result
        } catch let error as CosignStaffAccessServiceError {
            throw error
        } catch {
            throw CosignStaffAccessServiceError.unavailable
        }
    }

    static func assignments(
        ticketIDs: [UUID], expectedOwnerID: UUID
    ) async throws -> [CosignStaffTicketAssignment] {
        guard !ticketIDs.isEmpty, ticketIDs.count <= 100,
              Set(ticketIDs).count == ticketIDs.count else {
            throw CosignStaffAccessServiceError.invalidInput
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [CosignStaffTicketAssignment] = try await context.requestClient
                .rpc("list_support_ticket_assignments", params: CosignStaffAssignmentListParameters(
                    p_ticket_ids: ticketIDs
                ))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard Set(rows.map(\.ticket_id)).count == rows.count,
                  rows.allSatisfy({ ticketIDs.contains($0.ticket_id)
                    && $0.assignee_email.unicodeScalars.count <= 320
                    && $0.assignee_email.contains("@") }) else {
                throw CosignStaffAccessServiceError.invalidResponse
            }
            return rows
        } catch let error as CosignStaffAccessServiceError {
            throw error
        } catch {
            throw CosignStaffAccessServiceError.unavailable
        }
    }

    static func assignmentState(
        ticketID: UUID, expectedOwnerID: UUID
    ) async throws -> StaffSupportAssignmentState {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let rows: [StaffSupportAssignmentState] = try await context.requestClient
            .rpc("get_support_ticket_assignment_state", params: StaffSupportAssignmentStateParameters(
                p_ticket_id: ticketID
            ))
            .execute()
            .value
        try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let state = rows.first, state.ticket_id == ticketID,
              state.assignee_user_id == nil || state.revision != nil else {
            throw CosignStaffAccessServiceError.invalidResponse
        }
        return state
    }

    static func assign(
        _ attempt: StaffSupportAssignmentAttempt, expectedOwnerID: UUID
    ) async throws -> StaffSupportAssignmentResult {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        do {
            let rows: [StaffSupportAssignmentResult] = try await context.requestClient
                .rpc("assign_support_ticket_if_current", params: CosignStaffAssignmentParameters(attempt: attempt))
                .execute()
                .value
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard rows.count == 1, let result = rows.first,
                  result.state.ticket_id == attempt.ticketID,
                  result.state.assignee_user_id == nil || result.state.revision != nil,
                  result.outcome != .applied || result.state.assignee_user_id == attempt.assigneeUserID else {
                throw CosignStaffAccessServiceError.invalidResponse
            }
            return result
        } catch let error as PostgrestError where error.code == "22023" {
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            throw StaffSupportAssignmentError.rejected
        }
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> RequestContext {
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            guard session.user.id == expectedOwnerID else {
                throw CosignStaffAccessServiceError.signedInAccountChanged
            }
            let requestClient = try CosignBackend.client(accessToken: session.accessToken)
            let context = RequestContext(
                authClient: authClient, requestClient: requestClient, ownerID: session.user.id
            )
            try await verifyOwner(context, expectedOwnerID: expectedOwnerID)
            return context
        } catch let error as CosignStaffAccessServiceError {
            throw error
        } catch {
            throw CosignStaffAccessServiceError.unavailable
        }
    }

    private static func verifyOwner(
        _ context: RequestContext, expectedOwnerID: UUID
    ) async throws {
        do {
            guard context.ownerID == expectedOwnerID,
                  context.authClient.auth.currentSession?.user.id == expectedOwnerID else {
                throw CosignStaffAccessServiceError.signedInAccountChanged
            }
        } catch let error as CosignStaffAccessServiceError {
            throw error
        } catch {
            throw CosignStaffAccessServiceError.unavailable
        }
    }

    private static func validMember(_ member: CosignStaffAccessMember) -> Bool {
        guard member.email.unicodeScalars.count <= 320,
              member.email.contains("@"),
              Set(member.capabilities).count == member.capabilities.count else { return false }
        return member.capabilities.allSatisfy { value in
            CosignStaffCapability(rawValue: value) != nil
        }
    }
}

private struct StaffAccessManagementView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @State private var ownerID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var members: [CosignStaffAccessMember] = []
    @State private var email = ""
    @State private var candidate: CosignStaffAccessIdentity?
    @State private var selectedCapabilities: Set<CosignStaffCapability> = [.supportTicketsReview]
    @State private var expandedMemberID: UUID?
    @State private var editingCapabilities: Set<CosignStaffCapability> = []
    @State private var pendingRequestID: UUID?
    @State private var isLoading = true
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var notice: String?

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    accessPolicy
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let notice {
                        Label(notice, systemImage: "checkmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    addStaffSection
                    staffList
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("Staff access")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || isBusy)
                .accessibilityLabel("Refresh staff access")
            }
        }
        .task { await load() }
        .task { await watchAuthChanges() }
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private var accessPolicy: some View {
        Label {
            Text("Only an authorized staff administrator can manage roles. Accounts must already exist and be email-confirmed; this screen never sends an invitation or email.")
        } icon: {
            Image(systemName: "lock.shield")
        }
        .font(.caption)
        .foregroundStyle(muted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
    }

    private var addStaffSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add an existing account")
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            TextField("Confirmed account email", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(border, lineWidth: 1))
                .disabled(isBusy)
                .accessibilityLabel("Confirmed account email")
            Button(isBusy ? "Checking account…" : "Find account") {
                Task { await findAccount() }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark))
            .background(CosignTheme.purple, in: Capsule())
            .disabled(isBusy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let candidate {
                VStack(alignment: .leading, spacing: 12) {
                    Text(candidate.email)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .textSelection(.enabled)
                    capabilityPicker(selection: $selectedCapabilities)
                    Button(isBusy ? "Saving…" : "Grant staff access") {
                        Task { await saveAccess(userID: candidate.user_id, active: true,
                                                capabilities: selectedCapabilities) }
                    }
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark))
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(isBusy || selectedCapabilities.isEmpty)
                }
                .padding(14)
                .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.selectionSurface(isDark: false),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(border, lineWidth: 1))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(border, lineWidth: 1))
    }

    private var staffList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Staff accounts")
                    .font(.headline)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(members.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
            }
            if isLoading && members.isEmpty {
                ProgressView("Loading staff access…")
                    .tint(accent)
                    .frame(maxWidth: .infinity, minHeight: 84)
            } else if members.isEmpty && errorMessage == nil {
                Text("No separately provisioned staff accounts.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15)
                    .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(members.enumerated()), id: \.element.user_id) { index, member in
                        staffMemberRow(member)
                        if index < members.count - 1 {
                            Rectangle().fill(border.opacity(0.72)).frame(height: 1)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(border, lineWidth: 1))
            }
        }
    }

    private func staffMemberRow(_ member: CosignStaffAccessMember) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(member.email)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(member.active ? "Active staff" : "Revoked")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(member.active ? accent : muted)
                }
                Spacer(minLength: 4)
                Button(expandedMemberID == member.user_id ? "Done" : "Edit") {
                    if expandedMemberID == member.user_id {
                        expandedMemberID = nil
                        pendingRequestID = nil
                    } else {
                        expandedMemberID = member.user_id
                        editingCapabilities = Set(member.capabilities.compactMap(CosignStaffCapability.init(rawValue:)))
                        pendingRequestID = nil
                        errorMessage = nil
                        notice = nil
                    }
                }
                .font(.caption.weight(.semibold))
                .frame(minWidth: 52, minHeight: 44)
                .foregroundStyle(accent)
                .disabled(isBusy)
                .accessibilityLabel("\(expandedMemberID == member.user_id ? "Close" : "Edit") permissions for \(member.email)")
            }
            Text(member.capabilities.compactMap(CosignStaffCapability.init(rawValue:)).map(\.title).joined(separator: " · ").isEmpty
                 ? "No capabilities"
                 : member.capabilities.compactMap(CosignStaffCapability.init(rawValue:)).map(\.title).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if expandedMemberID == member.user_id {
                capabilityPicker(selection: $editingCapabilities)
                HStack(spacing: 10) {
                    Button(isBusy ? "Saving…" : member.active ? "Save permissions" : "Reactivate") {
                        Task { await saveAccess(userID: member.user_id, active: true,
                                                capabilities: editingCapabilities) }
                    }
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark))
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(isBusy || editingCapabilities.isEmpty)
                    if member.active {
                        Button(isBusy ? "Updating…" : "Revoke") {
                            Task { await saveAccess(userID: member.user_id, active: false, capabilities: []) }
                        }
                        .font(.caption.weight(.bold))
                        .frame(minWidth: 82, minHeight: 44)
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .disabled(isBusy)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    private func capabilityPicker(
        selection: Binding<Set<CosignStaffCapability>>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(CosignStaffCapability.allCases) { capability in
                Toggle(isOn: Binding(
                    get: { selection.wrappedValue.contains(capability) },
                    set: { isSelected in
                        if isSelected { selection.wrappedValue.insert(capability) }
                        else { selection.wrappedValue.remove(capability) }
                        pendingRequestID = nil
                    }
                )) {
                    Text(capability.title)
                        .font(.caption)
                        .foregroundStyle(ink)
                }
                .tint(accent)
                .disabled(isBusy)
                .accessibilityHint("Grants the \(capability.title.lowercased()) staff capability")
            }
        }
        .padding(.vertical, 2)
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSnapshot = StaffSensitiveSessionSnapshot(
                ownerID: session?.user.id,
                accessToken: session?.accessToken
            )
            let shouldInvalidate = StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(
                event: event.rawValue,
                previous: authSessionSnapshot,
                next: nextSnapshot
            )
            authSessionSnapshot = nextSnapshot
            guard shouldInvalidate else { continue }

            clearOwnerData()
            ownerID = session?.user.id
            email = ""
            notice = nil
            await load()
        }
    }

    @MainActor
    private func load() async {
        guard let activeOwner = currentUserID() else {
            isLoading = false
            members = []
            errorMessage = "Sign in with an authorized staff administrator to manage staff access."
            return
        }
        if ownerID != activeOwner {
            ownerID = activeOwner
            members = []
            candidate = nil
            expandedMemberID = nil
            pendingRequestID = nil
        }
        isLoading = true
        do {
            members = try await CosignStaffAccessService.list(expectedOwnerID: activeOwner)
            guard currentUserID() == activeOwner else {
                clearOwnerData()
                return
            }
            errorMessage = nil
        } catch {
            members = []
            candidate = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? CosignStaffAccessServiceError.unavailable.localizedDescription
        }
        isLoading = false
    }

    @MainActor
    private func findAccount() async {
        guard let activeOwner = ownerID, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        notice = nil
        do {
            let identity = try await CosignStaffAccessService.findIdentity(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                expectedOwnerID: activeOwner
            )
            guard currentUserID() == activeOwner else {
                clearOwnerData()
                return
            }
            candidate = identity
            selectedCapabilities = [.supportTicketsReview]
            pendingRequestID = nil
        } catch {
            candidate = nil
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? CosignStaffAccessServiceError.unavailable.localizedDescription
        }
        isBusy = false
    }

    @MainActor
    private func saveAccess(
        userID: UUID, active: Bool, capabilities: Set<CosignStaffCapability>
    ) async {
        guard let activeOwner = ownerID, !isBusy else { return }
        if pendingRequestID == nil { pendingRequestID = UUID() }
        let requestID = pendingRequestID!
        isBusy = true
        errorMessage = nil
        notice = nil
        do {
            _ = try await CosignStaffAccessService.setAccess(
                userID: userID,
                active: active,
                capabilities: capabilities,
                requestID: requestID,
                expectedOwnerID: activeOwner
            )
            guard currentUserID() == activeOwner else {
                clearOwnerData()
                return
            }
            pendingRequestID = nil
            candidate = nil
            email = ""
            expandedMemberID = nil
            notice = active ? "Staff access updated." : "Staff access revoked immediately."
            members = try await CosignStaffAccessService.list(expectedOwnerID: activeOwner)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? CosignStaffAccessServiceError.unavailable.localizedDescription
        }
        isBusy = false
    }

    @MainActor
    private func clearOwnerData() {
        ownerID = currentUserID()
        members = []
        candidate = nil
        selectedCapabilities = [.supportTicketsReview]
        editingCapabilities = []
        expandedMemberID = nil
        pendingRequestID = nil
        isBusy = false
        isLoading = ownerID != nil
        errorMessage = ownerID == nil
            ? "Sign in with an authorized staff administrator to manage staff access."
            : "The signed-in account changed. Refresh staff access before continuing."
    }

    private func currentUserID() -> UUID? {
        do { return try CosignBackend.client.auth.currentSession?.user.id }
        catch { return nil }
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}
