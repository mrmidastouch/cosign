import SwiftUI
import Supabase
import OSLog

private let workspaceRouteLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.cosign.app",
    category: "workspace-routing"
)

private func logWorkspaceRouteFailure(_ error: Error) {
    let failure = error as? WorkspaceLoadFailure
    let underlying = failure?.underlyingError ?? error
    let errorType = String(describing: type(of: underlying))
    let errorCode = (underlying as? PostgrestError)?.code ?? String((underlying as NSError).code)
    let authCode = (underlying as? AuthError)?.errorCode.rawValue ?? "none"
    let localSession = failure?.localSessionAvailable.map { $0 ? "present" : "missing" } ?? "unknown"
    let stage = failure?.stage ?? .workspaceRoute
    // Keep account details, IDs, tokens, and backend response bodies out of logs.
    workspaceRouteLogger.error(
        "Workspace resolution failed at \(stage.rawValue, privacy: .public); error=\(errorType, privacy: .public) authCode=\(authCode, privacy: .public) localSession=\(localSession, privacy: .public) code=\(errorCode, privacy: .public)"
    )
}

enum CreatorDeskDashboardPolicy {
    struct CampaignVersion: Hashable {
        let campaignID: UUID
        let version: Int
    }

    static func activeDealCountLabel(_ count: Int) -> String {
        "\(count) active \(count == 1 ? "deal" : "deals")"
    }

    static func shouldShowRefreshWarning<Item>(for items: [Item], didFail: Bool) -> Bool {
        didFail && !items.isEmpty
    }

    static func shouldShowCampaign(
        campaignID: UUID,
        publishedVersion: Int,
        appliedVersions: Set<CampaignVersion>,
        activeDealVersions: Set<CampaignVersion>
    ) -> Bool {
        let version = CampaignVersion(campaignID: campaignID, version: publishedVersion)
        return !appliedVersions.contains(version) && !activeDealVersions.contains(version)
    }

    static func requiresOwnerReset(activeOwnerID: UUID?, displayedOwnerID: UUID?) -> Bool {
        activeOwnerID != displayedOwnerID
    }

    static func acceptsRefresh(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?,
        displayedOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration &&
            requestOwnerID == currentOwnerID &&
            requestOwnerID == displayedOwnerID
    }
}

enum BrandDeskCampaignRefreshPolicy {
    private static let accessFailureCodes: Set<String> = [
        "42501", "28000", "PGRST301", "PGRST302", "PGRST303"
    ]

    static func shouldRetainLastConfirmedSnapshot(
        hasConfirmedSnapshot: Bool,
        workspaceWasVerified: Bool,
        errorCode: String?,
        authenticationFailed: Bool
    ) -> Bool {
        hasConfirmedSnapshot && workspaceWasVerified && !authenticationFailed &&
            !accessFailureCodes.contains(errorCode ?? "")
    }

    static func shouldShowRefreshWarning(hasConfirmedSnapshot: Bool, didFail: Bool) -> Bool {
        hasConfirmedSnapshot && didFail
    }

    static func snapshotMatchesWorkspace(loadedWorkspaceID: UUID?, requestedWorkspaceID: UUID) -> Bool {
        loadedWorkspaceID == requestedWorkspaceID
    }
}

private let creatorProgressionClaimLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.cosign.app",
    category: "creator-progression"
)

@MainActor
private func publishCreatorWidgetSnapshot(
    _ snapshot: CreatorProgressionSnapshot?,
    binding: CreatorWidgetBinding?
) async {
    guard let snapshot, let binding else { return }
    CreatorWidgetTimelineBridge.update(snapshot: snapshot, binding: binding)
}

@MainActor
private func refreshCreatorWidgetSnapshot(ownerID: UUID) async {
    do {
        let client = try CosignBackend.client
        guard client.auth.currentSession?.user.id == ownerID else { return }
        let widgetBinding = CreatorWidgetTimelineBridge.currentBinding(for: ownerID)
        let snapshot = try await CreatorProgressionService.load(expectedOwnerID: ownerID)
        guard client.auth.currentSession?.user.id == ownerID else { return }
        await publishCreatorWidgetSnapshot(snapshot, binding: widgetBinding)
    } catch {
        let errorType = String(describing: type(of: error))
        creatorProgressionClaimLogger.error(
            "Creator widget progress refresh failed; error=\(errorType, privacy: .public)"
        )
    }
}

/// Claims the server-checked login reward when enabled and refreshes the
/// progress widget without delaying workspace routing.
/// The saved profile time zone remains authoritative; the device zone is only
/// used by the service to initialize a preference that has never been set.
private func claimCreatorLoginRewardInBackground() {
#if DEBUG
    // A focused Staging UI run can exercise Creator routes without changing
    // Credits or streak state or refreshing the widget.
    guard !ProcessInfo.processInfo.arguments.contains(
        "-cosign.skipCreatorLoginRewardForUITests"
    ) else { return }
#endif
    Task {
        do {
            let client = try CosignBackend.client
            let ownerID = try await client.auth.session.user.id
            _ = try await CreatorProgressionService.checkIn(
                timeZoneIdentifier: TimeZone.autoupdatingCurrent.identifier,
                expectedOwnerID: ownerID
            )
            await refreshCreatorWidgetSnapshot(ownerID: ownerID)
        } catch {
            let errorType = String(describing: type(of: error))
            creatorProgressionClaimLogger.error(
                "Creator login reward claim failed; error=\(errorType, privacy: .public)"
            )
        }
    }
}

struct CosignNavigationGlyph: View {
    let name: String
    let color: Color
    var selected = false

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            let offsetX = (size.width - 24 * scale) / 2
            let offsetY = (size.height - 24 * scale) / 2
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
            }
            func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                CGRect(x: offsetX + x * scale, y: offsetY + y * scale,
                       width: width * scale, height: height * scale)
            }

            var paths: [Path] = []
            switch name {
            case "board", "rectangle.stack":
                // Three offset work cards, each with its own compact task mark.
                var cards = Path()
                cards.addRoundedRect(in: rect(3, 5, 5, 14), cornerSize: CGSize(width: 1.8 * scale, height: 1.8 * scale))
                cards.move(to: point(4.5, 8)); cards.addLine(to: point(6.5, 8))
                cards.move(to: point(4.5, 11)); cards.addLine(to: point(6.5, 11))
                cards.addRoundedRect(in: rect(9.5, 3.5, 5, 17), cornerSize: CGSize(width: 1.8 * scale, height: 1.8 * scale))
                cards.move(to: point(11, 7)); cards.addLine(to: point(13, 7))
                cards.move(to: point(11, 10)); cards.addLine(to: point(13, 10))
                cards.addRoundedRect(in: rect(16, 7, 5, 12), cornerSize: CGSize(width: 1.8 * scale, height: 1.8 * scale))
                cards.move(to: point(17.5, 10.5)); cards.addLine(to: point(19.5, 10.5))
                paths.append(cards)
            case "campaigns":
                // A brief paired with a small campaign spark, not a generic stack.
                var brief = Path(roundedRect: rect(3.5, 5, 14, 16), cornerSize: CGSize(width: 2.8 * scale, height: 2.8 * scale))
                brief.move(to: point(7, 9)); brief.addLine(to: point(13, 9))
                brief.move(to: point(7, 12.5)); brief.addLine(to: point(13.5, 12.5))
                brief.move(to: point(7, 16)); brief.addLine(to: point(11, 16))
                paths.append(brief)
                var spark = Path()
                spark.move(to: point(18, 3)); spark.addLine(to: point(18, 8))
                spark.move(to: point(15.5, 5.5)); spark.addLine(to: point(20.5, 5.5))
                spark.move(to: point(16.2, 3.7)); spark.addLine(to: point(19.8, 7.3))
                spark.move(to: point(19.8, 3.7)); spark.addLine(to: point(16.2, 7.3))
                paths.append(spark)
            case "community", "person.2":
                // Two voices meet around one shared conversation line.
                var conversation = Path(roundedRect: rect(2.5, 3.5, 15, 12), cornerSize: CGSize(width: 4 * scale, height: 4 * scale))
                conversation.move(to: point(6, 15)); conversation.addLine(to: point(4.5, 18)); conversation.addLine(to: point(9, 15))
                conversation.addRoundedRect(in: rect(9, 9, 12.5, 10), cornerSize: CGSize(width: 3.5 * scale, height: 3.5 * scale))
                conversation.move(to: point(13, 13)); conversation.addLine(to: point(18, 13))
                conversation.move(to: point(13, 16)); conversation.addLine(to: point(16.5, 16))
                paths.append(conversation)
            case "creators":
                var creators = Path()
                creators.addEllipse(in: rect(8, 3.2, 7.2, 7.2))
                creators.addEllipse(in: rect(16.8, 6.5, 4.5, 4.5))
                creators.move(to: point(3, 20.5))
                creators.addCurve(to: point(19.5, 18.5), control1: point(4.5, 12.3), control2: point(16.8, 12.3))
                creators.move(to: point(17.6, 13.4))
                creators.addCurve(to: point(22, 18), control1: point(21.1, 13.5), control2: point(22, 15.4))
                paths.append(creators)
            case "deals":
                // A single joined ribbon reads as a partnership at tab size.
                // The crossing is intentionally open so the two sides stay
                // distinct in both the inactive and selected stroke weights.
                var leftLink = Path()
                leftLink.move(to: point(8.6, 4.1))
                leftLink.addCurve(to: point(6.2, 11.9), control1: point(4.8, 3.8), control2: point(3.7, 9.1))
                leftLink.addLine(to: point(10.1, 16.1))
                leftLink.addCurve(to: point(15.5, 15.8), control1: point(11.6, 17.9), control2: point(14.3, 17.8))
                leftLink.addLine(to: point(17.7, 13.7))
                paths.append(leftLink)

                var rightLink = Path()
                rightLink.move(to: point(15.4, 4.1))
                rightLink.addCurve(to: point(17.8, 11.9), control1: point(19.2, 3.8), control2: point(20.3, 9.1))
                rightLink.addLine(to: point(13.9, 16.1))
                rightLink.addCurve(to: point(8.5, 15.8), control1: point(12.4, 17.9), control2: point(9.7, 17.8))
                rightLink.addLine(to: point(6.3, 13.7))
                paths.append(rightLink)
            case "training", "book.closed":
                var lesson = Path()
                lesson.move(to: point(12, 19)); lesson.addCurve(to: point(3.5, 16.5), control1: point(8, 17), control2: point(5.5, 16))
                lesson.addLine(to: point(3.5, 5)); lesson.addCurve(to: point(12, 7), control1: point(6.5, 3.8), control2: point(9.2, 5.4))
                lesson.move(to: point(12, 19)); lesson.addCurve(to: point(20.5, 16.5), control1: point(16, 17), control2: point(18.5, 16))
                lesson.addLine(to: point(20.5, 5)); lesson.addCurve(to: point(12, 7), control1: point(17.5, 3.8), control2: point(14.8, 5.4))
                lesson.move(to: point(12, 7)); lesson.addLine(to: point(12, 19))
                lesson.move(to: point(5.5, 10)); lesson.addLine(to: point(9, 10.8))
                lesson.move(to: point(14.5, 10.8)); lesson.addLine(to: point(18, 10))
                paths.append(lesson)
            case "office":
                // A shared worktable with two distinct seats.
                var workspace = Path()
                workspace.move(to: point(3, 10)); workspace.addCurve(to: point(21, 10), control1: point(7, 9.2), control2: point(17, 9.2))
                workspace.move(to: point(5, 11)); workspace.addLine(to: point(5, 15))
                workspace.move(to: point(19, 11)); workspace.addLine(to: point(19, 15))
                workspace.move(to: point(8, 13)); workspace.addRoundedRect(in: rect(8, 12, 8, 3), cornerSize: CGSize(width: 1 * scale, height: 1 * scale))
                workspace.move(to: point(12, 15)); workspace.addLine(to: point(12, 19))
                workspace.move(to: point(9, 19)); workspace.addLine(to: point(15, 19))
                workspace.addRoundedRect(in: rect(3.5, 4, 5, 4), cornerSize: CGSize(width: 1.8 * scale, height: 1.8 * scale))
                workspace.addRoundedRect(in: rect(15.5, 4, 5, 4), cornerSize: CGSize(width: 1.8 * scale, height: 1.8 * scale))
                paths.append(workspace)
            case "person.crop.circle":
                var profile = Path(roundedRect: rect(3, 4, 18, 16), cornerSize: CGSize(width: 3 * scale, height: 3 * scale))
                profile.addEllipse(in: rect(6.5, 7, 5, 5))
                profile.move(to: point(5.5, 17.5))
                profile.addCurve(to: point(12.5, 17.5), control1: point(5.8, 13.6), control2: point(12.2, 13.6))
                profile.move(to: point(14.5, 8.5)); profile.addLine(to: point(18.5, 8.5))
                profile.move(to: point(14.5, 12)); profile.addLine(to: point(18.5, 12))
                profile.move(to: point(14.5, 15.5)); profile.addLine(to: point(17, 15.5))
                paths.append(profile)
            case "contracts":
                var contract = Path(roundedRect: rect(5, 3, 14, 18), cornerSize: CGSize(width: 2.5 * scale, height: 2.5 * scale))
                contract.move(to: point(14, 3.5)); contract.addLine(to: point(14, 8)); contract.addLine(to: point(18.5, 8))
                contract.move(to: point(7.5, 11)); contract.addLine(to: point(16.5, 11))
                contract.move(to: point(7.5, 14)); contract.addLine(to: point(13, 14))
                contract.move(to: point(7.5, 18)); contract.addCurve(to: point(15.5, 16), control1: point(9.4, 20), control2: point(12.4, 13.5))
                contract.addLine(to: point(17, 17.5))
                paths.append(contract)
            case "inbox":
                var inbox = Path(roundedRect: rect(3, 4, 18, 15), cornerSize: CGSize(width: 3.5 * scale, height: 3.5 * scale))
                inbox.move(to: point(6.5, 8)); inbox.addLine(to: point(17.5, 8))
                inbox.move(to: point(6.5, 11)); inbox.addLine(to: point(14, 11))
                inbox.move(to: point(8.5, 15)); inbox.addCurve(to: point(15.5, 15), control1: point(9, 19), control2: point(15, 19))
                paths.append(inbox)
            default:
                paths.append(line(from: point(4, 12), to: point(20, 12)))
            }

            let lineWidth = selected ? 2.1 : 1.85
            let stroke = GraphicsContext.Shading.color(color)
            for path in paths {
                context.stroke(path, with: stroke, style: StrokeStyle(lineWidth: lineWidth * scale, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

private func line(from start: CGPoint, to end: CGPoint) -> Path {
    var path = Path()
    path.move(to: start)
    path.addLine(to: end)
    return path
}

private extension View {
    func cosignRoleDeskFloatingNavigationSurface(isDark: Bool) -> some View {
        cosignFloatingNavigationSurface(isDark: isDark)
    }
}

struct CosignWorkspaceNavigationTab: View {
    let title: String
    let glyph: String
    let selected: Bool
    let disabled: Bool
    let isDark: Bool
    let accessibilityGrid: Bool
    var unavailableReason: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var navigationTitleSize: CGFloat = 11.5
    @ScaledMetric(relativeTo: .caption) private var accessibilityNavigationTitleSize: CGFloat = 12

    private var selectedTitleColor: Color { isDark ? CosignTheme.darkCanvas : .white }
    private var inactiveTitleColor: Color {
        isDark ? CosignTheme.darkNavigationMuted : CosignTheme.navigationMuted
    }
    private var tabForeground: Color { selected ? selectedTitleColor : inactiveTitleColor }
    private var navigationForegroundOpacity: Double { disabled ? 0.72 : 1 }
    private var lockedTraining: Bool { title == "Training" && disabled }
    private var selectionShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: accessibilityGrid ? 19 : 16, style: .continuous)
    }
    var body: some View {
        VStack(spacing: 5) {
            navigationGlyph
                .frame(width: accessibilityGrid ? 28 : 26, height: accessibilityGrid ? 28 : 26)
                .overlay(alignment: .topTrailing) {
                    if lockedTraining {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(isDark ? CosignTheme.darkInk : CosignTheme.ink)
                            .padding(3)
                            .background(isDark ? CosignTheme.darkSurface : .white, in: Circle())
                            .overlay(Circle().strokeBorder(isDark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 0.7))
                            .offset(x: 4, y: -3)
                            .accessibilityHidden(true)
                    }
                }
                .scaleEffect(selected ? 1.06 : 0.96)
            navigationTitle
        }
        .padding(.horizontal, accessibilityGrid ? 4 : 2)
        .padding(.vertical, accessibilityGrid ? 8 : 5)
        .frame(minWidth: 44, maxWidth: .infinity, minHeight: accessibilityGrid ? 82 : 62,
               alignment: .center)
        .background {
            if selected {
                selectedSurface.padding(2)
            }
        }
        .foregroundStyle(tabForeground.opacity(navigationForegroundOpacity))
        .contentShape(RoundedRectangle(cornerRadius: accessibilityGrid ? 20 : 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(lockedTraining
            ? (selected ? "Selected, locked" : "Unavailable, locked")
            : selected ? "Selected" : disabled ? "Unavailable" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(lockedTraining
            ? (unavailableReason ?? CreatorTrainingAvailabilityCopy.unavailableReason)
            : selected ? "Current destination." : disabled
            ? (unavailableReason ?? "This section isn’t available yet.")
            : "Open \(title).")
        // A per-destination glassEffectID made the active pill travel across
        // the dock and visually smear the glyphs during route changes. Keep
        // the native glass surface local to the selected tab and fade state.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selected)
    }

    @ViewBuilder
    private var navigationTitle: some View {
        if accessibilityGrid {
            Text(accessibilityGridTitle)
                .font(.system(
                    size: min(accessibilityNavigationTitleSize, 18),
                    weight: selected ? .bold : .semibold,
                    design: .rounded
                ))
                .foregroundStyle(tabForeground.opacity(navigationForegroundOpacity))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(title)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(compactTitle)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.system(size: navigationTitleSize, weight: selected ? .bold : .semibold, design: .rounded))
            .foregroundStyle(tabForeground.opacity(navigationForegroundOpacity))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
        }
    }

    private var accessibilityGridTitle: String {
        title == "Community" ? "Social" : title
    }

    /// Small phones keep full accessibility names while showing a short visual
    /// label when the dock cannot fit every complete word at a usable size.
    private var compactTitle: String {
        switch title {
        case "Community": "Social"
        case "Campaigns": "Campaign"
        case "Creators": "Creator"
        case "Contracts": "Contract"
        case "Training": "Learn"
        default: title
        }
    }

    @ViewBuilder
    private var navigationGlyph: some View {
        if glyph == "desk" {
            // Use the same optical-centering correction as Cosign's other N marks.
            CosignMarkArtwork(
                size: accessibilityGrid ? 26 : 23,
                tint: tabForeground.opacity(navigationForegroundOpacity)
            )
                .accessibilityHidden(true)
        } else {
            CosignNavigationGlyph(
                name: glyph,
                color: tabForeground.opacity(navigationForegroundOpacity),
                selected: selected
            )
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var selectedSurface: some View {
        // Keep the selection surface opaque enough for reliable icon/text
        // contrast. The surrounding dock remains native Liquid Glass; stacking
        // a second glass effect over the selected label washed it out.
        selectionShape
            .fill(CosignTheme.selectionAccent(isDark: isDark))
            .overlay(selectionShape.strokeBorder(
                Color.white.opacity(isDark ? 0.54 : 0.38),
                lineWidth: accessibilityGrid ? 1.1 : 0.9
            ))
    }
}

/// A locked destination that opens its status page without exposing course content.
struct CreatorTrainingLockedNavigationItem: View {
    var selected = false
    let isDark: Bool
    let onSelect: () -> Void
    var accessibilityGrid = false

    var body: some View {
        Button(action: onSelect) {
            CosignWorkspaceNavigationTab(
                title: "Training",
                glyph: "training",
                selected: selected,
                disabled: true,
                isDark: isDark,
                accessibilityGrid: accessibilityGrid,
                unavailableReason: CreatorTrainingAvailabilityCopy.unavailableReason
            )
        }
        .buttonStyle(CosignNavigationPressStyle())
        .accessibilityLabel("Training")
        .accessibilityValue(selected ? "Selected, locked" : "Locked")
        .accessibilityHint(CreatorTrainingAvailabilityCopy.navigationHint)
        .accessibilityIdentifier("creator-destination-training")
    }
}

private struct DeskInformationCardSurface: ViewModifier {
    let isDark: Bool
    let cornerRadius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background {
                if isDark {
                    shape.fill(CosignTheme.darkSurface)
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                if isDark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                }
            }
    }
}

private extension View {
    func deskInformationCard(isDark: Bool, cornerRadius: CGFloat = 18) -> some View {
        modifier(DeskInformationCardSurface(isDark: isDark, cornerRadius: cornerRadius))
    }
}

private enum DeskRouteState {
    case checking
    case failed
    case onboarding
    case staff
    case partner
    case creator
    case creatorSetup(displayName: String, handle: String, draft: CreatorOnboardingDraft)
    case brand(workspaceID: UUID, profileID: UUID, name: String)
    case brandAwaitingOwner(workspaceID: UUID, name: String)
    case chooseBrand([BrandWorkspaceOption])
}

struct AuthenticatedWorkspaceRouterView: View {
    let onSignOutRequested: () -> Void
    let pendingPushNotificationID: UUID?
    let onPushNotificationRouted: (UUID) -> Void
    let pendingCreatorProgressRoute: Bool
    let onCreatorProgressRouteRouted: () -> Void
    let pendingCreatorBoardRoute: Bool
    let pendingCreatorBoardCampaignID: UUID?
    let onCreatorBoardRouteRouted: () -> Void
    let pendingCreatorCalendarRoute: Bool
    let pendingCreatorCalendarDealID: UUID?
    let onCreatorCalendarRouteRouted: () -> Void
    let pendingPublicProfileHandle: String?
    let onPublicProfileRouted: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.setCreatorWidgetSessionAccess) private var setCreatorWidgetSessionAccess
    init(onSignOutRequested: @escaping () -> Void = {}) {
        self.onSignOutRequested = onSignOutRequested
        pendingPushNotificationID = nil
        onPushNotificationRouted = { _ in }
        pendingCreatorProgressRoute = false
        onCreatorProgressRouteRouted = {}
        pendingCreatorBoardRoute = false
        pendingCreatorBoardCampaignID = nil
        onCreatorBoardRouteRouted = {}
        pendingCreatorCalendarRoute = false
        pendingCreatorCalendarDealID = nil
        onCreatorCalendarRouteRouted = {}
        pendingPublicProfileHandle = nil
        onPublicProfileRouted = { _ in }
    }

    init(
        onSignOutRequested: @escaping () -> Void = {},
        pendingPushNotificationID: UUID?,
        onPushNotificationRouted: @escaping (UUID) -> Void,
        pendingCreatorProgressRoute: Bool = false,
        onCreatorProgressRouteRouted: @escaping () -> Void = {},
        pendingCreatorBoardRoute: Bool = false,
        pendingCreatorBoardCampaignID: UUID? = nil,
        onCreatorBoardRouteRouted: @escaping () -> Void = {},
        pendingCreatorCalendarRoute: Bool = false,
        pendingCreatorCalendarDealID: UUID? = nil,
        onCreatorCalendarRouteRouted: @escaping () -> Void = {},
        pendingPublicProfileHandle: String? = nil,
        onPublicProfileRouted: @escaping (String) -> Void = { _ in }
    ) {
        self.onSignOutRequested = onSignOutRequested
        self.pendingPushNotificationID = pendingPushNotificationID
        self.onPushNotificationRouted = onPushNotificationRouted
        self.pendingCreatorProgressRoute = pendingCreatorProgressRoute
        self.onCreatorProgressRouteRouted = onCreatorProgressRouteRouted
        self.pendingCreatorBoardRoute = pendingCreatorBoardRoute
        self.pendingCreatorBoardCampaignID = pendingCreatorBoardCampaignID
        self.onCreatorBoardRouteRouted = onCreatorBoardRouteRouted
        self.pendingCreatorCalendarRoute = pendingCreatorCalendarRoute
        self.pendingCreatorCalendarDealID = pendingCreatorCalendarDealID
        self.onCreatorCalendarRouteRouted = onCreatorCalendarRouteRouted
        self.pendingPublicProfileHandle = pendingPublicProfileHandle
        self.onPublicProfileRouted = onPublicProfileRouted
    }

    @State private var route: DeskRouteState = .checking
    @State private var appearance: CosignAppearance = .system
    @State private var retryBrandWorkspaceID: UUID?
    @State private var isShowingCreatorWidgetUnavailable = false
    @State private var workspaceLoadGeneration = 0

    private var creatorDeskEnabled: Bool {
        CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_CREATOR_DESK_PREVIEW")
    }
    private var brandDeskEnabled: Bool {
        CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }
    private var isDarkAppearance: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var creatorWidgetRouteReadiness: String {
        switch route {
        case .checking, .failed:
            "resolving"
        case .creator:
            creatorDeskEnabled ? "ready" : "unavailable"
        default:
            "unavailable"
        }
    }

    var body: some View {
        Group {
            switch route {
            case .checking:
                status("Checking your workspace…")
            case .failed:
                ZStack {
                    (isDarkAppearance ? CosignTheme.darkCanvas : CosignTheme.canvas)
                        .ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(CosignTheme.purple)
                            .accessibilityHidden(true)
                        Text("Your workspace couldn’t load.")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(isDarkAppearance ? CosignTheme.darkInk : CosignTheme.ink)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("workspaceLoadFailureTitle")
                        Text("Your saved setup is unchanged. Check your connection.")
                            .font(.subheadline)
                            .foregroundStyle(isDarkAppearance ? CosignTheme.darkMuted : CosignTheme.muted)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("workspaceLoadFailureDetail")
                        Button("Try again") {
                            let selectedID = retryBrandWorkspaceID
                            Task {
                                if let selectedID { await selectBrandWorkspace(selectedID) }
                                else { await loadWorkspace() }
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        unavailableWorkspaceAccountDataButton
                        Button("Sign out on this device", action: onSignOutRequested)
                            .buttonStyle(.plain)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDarkAppearance ? CosignTheme.darkInk : CosignTheme.ink)
                            .frame(minHeight: 44)
                    }
                    .frame(maxWidth: 380)
                    .padding(24)
                }
            case .onboarding:
                OnboardingStartView(
                    actions: .live,
                    onSignOutRequested: onSignOutRequested
                )
            case .staff:
                StaffWorkspaceEntryView(appearance: appearance, onSignOutRequested: onSignOutRequested)
            case .partner:
                PartnerWorkspaceSummaryView(
                    appearance: appearance,
                    onSignOutRequested: onSignOutRequested
                )
            case .creatorSetup(let displayName, let handle, let draft):
                CreatorSetupDeskView(
                    displayName: displayName,
                    handle: handle,
                    draft: draft,
                    appearance: appearance,
                    onSignOutRequested: onSignOutRequested,
                    onResume: { route = .onboarding }
                )
            case .creator:
                if creatorDeskEnabled {
                    CreatorDeskView(appearance: appearance,
                                    onAppearanceChanged: { appearance = $0 },
                                    onSignOutRequested: onSignOutRequested,
                                    pendingPushNotificationID: pendingPushNotificationID,
                                    onPushNotificationRouted: onPushNotificationRouted,
                                    pendingCreatorProgressRoute: pendingCreatorProgressRoute,
                                    onCreatorProgressRouteRouted: onCreatorProgressRouteRouted,
                                    pendingCreatorBoardRoute: pendingCreatorBoardRoute,
                                    pendingCreatorBoardCampaignID: pendingCreatorBoardCampaignID,
                                    onCreatorBoardRouteRouted: onCreatorBoardRouteRouted,
                                    pendingCreatorCalendarRoute: pendingCreatorCalendarRoute,
                                    pendingCreatorCalendarDealID: pendingCreatorCalendarDealID,
                                    onCreatorCalendarRouteRouted: onCreatorCalendarRouteRouted,
                                    pendingPublicProfileHandle: pendingPublicProfileHandle,
                                    onPublicProfileRouted: onPublicProfileRouted)
                } else {
                    unavailableDesk("Creator")
                }
            case .brand(let workspaceID, let profileID, let brandName):
                if brandDeskEnabled {
                    BrandWorkspaceAccessGate(
                        workspaceID: workspaceID,
                        profileID: profileID,
                        onSignOutRequested: onSignOutRequested,
                        onReloadWorkspaces: { await loadWorkspace() }
                    ) {
                        BrandDeskView(
                            workspaceID: workspaceID,
                            brandProfileID: profileID,
                            brandName: brandName,
                            appearance: appearance,
                            onAppearanceChanged: { appearance = $0 },
                            onSignOutRequested: onSignOutRequested,
                            pendingPushNotificationID: pendingPushNotificationID,
                            onPushNotificationRouted: onPushNotificationRouted,
                            pendingPublicProfileHandle: pendingPublicProfileHandle,
                            onPublicProfileRouted: onPublicProfileRouted
                        )
                    }
                    .id(workspaceID)
                } else {
                    unavailableDesk("Brand")
                }
            case .brandAwaitingOwner(let workspaceID, let name):
                BrandWorkspacePendingSetupView(name: name, appearance: appearance,
                                               onSignOutRequested: onSignOutRequested) {
                    await selectBrandWorkspace(workspaceID)
                }
            case .chooseBrand(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: appearance,
                    workspaces: workspaces,
                    onChoose: { workspaceID in
                        Task { await selectBrandWorkspace(workspaceID) }
                    },
                    onBack: { route = .onboarding }
                )
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .onChange(of: pendingCreatorProgressRoute, initial: true) { _, _ in
            consumeUnavailableCreatorWidgetRouteIfNeeded()
        }
        .onChange(of: pendingCreatorBoardRoute, initial: true) { _, _ in
            consumeUnavailableCreatorWidgetRouteIfNeeded()
        }
        .onChange(of: pendingCreatorCalendarRoute, initial: true) { _, _ in
            consumeUnavailableCreatorWidgetRouteIfNeeded()
        }
        .onChange(of: creatorWidgetRouteReadiness, initial: true) { _, _ in
            consumeUnavailableCreatorWidgetRouteIfNeeded()
        }
        .alert("Creator widget destination unavailable", isPresented: $isShowingCreatorWidgetUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This destination is available in a completed Creator workspace.")
        }
        .task { await loadWorkspace() }
    }

    private func consumeUnavailableCreatorWidgetRouteIfNeeded() {
        guard creatorWidgetRouteReadiness == "unavailable" else { return }
        let hasPendingRoute = pendingCreatorProgressRoute
            || pendingCreatorBoardRoute
            || pendingCreatorCalendarRoute
        guard hasPendingRoute else { return }
        if pendingCreatorProgressRoute { onCreatorProgressRouteRouted() }
        if pendingCreatorBoardRoute { onCreatorBoardRouteRouted() }
        if pendingCreatorCalendarRoute { onCreatorCalendarRouteRouted() }
        isShowingCreatorWidgetUnavailable = true
    }

    @MainActor
    private func loadWorkspace() async {
        workspaceLoadGeneration += 1
        let request = workspaceLoadGeneration
        let requestIdentity = EmailAuthService.activeRecoveryIdentity
        defer {
            if !Task.isCancelled, request == workspaceLoadGeneration,
               creatorWidgetRouteReadiness != "ready", let requestIdentity,
               EmailAuthService.activeRecoveryIdentity == requestIdentity {
                setCreatorWidgetSessionAccess(requestIdentity.ownerID, false)
            }
        }
        retryBrandWorkspaceID = nil
        route = .checking
        do {
            appearance = (try? await AppearancePreferenceService.load()) ?? .system
            let identities = try await IdentityService.loadAccountSignupIdentities()
            if identities.role == .creator, identities.creator != nil {
                switch try await OnboardingResumeService.creator(knownIdentities: identities) {
                case .ready:
                    route = .creator
                    claimCreatorLoginRewardInBackground()
                case .draft(let ownerUserID, let profileID, let displayName, let handle, _, let savedDraft):
                    let draft: CreatorOnboardingDraft
                    if let savedDraft { draft = savedDraft }
                    else {
                        draft = try await OnboardingDraftService.ensureCreator(
                            profileID: profileID, expectedOwnerID: ownerUserID
                        )
                    }
                    route = .creatorSetup(displayName: displayName, handle: handle, draft: draft)
                case .identityRequired: route = .onboarding
                }
                return
            }
            if identities.role == .brand, !identities.brands.isEmpty {
                switch try await OnboardingResumeService.brand(knownIdentities: identities) {
                case .ready(let workspaceID, let profileID, let name):
                    route = .brand(workspaceID: workspaceID, profileID: profileID, name: name)
                case .awaitingOwner(let workspaceID, let name):
                    route = .brandAwaitingOwner(workspaceID: workspaceID, name: name)
                case .chooseWorkspace(let workspaces): route = .chooseBrand(workspaces)
                case .identityRequired, .draft: route = .onboarding
                }
                return
            }
            if identities.role == .staff {
                route = .staff
                return
            }
            if identities.role == .partner {
                route = .partner
                return
            }
            // New accounts use the shared role route; conflicting assignments
            // are handled by onboarding's support state.
            route = .onboarding
        } catch {
            logWorkspaceRouteFailure(error)
            route = .failed
        }
    }

    @MainActor
    private func selectBrandWorkspace(_ workspaceID: UUID) async {
        retryBrandWorkspaceID = workspaceID
        route = .checking
        do {
            switch try await OnboardingResumeService.brand(selectedWorkspaceID: workspaceID) {
            case .ready(let selectedID, let profileID, let name):
                retryBrandWorkspaceID = nil
                route = .brand(workspaceID: selectedID, profileID: profileID, name: name)
            case .awaitingOwner(let selectedID, let name):
                retryBrandWorkspaceID = nil
                route = .brandAwaitingOwner(workspaceID: selectedID, name: name)
            case .chooseWorkspace(let workspaces):
                retryBrandWorkspaceID = nil
                route = .chooseBrand(workspaces)
            case .identityRequired, .draft:
                retryBrandWorkspaceID = nil
                route = .onboarding
            }
        } catch {
            logWorkspaceRouteFailure(error)
            route = .failed
        }
    }

    private func status(_ title: String) -> some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            Text(title).font(.headline).foregroundStyle(CosignTheme.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func unavailableDesk(_ role: String) -> some View {
        ZStack {
            (appearance == .dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                CosignCenteredWordmark(isDark: appearance == .dark)
                Text("Your setup is complete.")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(appearance == .dark ? CosignTheme.darkInk : CosignTheme.ink)
                Text("Your setup is saved; the \(role) Desk opens after account and screen checks.")
                    .font(.subheadline)
                    .foregroundStyle(appearance == .dark ? CosignTheme.darkMuted : CosignTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                unavailableWorkspaceAccountDataButton
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var unavailableWorkspaceAccountDataButton: some View {
        WorkspaceAccountDataButton(
            appearance: appearance,
            labelColor: isDarkAppearance ? CosignTheme.darkInk : CosignTheme.ink,
            onSignOutRequested: onSignOutRequested
        )
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct WorkspaceAccountDataButton: View {
    let appearance: CosignAppearance
    let labelColor: Color
    let onSignOutRequested: () -> Void

    @State private var isPresented = false

    var body: some View {
        Button("Account & data") { isPresented = true }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(labelColor)
            .frame(minHeight: 44)
            .accessibilityIdentifier("workspace-unavailable.account-data")
            .sheet(isPresented: $isPresented) {
                NavigationStack {
                    AccountLifecycleView(appearance: appearance, onSignOutRequested: onSignOutRequested)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { isPresented = false }
                            }
                        }
                }
            }
    }
}

struct BrandWorkspacePendingSetupView: View {
    let name: String
    let appearance: CosignAppearance
    let onSignOutRequested: () -> Void
    let onRetry: () async -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var checking = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("\(name) is still setting up")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("You’re on the team. The workspace owner needs to finish setup before you can open the Desk.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Check again") {
                    Task {
                        checking = true
                        await onRetry()
                        checking = false
                    }
                }
                .disabled(checking)
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.purple)
                .frame(minHeight: 44)
                WorkspaceAccountDataButton(
                    appearance: appearance,
                    labelColor: colorScheme == .dark ? CosignTheme.darkInk : CosignTheme.ink,
                    onSignOutRequested: onSignOutRequested
                )
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(CosignWorkspaceBackground(isDark: colorScheme == .dark))
        .accessibilityIdentifier("brand.workspace.awaiting-owner")
    }
}

private enum SelectedDeskEntryRoute {
    case checking
    case unavailable
    case failed
    case onboarding
    case creator
    case creatorSetup(displayName: String, handle: String, draft: CreatorOnboardingDraft)
    case brand(workspaceID: UUID, profileID: UUID, name: String)
    case brandAwaitingOwner(workspaceID: UUID, name: String)
    case chooseBrand([BrandWorkspaceOption])
}

/// Resolves the completed onboarding state to the signed-in user's own Desk.
/// The release gate stays closed until the matching account flow is verified.
struct SelectedRoleDeskEntryView: View {
    let role: SignupRole
    let onSignOutRequested: () -> Void
    private let selectedBrandWorkspaceID: UUID?
    @State private var appearance: CosignAppearance

    @State private var route: SelectedDeskEntryRoute = .checking
    @State private var retryBrandWorkspaceID: UUID?

    init(
        role: SignupRole,
        appearance: CosignAppearance,
        selectedBrandWorkspaceID: UUID? = nil,
        onSignOutRequested: @escaping () -> Void = {}
    ) {
        self.role = role
        self.onSignOutRequested = onSignOutRequested
        self.selectedBrandWorkspaceID = selectedBrandWorkspaceID
        _appearance = State(initialValue: appearance)
    }

    private var deskEnabled: Bool {
        let key = role == .creator
            ? "COSIGN_ENABLE_CREATOR_DESK_PREVIEW"
            : "COSIGN_ENABLE_BRAND_DESK_PREVIEW"
        return CosignBackend.deskEnabled(previewFlag: key)
    }

    var body: some View {
        Group {
            switch route {
            case .checking:
                entryStatus(title: "Opening your \(roleName) Desk…", detail: nil)
            case .unavailable:
                entryStatus(
                    title: "Your setup is saved.",
                    detail: "The \(roleName) workspace isn’t available yet.",
                    showsAccountData: true
                )
            case .failed:
                VStack(spacing: 14) {
                    entryStatus(
                        title: "We couldn’t open your \(roleName) Desk.",
                        detail: "Your setup is saved. Check your connection.",
                        showsAccountData: true
                    )
                    Button("Try again") {
                        let selectedID = retryBrandWorkspaceID
                        Task {
                            if let selectedID { await selectBrand(selectedID) }
                            else { await loadDesk() }
                        }
                    }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(minHeight: 44)
                }
            case .onboarding:
                OnboardingStartView(
                    actions: .live,
                    onSignOutRequested: onSignOutRequested
                )
            case .creatorSetup(let displayName, let handle, let draft):
                CreatorSetupDeskView(
                    displayName: displayName,
                    handle: handle,
                    draft: draft,
                    appearance: appearance,
                    onSignOutRequested: onSignOutRequested,
                    onResume: { route = .onboarding }
                )
            case .creator:
                CreatorDeskView(
                    appearance: appearance,
                    onAppearanceChanged: { appearance = $0 },
                    onSignOutRequested: onSignOutRequested
                )
            case .brand(let workspaceID, let profileID, let brandName):
                BrandWorkspaceAccessGate(
                    workspaceID: workspaceID,
                    profileID: profileID,
                    onSignOutRequested: onSignOutRequested,
                    onReloadWorkspaces: { await loadDesk() }
                ) {
                    BrandDeskView(
                        workspaceID: workspaceID,
                        brandProfileID: profileID,
                        brandName: brandName,
                        appearance: appearance,
                        onAppearanceChanged: { appearance = $0 },
                        onSignOutRequested: onSignOutRequested
                    )
                }
                .id(workspaceID)
            case .brandAwaitingOwner(let workspaceID, let name):
                BrandWorkspacePendingSetupView(name: name, appearance: appearance,
                                               onSignOutRequested: onSignOutRequested) {
                    await selectBrand(workspaceID)
                }
            case .chooseBrand(let workspaces):
                BrandWorkspaceChoiceView(
                    appearance: appearance,
                    workspaces: workspaces,
                    onChoose: { workspaceID in Task { await selectBrand(workspaceID) } },
                    onBack: { route = .onboarding }
                )
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task {
            if role == .brand, let selectedBrandWorkspaceID {
                await selectBrand(selectedBrandWorkspaceID)
            } else {
                await loadDesk()
            }
        }
    }

    private var roleName: String { role == .creator ? "Creator" : "Brand" }

    @MainActor
    private func loadDesk() async {
        retryBrandWorkspaceID = nil
        route = .checking
        do {
            if role == .creator {
                switch try await OnboardingResumeService.creator() {
                case .ready:
                    route = deskEnabled ? .creator : .unavailable
                    claimCreatorLoginRewardInBackground()
                case .draft(let ownerUserID, let profileID, let displayName, let handle, _, let savedDraft):
                    let draft: CreatorOnboardingDraft
                    if let savedDraft { draft = savedDraft }
                    else {
                        draft = try await OnboardingDraftService.ensureCreator(
                            profileID: profileID, expectedOwnerID: ownerUserID
                        )
                    }
                    route = .creatorSetup(displayName: displayName, handle: handle, draft: draft)
                case .identityRequired: route = .onboarding
                }
            } else {
                switch try await OnboardingResumeService.brand() {
                case .ready(let workspaceID, let profileID, let brandName):
                    route = deskEnabled
                        ? .brand(workspaceID: workspaceID, profileID: profileID, name: brandName)
                        : .unavailable
                case .awaitingOwner(let workspaceID, let name):
                    route = .brandAwaitingOwner(workspaceID: workspaceID, name: name)
                case .chooseWorkspace(let workspaces):
                    route = .chooseBrand(workspaces)
                case .identityRequired, .draft: route = .onboarding
                }
            }
        } catch {
            logWorkspaceRouteFailure(error)
            route = .failed
        }
    }

    @MainActor
    private func selectBrand(_ workspaceID: UUID) async {
        retryBrandWorkspaceID = workspaceID
        route = .checking
        do {
            switch try await OnboardingResumeService.brand(selectedWorkspaceID: workspaceID) {
            case .ready(let selectedID, let profileID, let name):
                guard selectedID == workspaceID else { throw OnboardingResumeError.inconsistentState }
                retryBrandWorkspaceID = nil
                route = deskEnabled
                    ? .brand(workspaceID: selectedID, profileID: profileID, name: name)
                    : .unavailable
            case .awaitingOwner(let selectedID, let name):
                retryBrandWorkspaceID = nil
                route = .brandAwaitingOwner(workspaceID: selectedID, name: name)
            case .chooseWorkspace(let workspaces):
                retryBrandWorkspaceID = nil
                route = .chooseBrand(workspaces)
            case .identityRequired, .draft:
                retryBrandWorkspaceID = nil
                route = .onboarding
            }
        } catch {
            route = .failed
        }
    }

    private func entryStatus(title: String, detail: String?, showsAccountData: Bool = false) -> some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                CosignWordmarkArtwork(isDark: false, width: 132)
                Text(title).font(.title2.weight(.bold)).foregroundStyle(CosignTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(CosignTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showsAccountData {
                    WorkspaceAccountDataButton(
                        appearance: appearance,
                        labelColor: CosignTheme.ink,
                        onSignOutRequested: onSignOutRequested
                    )
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

private struct DeskProfile: Decodable, Sendable {
    let id: UUID
    let display_name: String
}

private func loadCreatorDeskProfile(id profileID: UUID, accessToken: String) async throws -> DeskProfile {
    try await CosignBackend.client(accessToken: accessToken)
        .from("profiles").select("id, display_name")
        .eq("id", value: profileID.uuidString).single().execute().value
}

/// A signed-in Creator can reach the app while setup is still in progress.
/// This surface reads only the owner's saved draft and links back to onboarding.
struct CreatorSetupDeskView: View {
    let displayName: String
    let handle: String
    let draft: CreatorOnboardingDraft
    let appearance: CosignAppearance
    let onSignOutRequested: () -> Void
    let onResume: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var showingCampaignBoard = false
    @State private var showingAccountData = false
    @State private var resumeSetupAfterCampaignBoard = false

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var currentStep: Int {
        guard draft.current_screen.hasPrefix("CON-ONB-"),
              let step = Int(draft.current_screen.suffix(3)),
              (1...5).contains(step) else { return 1 }
        return step
    }

    private let steps = ["Your profile", "Experience", "Niches and style", "Work examples", "Profile review"]

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            RadialGradient(
                colors: [dark ? CosignTheme.darkAppearanceAccent.opacity(0.14) : CosignTheme.lavenderWash.opacity(0.72), .clear],
                center: .topTrailing,
                startRadius: 8,
                endRadius: 460
            )
            .ignoresSafeArea()
            .accessibilityHidden(true)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    CosignWordmarkArtwork(isDark: dark, width: 132)
                        .padding(.bottom, 2)

                    VStack(alignment: .leading, spacing: 7) {
                        Text("Creator Desk")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("Your setup is saved")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                    }

                    profileCard

                    if CosignBackend.marketplaceEnabled(.publicCampaignLink) {
                        Button {
                            showingCampaignBoard = true
                        } label: {
                            HStack(spacing: 9) {
                                Text("Browse campaigns")
                                Image(systemName: "arrow.up.right")
                                    .accessibilityHidden(true)
                            }
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
                            .overlay(Capsule().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("creatorSetupDeskBrowseCampaigns")
                    }

                    setupCard

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Campaign applications and profile publishing are unavailable until setup is complete and a social account is verified.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Contracts become available after you’re selected for a campaign.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 2)

                    Button {
                        showingAccountData = true
                    } label: {
                        Label("Account & data", systemImage: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("creatorSetupDeskAccountData")
                    .accessibilityHint("Manage your account, request a data export, or request account deletion.")
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 24)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("creator-setup-desk-scroll-view")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onResume) {
                HStack(spacing: 9) {
                    Text("Resume setup")
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .font(.headline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .padding(.vertical, 4)
                .background(CosignTheme.purple, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("creatorSetupDeskResume")
            .frame(maxWidth: 540)
            .padding(.horizontal, CosignTheme.mobileContentInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .cosignStickyActionBarSurface(isDark: dark)
        }
        .preferredColorScheme(colorSchemeOverride)
        .sheet(isPresented: $showingCampaignBoard, onDismiss: {
            guard resumeSetupAfterCampaignBoard else { return }
            resumeSetupAfterCampaignBoard = false
            onResume()
        }) {
            NavigationStack {
                CreatorBoardView(
                    readOnly: true,
                    onContinueSetup: {
                        resumeSetupAfterCampaignBoard = true
                        showingCampaignBoard = false
                    }
                )
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showingAccountData) {
            NavigationStack {
                AccountLifecycleView(
                    appearance: appearance,
                    onSignOutRequested: onSignOutRequested
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showingAccountData = false }
                            .accessibilityIdentifier("creatorSetupDeskAccountDataDismiss")
                    }
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(26)
        }
    }

    private var profileCard: some View {
        HStack(spacing: 14) {
            Text(initials)
                .font(.headline.weight(.bold))
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .frame(width: 52, height: 52)
                .background(CosignTheme.selectionSurface(isDark: dark), in: Circle())
                .overlay(Circle().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(displayName).font(.headline.weight(.bold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("@\(handle)").font(.subheadline).foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            Text("In progress")
                .font(.caption.weight(.semibold))
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
                .fixedSize()
        }
        .padding(16)
        .deskInformationCard(isDark: dark, cornerRadius: 22)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Creator profile, \(displayName), @\(handle), setup in progress")
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Profile setup")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("Step \(currentStep) of \(steps.count)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize()
            }

            VStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { offset, title in
                    setupStepRow(index: offset + 1, title: title)
                    if offset < steps.count - 1 {
                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1)
                            .padding(.leading, 42)
                    }
                }
            }
        }
        .padding(16)
        .deskInformationCard(isDark: dark, cornerRadius: 22)
    }

    private func setupStepRow(index: Int, title: String) -> some View {
        let completed = index < currentStep
        let active = index == currentStep
        let status = completed ? "Saved" : (active ? "Current step" : "Not started")

        return HStack(alignment: .center, spacing: 12) {
            Text(String(format: "%02d", index))
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(active ? .white : muted)
                .frame(width: 30, height: 30)
                .background(active ? CosignTheme.purple : CosignTheme.selectionSurface(isDark: dark), in: Circle())
                .overlay(Circle().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: active ? 0 : 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(active ? .semibold : .medium)).foregroundStyle(ink)
                Text(status).font(.caption).foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            if completed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(index), \(title), \(status)")
    }

    private var initials: String {
        let initials = String(displayName.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)).uppercased()
        return initials.isEmpty ? "C" : initials
    }

    private var colorSchemeOverride: ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct CreatorDeskView: View {
    @State private var appearance: CosignAppearance
    let onAppearanceChanged: (CosignAppearance) -> Void
    let onSignOutRequested: () -> Void
    let pendingPushNotificationID: UUID?
    let onPushNotificationRouted: (UUID) -> Void
    let pendingCreatorProgressRoute: Bool
    let onCreatorProgressRouteRouted: () -> Void
    let pendingCreatorBoardRoute: Bool
    let pendingCreatorBoardCampaignID: UUID?
    let onCreatorBoardRouteRouted: () -> Void
    let pendingCreatorCalendarRoute: Bool
    let pendingCreatorCalendarDealID: UUID?
    let onCreatorCalendarRouteRouted: () -> Void
    let pendingPublicProfileHandle: String?
    let onPublicProfileRouted: (String) -> Void

    init(appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in },
         onSignOutRequested: @escaping () -> Void = {},
         pendingPushNotificationID: UUID? = nil,
         onPushNotificationRouted: @escaping (UUID) -> Void = { _ in },
         pendingCreatorProgressRoute: Bool = false,
         onCreatorProgressRouteRouted: @escaping () -> Void = {},
         pendingCreatorBoardRoute: Bool = false,
         pendingCreatorBoardCampaignID: UUID? = nil,
         onCreatorBoardRouteRouted: @escaping () -> Void = {},
         pendingCreatorCalendarRoute: Bool = false,
         pendingCreatorCalendarDealID: UUID? = nil,
         onCreatorCalendarRouteRouted: @escaping () -> Void = {},
         pendingPublicProfileHandle: String? = nil,
         onPublicProfileRouted: @escaping (String) -> Void = { _ in }) {
        _appearance = State(initialValue: appearance)
        self.onAppearanceChanged = onAppearanceChanged
        self.onSignOutRequested = onSignOutRequested
        self.pendingPushNotificationID = pendingPushNotificationID
        self.onPushNotificationRouted = onPushNotificationRouted
        self.pendingCreatorProgressRoute = pendingCreatorProgressRoute
        self.onCreatorProgressRouteRouted = onCreatorProgressRouteRouted
        self.pendingCreatorBoardRoute = pendingCreatorBoardRoute
        self.pendingCreatorBoardCampaignID = pendingCreatorBoardCampaignID
        self.onCreatorBoardRouteRouted = onCreatorBoardRouteRouted
        self.pendingCreatorCalendarRoute = pendingCreatorCalendarRoute
        self.pendingCreatorCalendarDealID = pendingCreatorCalendarDealID
        self.onCreatorCalendarRouteRouted = onCreatorCalendarRouteRouted
        self.pendingPublicProfileHandle = pendingPublicProfileHandle
        self.onPublicProfileRouted = onPublicProfileRouted
    }

    private enum Destination: Hashable {
        case board
        case campaign(UUID)
        case community
        case deals
        case training
        case office
        case appearance
        case dailyFeatured
        case publicProfile(String)
        case referrals
        case calendar
        case dealWorkspace(UUID)
        case wallet
        case performance
        case rankPath
        case quests
        case usageAnalytics
        case profile
        case notifications(initialNotificationID: UUID?)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.setCreatorWidgetSessionAccess) private var setCreatorWidgetSessionAccess
    @State private var path: [Destination] = []
    @State private var selectedWorkspaceTab: Destination?
    @State private var creatorName = "Creator"
    @State private var loadedProfileID: UUID?
    @State private var loadedAccountUserID: UUID?
    @State private var deals: [CreatorDealCard] = []
    @State private var campaigns: [PublicCampaignCard] = []
    @State private var campaignApplicationStatuses: [CreatorCampaignApplicationStatus] = []
    @State private var loading = true
    @State private var profileLoaded = false
    @State private var profileFailed = false
    @State private var dealsFailed = false
    @State private var campaignsFailed = false
    @State private var generation = 0
    @State private var lastAnalyticsRoute: ProductAnalyticsRouteKey?
    @State private var isShowingCampaignBoardUnavailable = false

    private var shouldMaterializeDueSoonReminders: Bool {
#if DEBUG
        !ProcessInfo.processInfo.arguments.contains(
            "-cosign.disableCreatorReminderMaterializationForUITests"
        )
#else
        true
#endif
    }

    private var dark: Bool { colorScheme == .dark }
    private var activeWorkspaceDestination: Destination? {
        path.last ?? selectedWorkspaceTab
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var workspacePageTitle: String {
        guard let destination = activeWorkspaceDestination else { return "Desk" }
        return switch destination {
        case .board: "Board"
        case .campaign: "Board"
        case .community: "Community"
        case .deals: "Deals"
        case .training: "Training"
        case .office: "Office"
        case .appearance: "Appearance"
        case .dailyFeatured: "Daily feature"
        case .publicProfile: "Public profile"
        case .referrals: "Referral program"
        case .calendar: "Calendar"
        case .dealWorkspace: "Deals"
        case .wallet: "Wallet"
        case .performance: "Performance"
        case .rankPath: "Rank path"
        case .quests: "Progress"
        case .usageAnalytics: "Usage analytics"
        case .profile: "Profile"
        case .notifications: "Notifications"
        }
    }
    private func isNavigationTabSelected(_ destination: Destination?) -> Bool {
        let activeTab = path.reversed().compactMap { workspaceTab(for: $0) }.first
            ?? selectedWorkspaceTab
        return activeTab == destination
    }
    private func workspaceTab(for destination: Destination) -> Destination? {
        switch destination {
        case .board, .campaign:
            return .board
        case .community:
            return .community
        case .deals:
            return .deals
        case .training:
            return .training
        case .office, .appearance, .dailyFeatured, .referrals, .calendar, .wallet,
             .performance, .rankPath, .quests, .usageAnalytics:
            return .office
        case .dealWorkspace, .profile, .publicProfile, .notifications:
            return nil
        }
    }
    private func selectWorkspaceTab(_ destination: Destination?) {
        let root = destination.flatMap { workspaceTab(for: $0) }
        let shouldRefreshDesk = root == nil && selectedWorkspaceTab != nil && path.isEmpty
        setWorkspaceRoot(root, detailPath: [])
        if shouldRefreshDesk {
            Task { await refresh() }
        }
    }
    private func setWorkspaceRoot(_ destination: Destination?, detailPath: [Destination]) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedWorkspaceTab = destination
            path = detailPath
        }
    }
    @ViewBuilder
    private func workspaceTabContent(_ destination: Destination) -> some View {
        switch destination {
        case .board:
            screenWithNavigationDock(CreatorBoardView(
                onOpenDesk: { selectWorkspaceTab(nil) }
            ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
        case .community:
            screenWithNavigationDock(CreatorCommunityView(
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenBoard: boardReady ? { selectWorkspaceTab(.board) } : nil,
                onOpenDeals: dealsReady ? { selectWorkspaceTab(.deals) } : nil,
                onOpenOffice: { selectWorkspaceTab(.office) },
                onOpenTraining: { selectWorkspaceTab(.training) }
            ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
        case .deals:
            screenWithNavigationDock(CreatorDealsView(
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenBoard: boardReady ? { selectWorkspaceTab(.board) } : nil,
                onOpenCommunity: communityReady ? { selectWorkspaceTab(.community) } : nil,
                onOpenOffice: { selectWorkspaceTab(.office) },
                onOpenTraining: { selectWorkspaceTab(.training) },
                onOpenNotifications: { path.append(.notifications(initialNotificationID: nil)) }
            ).preferredColorScheme(colorScheme(for: appearance)))
        case .training:
            screenWithNavigationDock(CreatorTrainingView()
                .preferredColorScheme(colorScheme(for: appearance)),
                coversTopScrollContent: true
            )
        case .office:
            screenWithNavigationDock(CreatorOfficeView(
                creatorName: creatorName,
                appearance: appearance,
                navigationDock: AnyView(navigationDockInset),
                dealsReady: dealsReady,
                boardReady: boardReady,
                communityReady: communityReady,
                rankPathReady: rankPathReady,
                onOpenProfile: { path.append(.profile) },
                onOpenAppearance: { path.append(.appearance) },
                onSignOutRequested: onSignOutRequested,
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenBoard: { selectWorkspaceTab(.board) },
                onOpenCommunity: { selectWorkspaceTab(.community) },
                onOpenDeals: { selectWorkspaceTab(.deals) },
                onOpenTraining: { selectWorkspaceTab(.training) },
                onOpenCalendar: { path.append(.calendar) },
                onOpenWallet: { path.append(.wallet) },
                onOpenPerformance: { path.append(.performance) },
                onOpenDailyFeatured: { path = [.dailyFeatured] },
                onOpenReferrals: { path = [.referrals] },
                onOpenRankPath: { path.append(.rankPath) },
                onOpenQuests: { path.append(.quests) },
                onOpenUsageAnalytics: { path.append(.usageAnalytics) }
            ).preferredColorScheme(colorScheme(for: appearance)),
                includesBottomDockInset: false,
                coversTopScrollContent: true
            )
        default:
            EmptyView()
        }
    }
    private func deskGlassSurface(cornerRadius: CGFloat, emphasized: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                // Keep workspace cards on the app's surface color. A material
                // base can pull unrelated system gray from whatever sits below.
                shape.fill(CosignTheme.darkSurface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                    .overlay {
                        shape.strokeBorder(CosignTheme.darkBorder.opacity(0.35), lineWidth: 0.7)
                    }
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
        .shadow(color: CosignTheme.purple.opacity(dark ? 0.08 : 0.055), radius: emphasized ? 22 : 16, x: 0, y: emphasized ? 10 : 7)
    }
    private var boardReady: Bool { CosignBackend.marketplaceEnabled(.creatorBoard) }
    private var dealsReady: Bool { CosignBackend.marketplaceEnabled(.creatorDeals) }
    private var communityReady: Bool { CosignBackend.creatorCommunityEnabled(.friends) }
    private var workspaceReady: Bool {
        CosignBackend.marketplaceEnabled(.creatorDealBrief)
    }
    private var opensDealWorkroom: Bool {
        CosignBackend.creatorWorkroomEnabled
    }
    private var notificationsReady: Bool {
        CosignBackend.inAppNotificationsEnabled
    }
    private var rankPathReady: Bool {
        Self.flag("COSIGN_ENABLE_CREATOR_RANK_PATH_PREVIEW")
            && Self.flag("COSIGN_ENABLE_CREATOR_DESK_PREVIEW")
    }
    private var openDeals: [CreatorDealCard] {
        deals.filter { $0.deal_stage != .completed && $0.deal_stage != .readOnlyArchive }
    }
    private var campaignsToBrowse: [PublicCampaignCard] {
        let appliedVersions = Set(campaignApplicationStatuses.map {
            CreatorDeskDashboardPolicy.CampaignVersion(
                campaignID: $0.campaign_id,
                version: $0.campaign_version
            )
        })
        let activeDealVersions = Set(openDeals.map {
            CreatorDeskDashboardPolicy.CampaignVersion(
                campaignID: $0.campaign_id,
                version: $0.campaign_version
            )
        })
        return campaigns.filter {
            CreatorDeskDashboardPolicy.shouldShowCampaign(
                campaignID: $0.campaign_id,
                publishedVersion: $0.published_version,
                appliedVersions: appliedVersions,
                activeDealVersions: activeDealVersions
            )
        }
    }

    private var creatorDeskCanvas: some View {
        (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) {
                RadialGradient(
                    colors: [dark ? CosignTheme.darkAppearanceAccent.opacity(0.15) : CosignTheme.lavenderWash.opacity(0.88), .clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: 235
                )
                .frame(width: 500, height: 500)
                .offset(x: 150, y: -370)
                .accessibilityHidden(true)
            }
    }

    private var creatorDeskDock: some View {
        navigationDockInset
            .background(
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                    .ignoresSafeArea(edges: .bottom)
            )
    }

    private var creatorDeskScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if profileFailed && !profileLoaded {
                    VStack(alignment: .leading, spacing: 12) {
                        statePanel(
                            "Your Desk couldn’t load.",
                            detail: "Check your connection."
                        )
                        retryButton
                    }
                    .padding(.top, 24)
                } else if !profileLoaded {
                    loadingPanel("Loading your Desk…")
                        .padding(.top, 24)
                } else {
                    dashboardMasthead.padding(.top, 24)

                    if profileFailed {
                        staleDataNotice("Couldn’t refresh your Creator profile.")
                            .padding(.top, 16)
                    }

                    nextStepCard.padding(.top, 24)

                    if !additionalOpenDeals.isEmpty {
                        sectionHeading("Other active deals", trailing: dealsReady ? "All deals" : nil) {
                            if dealsReady { path = [.deals] }
                        }
                        .padding(.top, 24)
                        additionalWorkSection.padding(.top, 5)
                    }

                    if boardReady {
                        sectionHeading("Campaigns", trailing: "Browse all") { path = [.board] }
                            .padding(.top, 30)
                        campaignsSection.padding(.top, 5)
                    }
                }
            }
            .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .refreshable { await refresh() }
    }

    @ViewBuilder
    private var creatorDeskRoot: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ZStack {
                creatorDeskCanvas
                creatorDeskScrollContent
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        creatorDeskDock
                    }
            }
        } else {
            ZStack {
                creatorDeskCanvas
                creatorDeskScrollContent
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                creatorDeskDock
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                if let selectedWorkspaceTab {
                    workspaceTabContent(selectedWorkspaceTab)
                        .transition(.identity)
                } else {
                    creatorDeskRoot
                    .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .board, .community, .deals, .training, .office:
                    workspaceTabContent(destination)
                case .campaign(let campaignID):
                    screenWithNavigationDock(CreatorBoardView(
                        onOpenDesk: { selectWorkspaceTab(nil) },
                        initialCampaignID: campaignID
                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
                case .appearance:
                    screenWithNavigationDock(
                        AppearanceSettingsView(onApplied: { value in
                            appearance = value
                            onAppearanceChanged(value)
                        })
                        .preferredColorScheme(colorScheme(for: appearance)),
                        includesWorkspaceHeader: false
                    )
                case .dailyFeatured:
                    screenWithNavigationDock(
                        CreatorDailyFeaturedPreferenceView(
                            appearance: appearance,
                            onOpenProfile: { handle in path.append(.publicProfile(handle)) }
                        )
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .publicProfile(let handle):
                    screenWithNavigationDock(
                        PublishedProfileView(handle: handle)
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .referrals:
                    screenWithNavigationDock(
                        ReferralProgramView(appearance: appearance)
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .calendar:
                    screenWithNavigationDock(
                        CreatorCampaignCalendarView(appearance: appearance)
                            .preferredColorScheme(colorScheme(for: appearance)),
                        coversTopScrollContent: true
                    )
                case .dealWorkspace(let dealID):
                    screenWithNavigationDock(
                        CreatorDealWorkspaceView(dealID: dealID)
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .wallet:
                    screenWithNavigationDock(CreatorWalletView(
                        appearance: appearance,
                        boardReady: boardReady,
                        communityReady: communityReady,
                        dealsReady: dealsReady,
                        onOpenDesk: { selectWorkspaceTab(nil) },
                        onOpenBoard: { selectWorkspaceTab(.board) },
                        onOpenCommunity: { selectWorkspaceTab(.community) },
                        onOpenDeals: { selectWorkspaceTab(.deals) },
                        onOpenTraining: { selectWorkspaceTab(.training) },
                        onOpenOffice: { selectWorkspaceTab(.office) }
                    ).preferredColorScheme(colorScheme(for: appearance)))
                case .performance:
                    screenWithNavigationDock(
                        CreatorPerformanceView(appearance: appearance)
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .rankPath:
                    screenWithNavigationDock(
                        CreatorRankPathView(appearance: appearance)
                            .preferredColorScheme(colorScheme(for: appearance)),
                        coversTopScrollContent: true
                    )
                case .quests:
                    screenWithNavigationDock(CreatorQuestListView(
                        appearance: appearance,
                        onOpenProfile: { path = [.profile] },
                        onOpenBoard: boardReady ? { selectWorkspaceTab(.board) } : nil,
                        onOpenDeals: dealsReady ? { selectWorkspaceTab(.deals) } : nil,
                        onOpenPerformance: { path.append(.performance) }
                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
                case .usageAnalytics:
                    screenWithNavigationDock(
                        ProductAnalyticsSettingsView()
                            .preferredColorScheme(colorScheme(for: appearance)),
                        includesWorkspaceHeader: false
                    )
                case .profile:
                    screenWithNavigationDock(
                        CreatorProfileEditorView(
                            appearance: $appearance,
                            onOpenAppearance: { path.append(.appearance) },
                            onSignOutRequested: onSignOutRequested,
                            navigationDock: AnyView(navigationDockInset)
                        )
                        .preferredColorScheme(colorScheme(for: appearance)),
                        includesBottomDockInset: false,
                        coversTopScrollContent: true
                    )
                case .notifications(let initialNotificationID):
                    screenWithNavigationDock(InAppNotificationsView(
                        role: .creator,
                        initialNotificationID: initialNotificationID
                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(colorScheme(for: appearance))
        .onAppear {
            recordAnalyticsPageView()
            if !boardReady, CosignCreatorCampaignWidgetSnapshotStore.load() != nil {
                Task { @MainActor in CreatorCampaignWidgetTimelineBridge.clear() }
            }
        }
        .onChange(of: pendingCreatorProgressRoute, initial: true) { _, pending in
            routeToCreatorProgressIfReady(pending)
        }
        .onChange(of: pendingCreatorBoardRoute, initial: true) { _, pending in
            routeToCreatorBoardIfReady(pending)
        }
        .onChange(of: pendingCreatorCalendarRoute, initial: true) { _, pending in
            routeToCreatorCalendarIfReady(pending)
        }
        .onChange(of: profileLoaded) { _, loaded in
            guard loaded else { return }
            routeToCreatorProgressIfReady(pendingCreatorProgressRoute)
            routeToCreatorBoardIfReady(pendingCreatorBoardRoute)
            routeToCreatorCalendarIfReady(pendingCreatorCalendarRoute)
            routeToPublicProfileIfReady(pendingPublicProfileHandle)
        }
        .onChange(of: pendingPublicProfileHandle, initial: true) { _, handle in
            routeToPublicProfileIfReady(handle)
        }
        .onChange(of: path) { oldPath, newPath in
            recordAnalyticsPageView()
            if !oldPath.isEmpty && newPath.isEmpty && selectedWorkspaceTab == nil {
                Task { await refresh() }
            }
        }
        .onChange(of: selectedWorkspaceTab) { _, _ in
            recordAnalyticsPageView()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, path.isEmpty, selectedWorkspaceTab == nil else { return }
            Task { await refresh() }
        }
        .task(id: pendingPushNotificationID) {
            guard let notificationID = pendingPushNotificationID else { return }
            if CosignBackend.isProduction && !notificationsReady {
                onPushNotificationRouted(notificationID)
                return
            }
            setWorkspaceRoot(nil, detailPath: [.notifications(initialNotificationID: notificationID)])
            onPushNotificationRouted(notificationID)
        }
        .task { await refresh() }
        .task { await watchAuthChanges() }
        .alert("Campaign Board unavailable", isPresented: $isShowingCampaignBoardUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The Campaign Board isn’t available in this version of Cosign.")
        }
    }

    private func routeToCreatorProgressIfReady(_ pending: Bool) {
        guard pending, profileLoaded else { return }
        setWorkspaceRoot(.office, detailPath: rankPathReady ? [.rankPath] : [])
        onCreatorProgressRouteRouted()
    }

    private func routeToCreatorBoardIfReady(_ pending: Bool) {
        guard pending, profileLoaded else { return }
        if boardReady {
            setWorkspaceRoot(.board, detailPath: pendingCreatorBoardCampaignID.map { [.campaign($0)] } ?? [])
        } else {
            isShowingCampaignBoardUnavailable = true
        }
        onCreatorBoardRouteRouted()
    }

    private func routeToCreatorCalendarIfReady(_ pending: Bool) {
        guard pending, profileLoaded else { return }
        if let dealID = pendingCreatorCalendarDealID, dealsReady {
            setWorkspaceRoot(.office, detailPath: [.dealWorkspace(dealID)])
        } else {
            setWorkspaceRoot(.office, detailPath: [.calendar])
        }
        onCreatorCalendarRouteRouted()
    }

    private func routeToPublicProfileIfReady(_ handle: String?) {
        guard profileLoaded,
              let handle,
              NativePublicProfileLink.isValidHandle(handle) else { return }
        setWorkspaceRoot(nil, detailPath: [.publicProfile(handle)])
        onPublicProfileRouted(handle)
    }

    private func recordAnalyticsPageView() {
        let route: ProductAnalyticsRouteKey = switch activeWorkspaceDestination {
        case .board: .creatorBoard
        case .campaign: .creatorBoard
        case .community: .creatorCommunity
        case .deals: .creatorDeals
        case .training: .creatorTraining
        case .notifications: .creatorNotifications
        case .office: .creatorOffice
        case .appearance, .profile: .creatorProfileSettings
        case .dailyFeatured: .creatorDailyFeatured
        case .publicProfile: .creatorPublicProfile
        case .referrals: .creatorReferrals
        case .calendar: .creatorCalendar
        case .dealWorkspace: .creatorDeals
        case .wallet: .creatorWallet
        case .performance: .creatorPerformance
        case .rankPath: .creatorRankPath
        case .quests: .creatorQuests
        case .usageAnalytics: .creatorUsageAnalytics
        case .none: .creatorDesk
        }
        guard route != lastAnalyticsRoute else { return }
        lastAnalyticsRoute = route
        guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
        Task { await ProductAnalyticsService.recordPageView(route, expectedActorID: analyticsOwnerID) }
    }

    private var navigationDockInset: some View {
        ZStack(alignment: .bottom) {
            CosignWorkspaceDockContentFade(isDark: dark, dynamicTypeSize: dynamicTypeSize)
                .frame(maxWidth: .infinity)
            navigationBar
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 90, alignment: .bottom)
        .zIndex(1)
    }

    @ViewBuilder
    private func screenWithNavigationDock<Content: View>(
        _ content: Content,
        includesBottomDockInset: Bool = true,
        includesWorkspaceHeader: Bool = true,
        coversTopScrollContent: Bool = false
    ) -> some View {
        let page = content
            .environment(\.cosignWorkspaceHeaderIsPresented, true)
            // Keep scrolling content from showing through the pinned header
            // without veiling the first control below it.
            .overlay(alignment: .top) {
                if coversTopScrollContent {
                    let headerHeight: CGFloat = dynamicTypeSize.isAccessibilitySize ? 122 : 62
                    let fadeBelowHeader: CGFloat = dynamicTypeSize.isAccessibilitySize ? 12 : 8
                    let opaqueThroughHeader = headerHeight / (headerHeight + fadeBelowHeader)
                    LinearGradient(
                        stops: [
                            .init(color: dark ? CosignTheme.darkCanvas : CosignTheme.canvas, location: 0),
                            .init(color: dark ? CosignTheme.darkCanvas : CosignTheme.canvas, location: opaqueThroughHeader),
                            .init(color: dark ? CosignTheme.darkCanvas.opacity(0) : CosignTheme.canvas.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: headerHeight + fadeBelowHeader)
                    .frame(maxWidth: .infinity)
                    .offset(y: -headerHeight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if includesWorkspaceHeader {
                    workspaceHeader(title: workspacePageTitle)
                        .padding(.horizontal, CosignTheme.mobileContentInset)
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                        .background(
                            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                                .ignoresSafeArea(edges: .top)
                        )
                }
            }
        if includesBottomDockInset {
            page.safeAreaInset(edge: .bottom, spacing: 0) {
                navigationDockInset
                    .background(
                        (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                            .ignoresSafeArea(edges: .bottom)
                    )
            }
        } else {
            page
        }
    }

    private var header: some View {
        workspaceHeader(title: workspacePageTitle)
    }

    private func workspaceHeader(title: String) -> some View {
        CosignWorkspaceRouteHeader(
            title: title,
            isDark: dark,
            actionsWidth: notificationsReady ? 99 : 50
        ) {
            headerActions
        }
    }

    private var headerActions: some View { headerActionButtons }

    private var headerActionButtons: some View {
        HStack(spacing: 0) {
            if notificationsReady {
                InAppNotificationBellLink(role: .creator) {
                    path.append(.notifications(initialNotificationID: nil))
                }
                Rectangle()
                    .fill(dark ? Color.white.opacity(0.18) : CosignTheme.softBorder)
                    .frame(width: 1, height: 22)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)
            }
            NavigationLink(value: Destination.profile) {
                Image(systemName: "person.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ink)
                    .cosignWorkspaceHeaderControl()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit Creator profile")
        }
        .cosignWorkspaceHeaderActionsSurface(isDark: dark)
    }

    private var additionalOpenDeals: [CreatorDealCard] {
        guard let nextDeal else { return openDeals }
        return openDeals.filter { $0.deal_id != nextDeal.deal_id }
    }

    private var dashboardMasthead: some View {
        VStack(alignment: .leading, spacing: 7) {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 8) {
                    creatorNameHeading
                    if !openDeals.isEmpty { activeDealCount }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 16) {
                        creatorNameHeading
                        Spacer(minLength: 4)
                        if !openDeals.isEmpty { activeDealCount }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        creatorNameHeading
                        if !openDeals.isEmpty { activeDealCount }
                    }
                }
            }
        }
    }

    private var creatorNameHeading: some View {
        Text(creatorName)
            .font(.system(.largeTitle, design: .rounded, weight: .bold))
            .tracking(-1.15)
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var activeDealCount: some View {
        Text(CreatorDeskDashboardPolicy.activeDealCountLabel(openDeals.count))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(muted)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CreatorDeskDashboardPolicy.activeDealCountLabel(openDeals.count))
    }

    @ViewBuilder
    private var nextStepCard: some View {
        if dealsFailed && deals.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                statePanel(
                    "Your active deals couldn’t load.",
                    detail: "Check your connection."
                )
                retryButton
            }
        } else if loading && deals.isEmpty {
            loadingPanel("Checking your active deals…")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if CreatorDeskDashboardPolicy.shouldShowRefreshWarning(
                    for: deals, didFail: dealsFailed
                ) {
                    staleDataNotice("Couldn’t refresh active deals.")
                }
                if let nextDeal {
                    nextWorkCard(nextDeal)
                } else {
                    findWorkCard
                }
            }
        }
    }

    private func nextWorkCard(_ deal: CreatorDealCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    nextActionLabel
                    dealStatusLabel(deal.deal_stage)
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    nextActionLabel
                    Spacer(minLength: 4)
                    dealStatusLabel(deal.deal_stage)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(deal.title ?? "Campaign")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .tracking(-0.55)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("creator-desk-next-work-title")
                Text(deal.brand_display_name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.77))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator-desk-next-work-brand")
            }

            if workspaceReady {
                NavigationLink {
                    CreatorDealWorkspaceView(
                        dealID: deal.deal_id,
                        expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(
                            campaignID: deal.campaign_id,
                            campaignVersion: deal.campaign_version,
                            campaignType: deal.campaign_type.rawValue,
                            title: deal.title,
                            dealOrigin: deal.deal_origin.rawValue,
                            acceptedAt: deal.accepted_at,
                            brandProfileID: deal.brand_profile_id,
                            brandHandle: deal.brand_handle,
                            brandDisplayName: deal.brand_display_name
                        )
                    )
                        .preferredColorScheme(colorScheme(for: appearance))
                } label: {
                    focusActionLabel(opensDealWorkroom ? "Open workroom" : "View accepted brief")
                }
                .accessibilityHint(opensDealWorkroom ? "Opens this deal’s workroom" : "Opens this deal’s brief")
            } else if dealsReady {
                Button { path = [.deals] } label: {
                    focusActionLabel("View deal")
                }
                .buttonStyle(.plain)
            } else {
                Text("Deal details aren’t available yet.")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(creatorFocusSurface)
    }

    private var creatorFocusSurface: some View {
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color(red: 51.0 / 255, green: 47.0 / 255, blue: 67.0 / 255),
                        Color(red: 68.0 / 255, green: 57.0 / 255, blue: 97.0 / 255),
                        Color(red: 86.0 / 255, green: 72.0 / 255, blue: 130.0 / 255),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            Circle()
                .strokeBorder(.white.opacity(0.09), lineWidth: 1)
                .frame(width: 190, height: 190)
                .overlay(Circle().strokeBorder(.white.opacity(0.055), lineWidth: 1).padding(15))
                .offset(x: 82, y: -74)
                .accessibilityHidden(true)
            Circle()
                .fill(.white.opacity(0.055))
                .frame(width: 96, height: 96)
                .blur(radius: 18)
                .offset(x: 22, y: -29)
                .accessibilityHidden(true)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.58), .white.opacity(0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1
            )
        }
        .shadow(color: CosignTheme.appearanceAccent.opacity(dark ? 0.18 : 0.2), radius: 24, x: 0, y: 12)
    }

    private func focusActionLabel(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.subheadline.weight(.bold))
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right")
                .font(.caption.weight(.bold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(CosignTheme.appearanceAccent)
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(.white, in: Capsule())
        .contentShape(Capsule())
    }

    private var nextActionLabel: some View {
        Text("NEXT ACTION")
            .font(.system(.caption2, design: .rounded, weight: .bold))
            .tracking(1.6)
            .foregroundStyle(.white.opacity(0.76))
    }

    private func dealStatusLabel(_ stage: CosignDealStage) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(stageLabel(stage))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(stageLabel(stage))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.19), lineWidth: 0.8))
            }
        }
        .accessibilityLabel("Status: \(stageLabel(stage))")
    }

    private var findWorkCard: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("No active deals")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("creator-desk-no-active-deals-title")
            Button {
                if boardReady { path = [.board] }
                else if dealsReady { path = [.deals] }
                else { path = [.profile] }
            } label: {
                focusActionLabel(boardReady ? "Browse campaigns" : dealsReady ? "View deals" : "Edit profile")
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(creatorFocusSurface)
    }

    private var additionalWorkSection: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(additionalOpenDeals.prefix(3).enumerated()), id: \.element.deal_id) { index, deal in
                dealCard(deal)
                if index < min(additionalOpenDeals.count, 3) - 1 {
                    Rectangle()
                        .fill(dark ? Color.white.opacity(0.11) : CosignTheme.softBorder.opacity(0.8))
                        .frame(height: 1)
                        .padding(.leading, 16)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var campaignsSection: some View {
        Group {
            if campaignsFailed && campaigns.isEmpty {
                VStack(spacing: 9) {
                    statePanel(
                        "Current campaign postings couldn’t load.",
                        detail: "Check your connection."
                    )
                    retryButton
                }
            } else if loading && campaigns.isEmpty {
                loadingPanel("Loading campaigns…")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if CreatorDeskDashboardPolicy.shouldShowRefreshWarning(
                        for: campaigns, didFail: campaignsFailed
                    ) {
                        staleDataNotice("Couldn’t refresh campaign postings.")
                    }
                    if campaignsToBrowse.isEmpty, !campaigns.isEmpty {
                        emptyPanel(
                            title: "No other campaigns to explore",
                            detail: "Campaigns you’ve applied to or are working on appear above."
                        )
                    } else if campaigns.isEmpty {
                        emptyPanel(
                            title: "No campaigns are open",
                            detail: "Pull to refresh to check again."
                        )
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(campaignsToBrowse.prefix(3).enumerated()), id: \.offset) { index, campaign in
                                campaignCard(campaign)
                                if index < min(campaignsToBrowse.count, 3) - 1 {
                                    Rectangle()
                                        .fill(dark ? Color.white.opacity(0.11) : CosignTheme.softBorder.opacity(0.8))
                                        .frame(height: 1)
                                        .padding(.leading, 16)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dealCard(_ deal: CreatorDealCard) -> some View {
        if workspaceReady {
            NavigationLink {
                CreatorDealWorkspaceView(
                    dealID: deal.deal_id,
                    expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(
                        campaignID: deal.campaign_id,
                        campaignVersion: deal.campaign_version,
                        campaignType: deal.campaign_type.rawValue,
                        title: deal.title,
                        dealOrigin: deal.deal_origin.rawValue,
                        acceptedAt: deal.accepted_at,
                        brandProfileID: deal.brand_profile_id,
                        brandHandle: deal.brand_handle,
                        brandDisplayName: deal.brand_display_name
                    )
                )
                    .preferredColorScheme(colorScheme(for: appearance))
            } label: {
                dealRow(deal, showsArrow: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint(opensDealWorkroom ? "Opens this deal’s workroom" : "Opens this deal’s brief")
        } else {
            dealRow(deal, showsArrow: false)
        }
    }

    private func dealRow(_ deal: CreatorDealCard, showsArrow: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .frame(width: 3, height: 42)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    Text(deal.title ?? "Campaign")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if showsArrow {
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(muted)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                    }
                }
                Text(deal.brand_display_name)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(stageLabel(deal.deal_stage))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func campaignCard(_ campaign: PublicCampaignCard) -> some View {
        NavigationLink {
            PublicCampaignDetailView(
                campaignID: campaign.campaign_id,
                expectedPublishedVersion: campaign.published_version
            )
                .preferredColorScheme(colorScheme(for: appearance))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(CosignTheme.appearanceAccent.opacity(0.82))
                    .frame(width: 3)
                    .padding(.vertical, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(campaign.brand_display_name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(typeLabel(campaign.campaign_type))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(campaign.brand_display_name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 2)
                                Text(typeLabel(campaign.campaign_type))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(campaign.brand_display_name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(typeLabel(campaign.campaign_type))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Text(campaign.title ?? "Campaign")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let summary = campaign.deliverables_summary, !summary.isEmpty {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .padding(.top, 16)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("creator-desk-campaign-\(campaign.campaign_id.uuidString.lowercased())")
        .accessibilityHint("View campaign posting")
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize >= .xxLarge {
                floatingNavigationSurface {
                    LazyVGrid(columns: accessibilityNavigationColumns, spacing: 5) {
                        accessibilityNavigationItem("Desk", icon: "desk", selected: isNavigationTabSelected(nil))
                        accessibilityNavigationItem("Board", icon: "board", destination: .board,
                                                    enabled: boardReady, selected: isNavigationTabSelected(.board))
                        accessibilityNavigationItem("Community", icon: "community", destination: .community,
                                                    enabled: communityReady, selected: isNavigationTabSelected(.community))
                        accessibilityNavigationItem("Deals", icon: "deals", destination: .deals,
                                                    enabled: dealsReady, selected: isNavigationTabSelected(.deals))
                        CreatorTrainingLockedNavigationItem(
                            selected: isNavigationTabSelected(.training),
                            isDark: dark,
                            onSelect: { selectWorkspaceTab(.training) },
                            accessibilityGrid: true
                        )
                        accessibilityNavigationItem("Office", icon: "office", destination: .office,
                                                    selected: isNavigationTabSelected(.office))
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Creator destinations")
            } else {
                floatingNavigationSurface {
                    HStack(spacing: 1) {
                        Button { selectWorkspaceTab(nil) } label: {
                            navItem("Desk", icon: "desk", selected: isNavigationTabSelected(nil))
                        }
                        .buttonStyle(CosignNavigationPressStyle())
                        .accessibilityIdentifier("creator-destination-desk")
                        if boardReady {
                            Button { selectWorkspaceTab(.board) } label: {
                                navItem("Board", icon: "board", selected: isNavigationTabSelected(.board))
                            }
                            .buttonStyle(CosignNavigationPressStyle())
                            .accessibilityIdentifier("creator-destination-board")
                        } else { navItem("Board", icon: "board", disabled: true) }
                        if communityReady {
                            Button { selectWorkspaceTab(.community) } label: {
                                navItem("Community", icon: "community", selected: isNavigationTabSelected(.community))
                            }
                            .buttonStyle(CosignNavigationPressStyle())
                            .accessibilityIdentifier("creator-destination-community")
                        } else { navItem("Community", icon: "community", disabled: true) }
                        if dealsReady {
                            Button { selectWorkspaceTab(.deals) } label: {
                                navItem("Deals", icon: "deals", selected: isNavigationTabSelected(.deals))
                            }
                            .buttonStyle(CosignNavigationPressStyle())
                            .accessibilityIdentifier("creator-destination-deals")
                        } else { navItem("Deals", icon: "deals", disabled: true) }
                        CreatorTrainingLockedNavigationItem(
                            selected: isNavigationTabSelected(.training),
                            isDark: dark,
                            onSelect: { selectWorkspaceTab(.training) }
                        )
                        Button { selectWorkspaceTab(.office) } label: {
                            navItem("Office", icon: "office", selected: isNavigationTabSelected(.office))
                        }
                        .buttonStyle(CosignNavigationPressStyle())
                        .accessibilityIdentifier("creator-destination-office")
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Creator destinations")
            }
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false, accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: icon, selected: selected, disabled: disabled,
                                     isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    @ViewBuilder
    private func floatingNavigationSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().cosignRoleDeskFloatingNavigationSurface(isDark: dark)
    }

    private func loadingPanel(_ value: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(value).font(.subheadline).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .padding(.horizontal, 14)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.softBorder.opacity(0.8), lineWidth: 1
        ))
    }

    private var accessibilityNavigationColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
    }

    @ViewBuilder
    private func accessibilityNavigationItem(_ title: String, icon: String,
                                             destination: Destination? = nil,
                                             enabled: Bool = true,
                                             selected: Bool = false) -> some View {
        if enabled {
            Button {
                selectWorkspaceTab(destination)
            } label: {
                navItem(title, icon: icon, selected: selected, accessibilityGrid: true)
            }
            .buttonStyle(CosignNavigationPressStyle())
            .accessibilityIdentifier("creator-destination-\(title.lowercased())")
        } else {
            navItem(title, icon: icon, selected: selected, disabled: true, accessibilityGrid: true)
        }
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
    }

    private func refresh() async {
        guard let client = try? CosignBackend.client,
              let session = try? await client.auth.session else {
            clearAccountScopedState(ownerID: nil)
            profileFailed = true
            loading = false
            return
        }
        let ownerID = session.user.id
        let requestIdentity = EmailAuthService.recoveryIdentity(session)
        if loadedAccountUserID != ownerID {
            clearAccountScopedState(ownerID: ownerID)
        }
        generation += 1
        let request = generation
        loading = true
        profileFailed = false
        dealsFailed = false
        campaignsFailed = false
        do {
            guard case .ready(let profileID) = try await OnboardingResumeService.creator() else {
                throw OnboardingResumeError.inconsistentState
            }
            let profile = try await loadCreatorDeskProfile(
                id: profileID, accessToken: session.accessToken
            )
            let currentOwnerID = client.auth.currentSession?.user.id
            guard !Task.isCancelled, profile.id == profileID,
                  EmailAuthService.activeRecoveryIdentity == requestIdentity, acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
            ) else { return }
            if let loadedProfileID, loadedProfileID != profileID {
                // Keep cached rows across a transient refresh error only for the
                // same Creator. Never carry one account's Desk into another.
                deals = []
                campaigns = []
                dealsFailed = false
                campaignsFailed = false
            }
            loadedProfileID = profileID
            creatorName = profile.display_name
            profileLoaded = true
            setCreatorWidgetSessionAccess(ownerID, true)
            Task { await refreshCreatorWidgetSnapshot(ownerID: ownerID) }
            Task { await CreatorDeadlineWidgetTimelineBridge.refresh(expectedSession: requestIdentity) }
        } catch {
            let currentOwnerID = client.auth.currentSession?.user.id
            guard !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == requestIdentity,
                  acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
            ) else { return }
            if error is OnboardingResumeError
                || (error as? WorkspaceLoadFailure)?.underlyingError is OnboardingResumeError {
                setCreatorWidgetSessionAccess(ownerID, false)
            }
            profileFailed = true
            loading = false
            return
        }

        do {
            let result = try await CreatorDealsService.list(
                limit: 20, expectedOwnerID: ownerID
            ).deals
            let currentOwnerID = client.auth.currentSession?.user.id
            guard acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
            ) else { return }
            deals = result
        } catch {
            let currentOwnerID = client.auth.currentSession?.user.id
            guard acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
            ) else { return }
            dealsFailed = true
        }
        do {
            let result = try await PublicCampaignCardsService.list(limit: 20).cards
            let statuses: [CreatorCampaignApplicationStatus]
            if boardReady && !result.isEmpty {
                statuses = try await CampaignApplicationService.applicationStatuses(
                    for: result,
                    expectedOwnerID: ownerID
                )
            } else {
                statuses = []
            }
            let currentOwnerID = client.auth.currentSession?.user.id
            guard acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
            ) else { return }
            campaigns = result
            campaignApplicationStatuses = statuses
        } catch {
            let currentOwnerID = client.auth.currentSession?.user.id
            guard acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
            ) else { return }
            campaignsFailed = true
        }
        guard let currentOwnerID = client.auth.currentSession?.user.id,
              acceptsRefresh(
                request: request,
                ownerID: ownerID,
                currentOwnerID: currentOwnerID
              ) else { return }
        loading = false
        // Keep due-soon reminders in the in-app feed without delaying the Desk.
        // The owner-scoped RPC deduplicates by deal; push and email stay off.
        if shouldMaterializeDueSoonReminders {
            Task {
                _ = try? await CreatorCampaignCalendarService.materializeDueSoonReminders(
                    expectedOwnerID: ownerID
                )
            }
        }
    }

    private func acceptsRefresh(request: Int, ownerID: UUID, currentOwnerID: UUID?) -> Bool {
        CreatorDeskDashboardPolicy.acceptsRefresh(
            requestGeneration: request,
            currentGeneration: generation,
            requestOwnerID: ownerID,
            currentOwnerID: currentOwnerID,
            displayedOwnerID: loadedAccountUserID
        )
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let activeOwnerID = session?.user.id
            guard CreatorDeskDashboardPolicy.requiresOwnerReset(
                activeOwnerID: activeOwnerID,
                displayedOwnerID: loadedAccountUserID
            ) else { continue }
            clearAccountScopedState(ownerID: activeOwnerID)
            if activeOwnerID != nil { await refresh() }
        }
    }

    @MainActor
    private func clearAccountScopedState(ownerID: UUID?) {
        generation += 1
        loadedAccountUserID = ownerID
        loadedProfileID = nil
        creatorName = "Creator"
        deals = []
        campaigns = []
        campaignApplicationStatuses = []
        profileLoaded = false
        profileFailed = false
        dealsFailed = false
        campaignsFailed = false
        loading = ownerID != nil
    }

    private var nextDeal: CreatorDealCard? {
        let priorities: [CosignDealStage: Int] = [
            .inProgress: 0, .signedPreStart: 1, .acceptedOrOutreach: 2,
            .contractPending: 3, .brandDispute: 4, .creatorMarkedComplete: 5,
            .paymentDue: 6, .paymentInProgress: 7, .approved: 8, .completed: 9,
            .readOnlyArchive: 10,
        ]
        return deals.filter { $0.deal_stage != .readOnlyArchive && $0.deal_stage != .completed }
            .sorted { (priorities[$0.deal_stage] ?? 20) < (priorities[$1.deal_stage] ?? 20) }
            .first
    }

    private func stageLabel(_ stage: CosignDealStage) -> String {
        switch stage {
        case .acceptedOrOutreach: "Accepted"
        case .contractPending: "Contract being prepared"
        case .signedPreStart: "Signed · Before start"
        case .inProgress: "In progress"
        case .creatorMarkedComplete: "Awaiting Brand review"
        case .brandDispute: "Completion under review"
        case .approved: "Approved"
        case .paymentDue: "Payment update"
        case .paymentInProgress: "Payment in progress"
        case .completed: "Completed"
        case .readOnlyArchive: "Archived"
        }
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func sectionHeading(_ title: String, trailing: String? = nil,
                                action: @escaping () -> Void = {}) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(trailing)
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold))
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func microLabel(_ value: String) -> some View {
        Text(value.uppercased()).font(.system(size: 10, weight: .bold))
            .tracking(0.8).foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
    }

    private func statePanel(_ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            if let detail {
                Text(detail).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: detail == nil ? 54 : 70, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.softBorder.opacity(0.8), lineWidth: 1
        ))
    }

    private func staleDataNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Text("Showing the last loaded information.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await refresh() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if dark {
                shape.fill(CosignTheme.darkSoftSurface)
                    .overlay {
                        shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                    }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
                    .overlay {
                        shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                    }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func emptyPanel(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: detail.isEmpty ? 0 : 5) {
            Text(title).font(.headline).foregroundStyle(ink)
            if !detail.isEmpty {
                Text(detail).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: detail.isEmpty ? 56 : 78, alignment: .leading)
        .padding(.horizontal, 15).padding(.vertical, 10)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.softBorder.opacity(0.8), lineWidth: 1
        ))
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}

private struct CreatorOfficeView: View {
    let creatorName: String
    let appearance: CosignAppearance
    let navigationDock: AnyView
    let dealsReady: Bool
    let boardReady: Bool
    let communityReady: Bool
    let rankPathReady: Bool
    let onOpenProfile: () -> Void
    let onOpenAppearance: () -> Void
    let onSignOutRequested: () -> Void
    let onOpenDesk: () -> Void
    let onOpenBoard: () -> Void
    let onOpenCommunity: () -> Void
    let onOpenDeals: () -> Void
    let onOpenTraining: () -> Void
    let onOpenCalendar: () -> Void
    let onOpenWallet: () -> Void
    let onOpenPerformance: () -> Void
    let onOpenDailyFeatured: () -> Void
    let onOpenReferrals: () -> Void
    let onOpenRankPath: () -> Void
    let onOpenQuests: () -> Void
    let onOpenUsageAnalytics: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var progression: CreatorProgressionSnapshot?
    @State private var loginStreak: CreatorLoginStreakSnapshot?
    @State private var progressionLoaded = false
    @State private var progressionLoadFailed = false
    @State private var progressionLoadGeneration = 0
    @State private var loginStreakLoading = true
    @State private var loginStreakLoadFailed = false
    @State private var loginStreakLoadGeneration = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var progressionAccent: Color {
        dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
    }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var progressionCardMinimumHeight: CGFloat {
        if dynamicTypeSize.isAccessibilitySize { return 360 }
        if dynamicTypeSize >= .xxLarge { return 270 }
        return 230
    }
    private var progressionSectionMinimumHeight: CGFloat {
        progressionCardMinimumHeight + (rankPathReady
            ? (dynamicTypeSize.isAccessibilitySize ? 112 : 76)
            : 0)
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(title: "Office", detail: nil, isDark: dark)
                    }
                    profileCard

                    sectionTitle("Your progress", title: "Credits & rank")
                    if let progression {
                        VStack(alignment: .leading, spacing: 18) {
                            progressionCard(progression)
                            if rankPathReady {
                                Button(action: onOpenRankPath) {
                                    actionRow("View rank path", detail: "See configured ranks and unlocks.", icon: "chart.line.uptrend.xyaxis")
                                }
                                .buttonStyle(.plain)
                                .background(surface, in: RoundedRectangle(cornerRadius: 15))
                                .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                                    dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                                ))
                                .accessibilityHint("Opens your configured Creator rank path")
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: progressionSectionMinimumHeight,
                               alignment: .topLeading)
                    } else if progressionLoadFailed {
                        VStack(alignment: .leading, spacing: 10) {
                            unavailableCard(
                                title: "Progress couldn’t load.",
                                detail: "Check your connection and try again."
                            )
                            Button("Try again") { Task { await loadProgression() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                                .frame(minHeight: 44)
                        }
                        .frame(maxWidth: .infinity, minHeight: progressionSectionMinimumHeight,
                               alignment: .topLeading)
                    } else if progressionLoaded {
                        unavailableCard(
                            title: "Progress isn’t available yet.",
                            detail: "Credits and ranks will appear when ready."
                        )
                        .frame(maxWidth: .infinity, minHeight: progressionSectionMinimumHeight,
                               alignment: .topLeading)
                    } else {
                        ProgressView("Loading progress…")
                            .font(.footnote).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: progressionSectionMinimumHeight,
                                   alignment: .topLeading)
                    }
                    Button(action: onOpenQuests) {
                        actionRow("Quests", detail: "Track verified tasks and Credits.", icon: "checklist")
                    }
                    .buttonStyle(.plain)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))

                    sectionTitle("Analytics", title: "Creator performance")
                    Button(action: onOpenPerformance) {
                        actionRow(
                            "View performance",
                            detail: "Review TikTok views and engagement from your recent videos.",
                            icon: "chart.bar.xaxis"
                        )
                    }
                    .buttonStyle(.plain)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .accessibilityIdentifier("creator-performance-office-entry")

                    sectionTitle("Community", title: "Referral program")
                    Button(action: onOpenReferrals) {
                        actionRow(
                            "Referral program",
                            detail: "Pending launch · links and rewards are not active.",
                            icon: "person.2.badge.plus"
                        )
                    }
                    .buttonStyle(.plain)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .accessibilityIdentifier("creator-referral-program-entry")

                    sectionTitle("Payments", title: "Wallet")
                    Button(action: onOpenWallet) {
                        actionRow("Open wallet", detail: "Review balance activity and campaign payment records.", icon: "creditcard")
                    }
                    .buttonStyle(.plain)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                    .accessibilityIdentifier("creator-wallet-office-entry")
                    .accessibilityHint("Opens Creator balance activity and campaign payment records.")

                    sectionTitle("Account", title: "Profile & settings")
                    VStack(spacing: 0) {
                        NavigationLink {
                            CreatorProfileAccountsView(appearance: appearance)
                        } label: {
                            actionRow("Featured accounts", detail: "Choose which verified accounts appear publicly.", icon: "link")
                        }
                        Divider().padding(.leading, 58)
                        Button(action: onOpenDailyFeatured) {
                            actionRow(
                                "Daily creator feature",
                                detail: "Choose whether your profile can enter the fair rotation.",
                                icon: "arrow.triangle.2.circlepath"
                            )
                        }
                        .accessibilityIdentifier("creator-daily-featured-settings-entry")
                        Divider().padding(.leading, 58)
                        Button(action: onOpenAppearance) {
                            actionRow("Appearance", detail: "Choose light, dark, or system appearance.", icon: "circle.lefthalf.filled")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("creator-appearance-office-entry")
                        Divider().padding(.leading, 58)
                        Button(action: onOpenUsageAnalytics) {
                            actionRow("Usage analytics", detail: "Choose whether limited app activity is shared.", icon: "chart.bar.xaxis")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("creator-usage-analytics-entry")
                        Divider().padding(.leading, 58)
                        NavigationLink {
                            AccountLifecycleView(appearance: appearance, onSignOutRequested: onSignOutRequested)
                        } label: {
                            actionRow("Account & data", detail: "Manage account access, data, and sign out.", icon: "lock.shield")
                        }
                        .accessibilityIdentifier("creator-office.account-data")
                    }
                    .background(surface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))

                    sectionTitle("Work", title: "Work & learning")
                    VStack(spacing: 0) {
                        Button(action: onOpenCalendar) {
                            actionRow("Campaign calendar", detail: "See deadlines from accepted campaign briefs.", icon: "calendar")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("creator-campaign-calendar-entry")
                        unavailableActionRow(
                            "Training",
                            detail: CreatorTrainingAvailabilityCopy.unavailableReason,
                            icon: "lock.fill"
                        )
                        .accessibilityIdentifier("creator-training-locked-office")
                        if dealsReady {
                            Divider().padding(.leading, 58)
                            Button(action: onOpenDeals) {
                                actionRow("Work history", detail: "Review your recorded campaigns and deliverables.", icon: "briefcase")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(surface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))

                    sectionTitle("Help", title: "Support")
                    VStack(spacing: 0) {
                        Link(destination: CosignSupportLinks.discordInviteURL) {
                            actionRow("Discord support", detail: "Public community. Keep account, campaign, and payment details private.", icon: "bubble.left.and.bubble.right")
                        }
                        .accessibilityHint("Opens Discord. Keep account, campaign, and payment details private.")
                        Divider().padding(.leading, 58)
                        NavigationLink {
                            SupportTicketsView(appearance: appearance)
                        } label: {
                            actionRow(
                                "Contact support",
                                detail: SupportTicketsAvailability.ready
                                    ? "Send a private support ticket and check replies."
                                    : "View in-app support availability.",
                                icon: "questionmark.circle"
                            )
                        }
                    }
                    .background(surface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .refreshable { await loadProgression() }
            .accessibilityIdentifier("creator-office-scroll-view")
        }
        // Reserve the dock at the Office container level. Applying this to the
        // ScrollView leaves its frame extending behind the floating dock on a
        // pushed route, so bottom settings can appear tappable while covered.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            navigationDock
                .background(canvas.ignoresSafeArea(edges: .bottom))
        }
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await loadProgression() }
    }

    @MainActor private func loadProgression() async {
        progressionLoadGeneration += 1
        let progressionRequest = progressionLoadGeneration
        loginStreakLoadGeneration += 1
        let streakRequest = loginStreakLoadGeneration
        progression = nil
        progressionLoaded = false
        progressionLoadFailed = false
        loginStreakLoading = true
        loginStreakLoadFailed = false
        loginStreak = nil

        do {
            let client = try CosignBackend.client
            let ownerID = try await client.auth.session.user.id
            let streak = try await CreatorProgressionService.checkIn(
                timeZoneIdentifier: TimeZone.autoupdatingCurrent.identifier,
                expectedOwnerID: ownerID
            )
            guard !Task.isCancelled, streakRequest == loginStreakLoadGeneration,
                  client.auth.currentSession?.user.id == ownerID else { return }
            loginStreak = streak
        } catch {
            guard !Task.isCancelled, streakRequest == loginStreakLoadGeneration else { return }
            loginStreak = nil
            loginStreakLoadFailed = true
        }
        if streakRequest == loginStreakLoadGeneration { loginStreakLoading = false }

        do {
            let client = try CosignBackend.client
            let ownerID = try await client.auth.session.user.id
            let widgetBinding = CreatorWidgetTimelineBridge.currentBinding(for: ownerID)
            let snapshot = try await CreatorProgressionService.load(expectedOwnerID: ownerID)
            let currentOwnerID = client.auth.currentSession?.user.id
            guard !Task.isCancelled, progressionRequest == progressionLoadGeneration,
                  currentOwnerID == ownerID else { return }
            progression = snapshot
            progressionLoaded = true
            await publishCreatorWidgetSnapshot(snapshot, binding: widgetBinding)
        } catch {
            guard !Task.isCancelled, progressionRequest == progressionLoadGeneration else { return }
            progressionLoadFailed = true
            progressionLoaded = true
        }
    }

    private func progressionCard(_ snapshot: CreatorProgressionSnapshot) -> some View {
        let start = snapshot.current_rank_credits ?? 0
        let span = snapshot.next_rank_credits.map { max(1, $0 - start) } ?? 0
        let progress = span == 0 ? 1 : min(1, max(0,
            Double(snapshot.credits_balance - start) / Double(span)
        ))

        return VStack(alignment: .leading, spacing: 15) {
            creditBalance(snapshot.credits_balance, progress: progress, nextRank: snapshot.next_rank_name,
                          showsProgress: snapshot.rank_configured)
            loginStreakSummary

            if snapshot.rank_configured {
                rankSummary(snapshot)
            } else {
                Text("Ranks aren’t configured yet.")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: progressionCardMinimumHeight, alignment: .leading)
        .background(CosignTheme.selectionSurface(isDark: dark), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
            lineWidth: 1
        ))
    }

    @ViewBuilder
    private func creditBalance(_ balance: Int, progress: Double, nextRank: String?, showsProgress: Bool) -> some View {
        let balanceContent = VStack(alignment: .leading, spacing: 3) {
            Text("Cosign Credits")
                .font(.caption.weight(.bold)).foregroundStyle(muted)
            Text(balance.formatted())
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .tracking(-1.4).foregroundStyle(ink)
            Text("From verified activity")
                .font(.caption).foregroundStyle(muted)
        }

        if showsProgress {
            let progressChart = ZStack {
                Circle().stroke(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(progressionAccent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(progress * 100))%")
                    .font(.caption.weight(.bold)).foregroundStyle(ink)
            }
            .frame(width: 66, height: 66)
            .accessibilityElement()
            .accessibilityLabel(nextRank.map { "Progress to \($0)" } ?? "Highest configured rank")
            .accessibilityValue("\(Int(progress * 100)) percent")

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    balanceContent
                    progressChart
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    balanceContent
                    Spacer(minLength: 0)
                    progressChart
                }
            }
        } else {
            balanceContent
        }
    }

    private func rankSummary(_ snapshot: CreatorProgressionSnapshot) -> some View {
        ViewThatFits(in: .horizontal) {
            rankSummaryRow(snapshot, stacks: false)
            rankSummaryRow(snapshot, stacks: true)
        }
        .padding(.top, 2)
        .overlay(alignment: .top) {
            Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).frame(height: 1)
        }
    }

    private func rankSummaryRow(_ snapshot: CreatorProgressionSnapshot, stacks: Bool) -> some View {
        Group {
            if stacks || dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    currentRankSummary(snapshot)
                    nextRankSummary(snapshot, alignment: .leading)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    currentRankSummary(snapshot)
                    Spacer(minLength: 6)
                    nextRankSummary(snapshot, alignment: .trailing)
                }
            }
        }
        .padding(.top, 12)
    }

    private func currentRankSummary(_ snapshot: CreatorProgressionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Current rank")
                .font(.caption.weight(.medium)).foregroundStyle(muted)
            Text(snapshot.current_rank_name ?? "Not ranked yet")
                .font(.subheadline.weight(.bold)).foregroundStyle(ink)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func nextRankSummary(
        _ snapshot: CreatorProgressionSnapshot, alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            if let nextRank = snapshot.next_rank_name,
               let remaining = snapshot.credits_to_next_rank {
                Text(nextRank)
                    .font(.subheadline.weight(.bold)).foregroundStyle(ink)
                Text("\(remaining.formatted()) Credits to go")
                    .font(.caption).foregroundStyle(muted)
            } else {
                Text("Highest configured rank")
                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
        }
        .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var loginStreakSummary: some View {
        if let loginStreak {
            ViewThatFits(in: .horizontal) {
                loginStreakRow(loginStreak, stacks: false)
                loginStreakRow(loginStreak, stacks: true)
            }
            .padding(.top, 12)
            .overlay(alignment: .top) {
                Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).frame(height: 1)
            }
            .accessibilityElement(children: .combine)
        } else if loginStreakLoading {
            HStack(spacing: 9) {
                ProgressView().tint(progressionAccent).scaleEffect(0.82)
                Text("Checking login streak…")
                    .font(.caption.weight(.medium)).foregroundStyle(muted)
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            .overlay(alignment: .top) {
                Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).frame(height: 1)
            }
            .accessibilityElement(children: .combine)
        } else if loginStreakLoadFailed {
            loginStreakFailureRow
            .padding(.top, 12)
            .overlay(alignment: .top) {
                Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder).frame(height: 1)
            }
        }
    }

    @ViewBuilder private var loginStreakFailureRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                loginStreakFailureMessage
                loginStreakRetryButton
            }
        } else {
            HStack(spacing: 9) {
                loginStreakFailureMessage
                Spacer(minLength: 8)
                loginStreakRetryButton
            }
        }
    }

    private var loginStreakFailureMessage: some View {
        Text("Login streak unavailable")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var loginStreakRetryButton: some View {
        Button {
            Task { await refreshLoginStreak() }
        } label: {
            Text("Retry")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 11)
                .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 36)
                .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(progressionAccent)
    }

    private func loginStreakRow(_ streak: CreatorLoginStreakSnapshot, stacks: Bool) -> some View {
        Group {
            if stacks || dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    loginStreakTitle(streak)
                    loginStreakDetails(streak, alignment: .leading)
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    loginStreakTitle(streak)
                    Spacer(minLength: 6)
                    loginStreakDetails(streak, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loginStreakTitle(_ streak: CreatorLoginStreakSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Login streak")
                .font(.caption.weight(.medium)).foregroundStyle(muted)
            Text("\(streak.streak_days)-day streak")
                .font(.subheadline.weight(.bold)).foregroundStyle(ink)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func loginStreakDetails(
        _ streak: CreatorLoginStreakSnapshot, alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text("\(streak.checkins_this_week)/7 this week")
                .font(.caption.weight(.semibold)).foregroundStyle(ink)
            Text(streak.creditsAwardedToday > 0
                 ? "+\(streak.creditsAwardedToday.formatted()) Credits today"
                 : "Checked in today")
                .font(.caption).foregroundStyle(muted)
                .monospacedDigit()
        }
        .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(streak.creditsAwardedToday > 0
            ? "\(streak.checkins_this_week) of 7 check-ins this week. \(streak.creditsAwardedToday.formatted()) Cosign Credits awarded today."
            : "\(streak.checkins_this_week) of 7 check-ins this week. Checked in today.")
    }

    @MainActor private func refreshLoginStreak() async {
        loginStreakLoadGeneration += 1
        let streakRequest = loginStreakLoadGeneration
        loginStreakLoading = true
        loginStreakLoadFailed = false
        do {
            let client = try CosignBackend.client
            let ownerID = try await client.auth.session.user.id
            let widgetBinding = CreatorWidgetTimelineBridge.currentBinding(for: ownerID)
            let snapshot = try await CreatorProgressionService.checkIn(
                timeZoneIdentifier: TimeZone.autoupdatingCurrent.identifier,
                expectedOwnerID: ownerID
            )
            guard !Task.isCancelled, streakRequest == loginStreakLoadGeneration else { return }
            loginStreak = snapshot
            progressionLoadGeneration += 1
            let progressionRequest = progressionLoadGeneration
            if let refreshedProgression = try? await CreatorProgressionService.load(
                expectedOwnerID: ownerID
            ),
               !Task.isCancelled, progressionRequest == progressionLoadGeneration,
               (client.auth.currentSession?.user.id) == ownerID {
                progression = refreshedProgression
                await publishCreatorWidgetSnapshot(refreshedProgression, binding: widgetBinding)
            }
        } catch {
            guard !Task.isCancelled, streakRequest == loginStreakLoadGeneration else { return }
            loginStreak = nil
            loginStreakLoadFailed = true
        }
        if streakRequest == loginStreakLoadGeneration { loginStreakLoading = false }
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3), spacing: 6) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk, accessibilityGrid: true)
                    workspaceNavItem("Board", icon: "rectangle.stack", action: boardReady ? onOpenBoard : nil, accessibilityGrid: true)
                    workspaceNavItem("Community", icon: "person.2", action: communityReady ? onOpenCommunity : nil, accessibilityGrid: true)
                    workspaceNavItem("Deals", icon: "deals", action: dealsReady ? onOpenDeals : nil, accessibilityGrid: true)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining, accessibilityGrid: true)
                    navItem("Office", icon: "office", selected: true, accessibilityGrid: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Creator destinations")
            } else {
                HStack(spacing: 0) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk)
                    workspaceNavItem("Board", icon: "rectangle.stack", action: boardReady ? onOpenBoard : nil)
                    workspaceNavItem("Community", icon: "person.2", action: communityReady ? onOpenCommunity : nil)
                    workspaceNavItem("Deals", icon: "deals", action: dealsReady ? onOpenDeals : nil)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining)
                    navItem("Office", icon: "office", selected: true)
                }
            }
        }
        .cosignRoleDeskFloatingNavigationSurface(isDark: dark)
    }

    @ViewBuilder private func workspaceNavItem(_ title: String, icon: String,
                                                action: (() -> Void)?,
                                                accessibilityGrid: Bool = false) -> some View {
        if let action {
            Button(action: action) { navItem(title, icon: icon, accessibilityGrid: accessibilityGrid) }
                .buttonStyle(CosignNavigationPressStyle())
        } else {
            navItem(title, icon: icon, disabled: true, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false, accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: icon, selected: selected, disabled: disabled,
                                     isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    private var profileCard: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        profileAvatar
                        Spacer(minLength: 0)
                        editProfileButton
                    }
                    profileIdentity
                }
            } else {
                HStack(spacing: 14) {
                    profileAvatar
                    profileIdentity
                    Spacer(minLength: 0)
                    editProfileButton
                }
            }
        }
        .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var profileAvatar: some View {
        Text(creatorName.trimmingCharacters(in: .whitespacesAndNewlines).first.map(String.init)?.uppercased() ?? "C")
            .font(.title2.weight(.bold)).foregroundStyle(CosignTheme.purple)
            .frame(width: 58, height: 58).background(CosignTheme.lavenderWash, in: Circle())
            .accessibilityHidden(true)
    }

    private var profileIdentity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(creatorName.isEmpty ? "Creator" : creatorName)
                .font(.headline).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Creator account")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var editProfileButton: some View {
        Button(action: onOpenProfile) {
            Text("Edit")
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                .frame(minWidth: 44, minHeight: 44)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? 72 : nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit Creator profile")
    }

    private func sectionTitle(_ eyebrow: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased()).font(.system(size: 10, weight: .bold))
                .tracking(0.8).foregroundStyle(muted)
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 8)
    }

    private func unavailableCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private func actionRow(_ title: String, detail: String, icon: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        actionRowIcon(icon)
                        Spacer(minLength: 3)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                            .foregroundStyle(muted).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(detail).font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.horizontal, 14)
            } else {
                HStack(spacing: 12) {
                    actionRowIcon(icon)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text(detail).font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 3)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        .foregroundStyle(muted).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.horizontal, 14)
            }
        }
    }

    private func unavailableActionRow(_ title: String, detail: String, icon: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: icon).font(.system(size: 18, weight: .medium))
                        .foregroundStyle(muted).frame(width: 34, height: 36)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(detail).font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .padding(.horizontal, 14)
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: icon).font(.system(size: 18, weight: .medium))
                        .foregroundStyle(muted).frame(width: 34, height: 36)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                        Text(detail).font(.caption).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 3)
                }
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .padding(.horizontal, 14)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func actionRowIcon(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 18, weight: .medium))
            .foregroundStyle(muted).frame(width: 34, height: 36)
            .background(CosignTheme.selectionSurface(isDark: dark), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

enum CreatorWalletRequestContext {
    static func scopedOwner(activeOwnerID: UUID?, expectedOwnerID: UUID?) -> UUID? {
        expectedOwnerID == nil || expectedOwnerID == activeOwnerID ? activeOwnerID : nil
    }

    static func requiresReset(activeOwnerID: UUID?, loadedOwnerID: UUID?) -> Bool {
        activeOwnerID != loadedOwnerID
    }

    static func acceptsResponse(
        ownerID: UUID,
        currentOwnerID: UUID?,
        listOwnerID: UUID?,
        requestGeneration: Int,
        activeGeneration: Int
    ) -> Bool {
        requestGeneration == activeGeneration &&
            ownerID == currentOwnerID &&
            ownerID == listOwnerID
    }
}

private struct CreatorWalletWithdrawalSection: View {
    let ownerID: UUID?
    let balances: [CreatorWalletLedgerBalance]
    let testSession: EmailRecoverySessionPolicy.Identity?
    let refreshGeneration: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var currencyCode = "USD"
    @State private var amountText = ""
    @State private var quote: CreatorWalletWithdrawalQuote?
    @State private var pendingAttempt: CreatorWalletWithdrawalAttempt?
    @State private var recoveryOwnerID: UUID?
    @State private var mayRetryAttempt = false
    @State private var records: [CreatorWalletWithdrawalRecord] = []
    @State private var testBalances: [CreatorWalletLedgerBalance]?
    @State private var testBalanceRequest: UUID?
    @State private var testBalanceFailed = false
    @State private var historyRequest: UUID?
    @State private var historyFailed = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var confirmingRequest = false
    @State private var requestToCancel: CreatorWalletWithdrawalRecord?
    @State private var confirmingCancellation = false
    @State private var ownerRequestGeneration = 0

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: isDark) }
    private var surface: Color { isDark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface }
    private var withdrawalMode: CreatorStripeConnectMode? { CreatorWalletWithdrawalBuildGate.mode() }
    private var withdrawalLabel: String {
        switch withdrawalMode {
        case .live: "Live"
        case .test: "Stripe Test"
        case nil: "Pending"
        }
    }
    private var availableCurrencies: [String] {
        let eligible = withdrawalMode == .test
            ? (testBalances ?? []).filter { $0.balance_minor > 0 }
            : balances
        return eligible.map(\.currency_code).sorted()
    }
    private var testBalanceReady: Bool {
        withdrawalMode != .test ||
            (testBalances != nil && !loadingHistory && testBalanceRequest == nil && !testBalanceFailed)
    }
    private var loadingHistory: Bool { historyRequest != nil }
    private var recoveryLoaded: Bool { ownerID != nil && recoveryOwnerID == ownerID }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Withdrawals")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(withdrawalLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("Withdrawals")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(withdrawalLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }

            if withdrawalMode == nil {
                Text("Withdrawal requests aren’t enabled in this build yet. Your recorded balance isn’t available to withdraw, and Cosign hasn’t sent a payout.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let ownerID, withdrawalMode != .test
                        || isCurrentOwnerRequest(ownerID, generation: ownerRequestGeneration) {
                if withdrawalMode == .test { testBalanceSummary(ownerID: ownerID) }
                if !recoveryLoaded {
                    Button("Load saved withdrawal request") {
                        Task { await restoreAttempt(ownerID: ownerID) }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .disabled(isWorking)
                } else if let pendingAttempt, pendingAttempt.ownerID == ownerID {
                    savedRequest(pendingAttempt)
                } else {
                    requestForm(ownerID: ownerID)
                }
                withdrawalHistory
            } else {
                Text("Sign in to view withdrawal options.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            }

            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.green)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.wallet.withdrawal-status")
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isDark ? Color.orange.opacity(0.95) : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.wallet.withdrawal-error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            isDark ? Color.white.opacity(0.12) : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityIdentifier("creator.wallet.withdrawals")
        .onChange(of: ownerID) { _, _ in
            ownerRequestGeneration += 1
            quote = nil
            pendingAttempt = nil
            recoveryOwnerID = nil
            mayRetryAttempt = false
            records = []
            testBalances = nil
            testBalanceRequest = nil
            testBalanceFailed = false
            historyRequest = nil
            historyFailed = false
            isWorking = false
            errorMessage = nil
            statusMessage = nil
            amountText = ""
            confirmingRequest = false
            requestToCancel = nil
            confirmingCancellation = false
        }
        .task(id: ownerID) {
            guard withdrawalMode != nil, let ownerID else { return }
            await restoreAttempt(ownerID: ownerID)
            await loadHistory(ownerID: ownerID)
        }
        .onChange(of: refreshGeneration) { _, _ in
            guard withdrawalMode != nil, let ownerID else { return }
            Task { await loadHistory(ownerID: ownerID) }
        }
        .onChange(of: testBalances) { _, _ in
            quote = nil
            if pendingAttempt == nil { confirmingRequest = false }
        }
        .onChange(of: availableCurrencies) { _, currencies in
            if !currencies.contains(currencyCode), let first = currencies.first {
                currencyCode = first
            }
            quote = nil
            amountText = ""
        }
        .onChange(of: amountText) { _, _ in
            quote = nil
            errorMessage = nil
        }
        .onChange(of: currencyCode) { _, _ in
            quote = nil
            errorMessage = nil
        }
        .confirmationDialog("Confirm withdrawal request", isPresented: $confirmingRequest) {
            Button(pendingAttempt == nil ? (withdrawalMode == .live ? "Request withdrawal" : "Request payout") : "Retry same request") {
                Task { await submitRequest() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            if let reviewedQuote = pendingAttempt?.quote ?? quote {
                Text(withdrawalConfirmationCopy(for: reviewedQuote))
            } else {
                Text("Review the current quote before requesting a payout.")
            }
        }
        .confirmationDialog("Cancel withdrawal request", isPresented: $confirmingCancellation) {
            Button("Cancel request", role: .destructive) {
                guard let ownerID, let requestToCancel else { return }
                Task { await cancelRequest(requestToCancel, ownerID: ownerID) }
            }
            Button("Keep request", role: .cancel) { }
        } message: {
            Text("The reserved amount will return to the available wallet balance.")
        }
    }

    private func savedRequest(_ attempt: CreatorWalletWithdrawalAttempt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Saved withdrawal request")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            quoteSummary(attempt.quote)
            Button(isWorking ? "Checking request…" : "Check withdrawal status") {
                Task { await checkSavedRequest(attempt) }
            }
            .frame(minHeight: 44, alignment: .leading)
            .disabled(isWorking)
            .accessibilityIdentifier("creator.wallet.withdrawal-check-saved")
            if mayRetryAttempt {
                Button("Retry same request") { confirmingRequest = true }
                    .frame(minHeight: 44, alignment: .leading)
                    .disabled(isWorking)
                    .accessibilityIdentifier("creator.wallet.withdrawal-retry-saved")
            }
        }
    }

    private func testBalanceSummary(ownerID: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Available Stripe Test balance")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            if loadingHistory || testBalanceRequest != nil || (testBalances == nil && !testBalanceFailed) {
                ProgressView("Loading Stripe Test balance…")
                    .font(.footnote)
                    .tint(accent)
            } else if testBalanceFailed {
                Text("Stripe Test balance couldn’t load.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                Button("Retry Stripe Test balance") {
                    Task { await loadTestBalances(ownerID: ownerID) }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(minHeight: 44, alignment: .leading)
                .disabled(isWorking)
            } else if let testBalances, !testBalances.isEmpty {
                ForEach(testBalances.sorted(by: { $0.currency_code < $1.currency_code })) { balance in
                    amountRow(balance.currency_code, value: money(balance.balance_minor, balance.currency_code))
                }
            } else {
                Text("No Stripe Test funds are available.")
                    .font(.footnote)
                    .foregroundStyle(muted)
            }
        }
        .accessibilityIdentifier("creator.wallet.withdrawal-test-balances")
    }

    @ViewBuilder
    private func requestForm(ownerID: UUID) -> some View {
        if testBalanceReady && !availableCurrencies.isEmpty {
            if availableCurrencies.count > 1 {
                Picker("Currency", selection: $currencyCode) {
                    ForEach(availableCurrencies, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("creator.wallet.withdrawal-currency")
            } else if let onlyCurrency = availableCurrencies.first {
                Text(onlyCurrency)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(muted)
                    .onAppear { currencyCode = onlyCurrency }
            }

            TextField("Amount", text: $amountText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Withdrawal amount")
                .accessibilityIdentifier("creator.wallet.withdrawal-amount")

            Button {
                Task { await prepareQuote(ownerID: ownerID) }
            } label: {
                HStack(spacing: 8) {
                    if isWorking { ProgressView().controlSize(.small) }
                    Text(isWorking ? "Checking fees…" : "Review withdrawal")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(.white)
                .background(CosignTheme.purple, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isWorking || minorUnits(from: amountText, currency: currencyCode) == nil)
            .accessibilityIdentifier("creator.wallet.withdrawal-review")

            if let quote {
                quoteSummary(quote)
                Button("Confirm withdrawal request") {
                    confirmingRequest = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(minHeight: 44)
                .disabled(isWorking)
                .accessibilityIdentifier("creator.wallet.withdrawal-confirm")
            }
        } else if withdrawalMode != .test {
            Text("No recorded balance is available to request.")
                .font(.subheadline)
                .foregroundStyle(muted)
        }
    }

    private func quoteSummary(_ quote: CreatorWalletWithdrawalQuote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Review the quoted amounts")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Text("Currency: \(quote.currency_code)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
            amountRow("Requested", value: money(quote.amount_minor, quote.currency_code))
            amountRow("Cosign fee", value: money(quote.cosign_fee_minor, quote.currency_code))
            amountRow("Stripe transfer cost", value: money(quote.stripe_fee_minor, quote.currency_code))
            Divider().overlay(isDark ? Color.white.opacity(0.1) : CosignTheme.softBorder)
            amountRow("Estimated payout", value: money(quote.payout_amount_minor, quote.currency_code))
            Text("Minimum \(money(quote.minimum_amount_minor, quote.currency_code)). Quote expires \(quoteExpiryLabel(quote)).")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(isDark ? CosignTheme.darkCanvas.opacity(0.55) : Color.white.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("creator.wallet.withdrawal-quote")
    }

    private func withdrawalConfirmationCopy(for quote: CreatorWalletWithdrawalQuote) -> String {
        let nextStep = quote.providerMode == .live
            ? "Cosign will reserve the amount and queue your withdrawal. You can cancel the request before payout processing starts."
            : "Cosign will reserve the amount and submit the payout in Stripe Test mode."
        return "Currency \(quote.currency_code). Requested \(money(quote.amount_minor, quote.currency_code)); Cosign fee \(money(quote.cosign_fee_minor, quote.currency_code)); Stripe transfer cost \(money(quote.stripe_fee_minor, quote.currency_code)); estimated payout \(money(quote.payout_amount_minor, quote.currency_code)). Quote expires \(quoteExpiryLabel(quote)). \(nextStep)"
    }

    private func quoteExpiryLabel(_ quote: CreatorWalletWithdrawalQuote) -> String {
        DealPaymentTimestamp.date(from: quote.expires_at)?.formatted(
            date: .abbreviated, time: .shortened
        ) ?? "soon"
    }

    @ViewBuilder
    private func amountRow(_ title: String, value: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(muted)
                    Text(value).foregroundStyle(ink).monospacedDigit()
                }
            } else {
                HStack {
                    Text(title).foregroundStyle(muted)
                    Spacer(minLength: 8)
                    Text(value).foregroundStyle(ink).monospacedDigit()
                }
            }
        }
        .font(.footnote.weight(.medium))
    }

    @ViewBuilder
    private var withdrawalHistoryRefreshButton: some View {
        Button {
            guard let ownerID else { return }
            Task { await loadHistory(ownerID: ownerID) }
        } label: {
            HStack(spacing: 6) {
                if loadingHistory { ProgressView().controlSize(.mini) }
                Text(loadingHistory ? "Refreshing…" : "Refresh")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(CosignTheme.purple)
            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 40)
        }
        .disabled(loadingHistory || isWorking || ownerID == nil)
        .accessibilityIdentifier("creator.wallet.withdrawal-history.refresh")
        .accessibilityHint("Checks for saved requests and the latest Stripe payout status.")
    }

    @ViewBuilder
    private var withdrawalHistory: some View {
        Divider().overlay(isDark ? Color.white.opacity(0.1) : CosignTheme.softBorder)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text("Withdrawal history")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                withdrawalHistoryRefreshButton
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text("Withdrawal history")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Spacer(minLength: 8)
                withdrawalHistoryRefreshButton
            }
        }
        if loadingHistory && records.isEmpty {
            ProgressView("Loading withdrawal history…")
                .font(.footnote)
                .tint(accent)
        } else if historyFailed && records.isEmpty {
            Button("Try loading withdrawal history again") {
                guard let ownerID else { return }
                Task { await loadHistory(ownerID: ownerID) }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(CosignTheme.purple)
            .frame(minHeight: 44, alignment: .leading)
        } else if records.isEmpty {
            Text("No withdrawal requests yet.")
                .font(.footnote)
                .foregroundStyle(muted)
        } else {
            if historyFailed {
                Text("Couldn’t refresh history. Showing the last confirmed records.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.wallet.withdrawal-history.stale")
            }
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 5) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(withdrawalTitle(record))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(money(record.amount_minor, record.currency_code))
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            Text(withdrawalTitle(record))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(ink)
                            Spacer(minLength: 8)
                            Text(money(record.amount_minor, record.currency_code))
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(ink)
                        }
                    }
                    Text(DealPaymentTimestamp.date(from: record.requested_at)?.formatted(date: .abbreviated, time: .shortened) ?? "Date unavailable")
                        .font(.caption)
                        .foregroundStyle(muted)
                    if record.needsLivePayoutReview {
                        Text(withdrawalStatusCopy(record))
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if record.effectivePayoutState == "failed" && withdrawalMode == .test {
                        Text(record.provider_error_code == "payout_destination_needs_update"
                             ? "Update your payout details in Stripe, then retry."
                             : "The payout needs another attempt. Your balance remains reserved.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(isWorking ? "Checking…" : "Retry payout") {
                            guard let ownerID else { return }
                            Task { await processPayout(record, retryFailed: true, ownerID: ownerID) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 40, alignment: .leading)
                        .contentShape(Rectangle())
                        .disabled(isWorking)
                        .accessibilityIdentifier("creator.wallet.withdrawal-history.retry-payout")
                    } else if record.effectivePayoutState == "processing" && withdrawalMode == .test {
                        Text("Your balance remains reserved while Stripe prepares the payout.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(isWorking ? "Checking…" : "Check payout status") {
                            guard let ownerID else { return }
                            Task { await processPayout(record, retryFailed: false, ownerID: ownerID) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 40, alignment: .leading)
                        .contentShape(Rectangle())
                        .disabled(isWorking)
                        .accessibilityIdentifier("creator.wallet.withdrawal-history.check-status")
                    } else if record.effectivePayoutState == "pending" {
                        Text("Stripe accepted the payout and is processing it. Your balance stays reserved until confirmation.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if withdrawalMode == .live && record.effectivePayoutState == "not_started"
                                && record.status == "requested" {
                        Text("This withdrawal is queued. Your balance stays reserved until the request is canceled or paid.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        cancelWithdrawalButton(for: record)
                    } else if withdrawalMode == .test && record.effectivePayoutState == "not_started"
                                && record.status == "requested" {
                        Text("The request is saved, but the Stripe Test payout hasn’t started.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 2) {
                                startTestPayoutButton(for: record)
                                cancelWithdrawalButton(for: record)
                            }
                        } else {
                            HStack(spacing: 12) {
                                startTestPayoutButton(for: record)
                                cancelWithdrawalButton(for: record)
                            }
                        }
                    }
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("creator.wallet.withdrawal-history-row.\(record.withdrawal_id.uuidString)")
            }
        }
    }

    private func startTestPayoutButton(for record: CreatorWalletWithdrawalRecord) -> some View {
        Button(isWorking ? "Starting…" : "Start test payout") {
            guard let ownerID else { return }
            Task { await processPayout(record, retryFailed: false, ownerID: ownerID) }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(CosignTheme.purple)
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 40, alignment: .leading)
        .disabled(isWorking)
        .accessibilityIdentifier("creator.wallet.withdrawal-history.start-test-payout")
    }

    private func cancelWithdrawalButton(for record: CreatorWalletWithdrawalRecord) -> some View {
        Button("Cancel request") {
            requestToCancel = record
            confirmingCancellation = true
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(CosignTheme.purple)
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 40, alignment: .leading)
        .disabled(isWorking)
    }

    @MainActor
    private func prepareQuote(ownerID: UUID) async {
        guard recoveryLoaded, testBalanceReady, pendingAttempt == nil, !isWorking,
              isCurrentOwnerRequest(ownerID, generation: ownerRequestGeneration) else { return }
        let requestGeneration = ownerRequestGeneration
        guard let amountMinor = minorUnits(from: amountText, currency: currencyCode) else {
            errorMessage = "Enter a valid amount in \(currencyCode)."
            return
        }
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer {
            if isCurrentOwnerRequest(ownerID, generation: requestGeneration) {
                isWorking = false
            }
        }
        do {
            let result = try await CreatorWalletWithdrawalService.quote(
                amountMinor: amountMinor,
                currencyCode: currencyCode,
                expectedOwnerID: ownerID
            )
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration), testBalanceReady else { return }
            let available = PaymentLifecycle.WalletSnapshot(
                walletID: result.wallet_id.uuidString,
                version: Int(result.wallet_version),
                availableBalance: .init(amountMinor: result.available_balance_minor, currencyCode: result.currency_code)
            )
            let minimum = PaymentLifecycle.Money(
                amountMinor: result.minimum_amount_minor,
                currencyCode: result.currency_code
            )
            let amount = PaymentLifecycle.Money(amountMinor: amountMinor, currencyCode: currencyCode)
            let context = PaymentLifecycle.CommandContext(
                expectedVersion: Int(result.wallet_version),
                requestID: UUID().uuidString
            )
            switch PaymentLifecycle.prepareWalletWithdrawal(
                wallet: available,
                amount: amount,
                quote: result.lifecycleQuote,
                minimumWithdrawal: minimum,
                providerConfigured: true,
                context: context
            ) {
            case .prepared:
                quote = result
            case .rejected:
                throw CreatorWalletWithdrawalError.invalidResponse
            }
        } catch {
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            quote = nil
            errorMessage = safeFailureCopy(error, duringRequest: false)
        }
    }

    @MainActor
    private func restoreAttempt(ownerID: UUID) async {
        let generation = ownerRequestGeneration
        guard let mode = withdrawalMode, !isWorking,
              isCurrentOwnerRequest(ownerID, generation: generation) else { return }
        do {
            pendingAttempt = try CreatorWalletWithdrawalAttemptStore.load(ownerID: ownerID, mode: mode)
            recoveryOwnerID = ownerID
            if let pendingAttempt { await checkSavedRequest(pendingAttempt) }
        } catch {
            recoveryOwnerID = nil
            errorMessage = "Wallet couldn’t load the saved request. Check again before starting a withdrawal."
        }
    }

    @MainActor
    private func checkSavedRequest(_ attempt: CreatorWalletWithdrawalAttempt) async {
        let generation = ownerRequestGeneration
        guard !isWorking, pendingAttempt == attempt,
              isCurrentOwnerRequest(attempt.ownerID, generation: generation) else { return }
        isWorking = true
        defer {
            if isCurrentOwnerRequest(attempt.ownerID, generation: generation) {
                isWorking = false
            }
        }
        await reconcileSavedRequest(attempt, generation: generation)
    }

    @MainActor
    private func reconcileSavedRequest(_ attempt: CreatorWalletWithdrawalAttempt, generation: Int) async {
        mayRetryAttempt = false
        errorMessage = nil
        statusMessage = nil
        do {
            let record = try await CreatorWalletWithdrawalService.receipt(for: attempt)
            guard isCurrentOwnerRequest(attempt.ownerID, generation: generation),
                  pendingAttempt == attempt else { return }
            if let record {
                _ = finishSavedRequest(attempt, record: record)
                if withdrawalMode == .test { await loadHistory(ownerID: attempt.ownerID) }
            } else {
                mayRetryAttempt = true
                errorMessage = "Cosign couldn’t find a receipt. You can retry the same confirmed request."
            }
        } catch {
            guard isCurrentOwnerRequest(attempt.ownerID, generation: generation),
                  pendingAttempt == attempt else { return }
            errorMessage = "Cosign couldn’t check the saved withdrawal. Check its status again."
        }
    }

    @MainActor
    private func submitRequest() async {
        guard let ownerID, recoveryLoaded, !isWorking,
              isCurrentOwnerRequest(ownerID, generation: ownerRequestGeneration) else { return }
        let requestGeneration = ownerRequestGeneration
        let attempt: CreatorWalletWithdrawalAttempt
        let retrying = pendingAttempt != nil
        if let pendingAttempt {
            guard mayRetryAttempt, pendingAttempt.ownerID == ownerID else { return }
            attempt = pendingAttempt
        } else {
            guard testBalanceReady, let quote else { return }
            attempt = CreatorWalletWithdrawalAttemptStore.makeAttempt(ownerID: ownerID, quote: quote)
            do {
                try CreatorWalletWithdrawalAttemptStore.save(attempt)
            } catch {
                errorMessage = "Wallet couldn’t save this request securely. Reload the saved request before trying again."
                recoveryOwnerID = nil
                return
            }
            pendingAttempt = attempt
        }
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        mayRetryAttempt = false
        defer {
            if isCurrentOwnerRequest(ownerID, generation: requestGeneration) {
                isWorking = false
            }
        }
        do {
            let record = try await CreatorWalletWithdrawalService.request(attempt)
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration),
                  pendingAttempt == attempt else { return }
            let cleanedUp = finishSavedRequest(attempt, record: record)
            if withdrawalMode == .test, cleanedUp, !retrying, record.effectivePayoutState == "not_started" {
                await processPayout(record, retryFailed: false, ownerID: ownerID)
            } else {
                await loadHistory(ownerID: ownerID)
            }
        } catch {
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration),
                  pendingAttempt == attempt else { return }
            if isFinalReservationRejection(error) {
                do {
                    try CreatorWalletWithdrawalAttemptStore.clear(attempt)
                    pendingAttempt = nil
                    quote = nil
                    errorMessage = paymentDisputeHoldMessage(error)
                        ?? "That quote is no longer available. Check withdrawal history before requesting a new quote."
                } catch {
                    errorMessage = "Wallet couldn’t clear the saved request. Check its status again."
                }
                return
            }
            await reconcileSavedRequest(attempt, generation: requestGeneration)
        }
    }

    @MainActor
    private func finishSavedRequest(
        _ attempt: CreatorWalletWithdrawalAttempt, record: CreatorWalletWithdrawalRecord
    ) -> Bool {
        statusMessage = "\(money(record.amount_minor, record.currency_code)) · \(withdrawalStatusCopy(record))"
        do {
            try CreatorWalletWithdrawalAttemptStore.clear(attempt)
            pendingAttempt = nil
            quote = nil
            amountText = ""
            return true
        } catch {
            errorMessage = "Wallet confirmed the request. Check its status again to clear the saved copy."
            return false
        }
    }

    private func isFinalReservationRejection(_ error: Error) -> Bool {
        guard let error = error as? PostgrestError else { return false }
        // The server checks the exact request under its lock before rejecting its quote.
        return switch (error.code, error.message) {
        case ("22023", "withdrawal_quote_unavailable"), ("22023", "withdrawal_quote_expired"),
             ("23505", "withdrawal_quote_already_used"), ("40001", "withdrawal_quote_stale"),
             ("22023", "withdrawal_exceeds_available_balance"), ("55000", "wallet_live_dispute_hold"):
            true
        default: false
        }
    }

    @MainActor
    private func cancelRequest(_ record: CreatorWalletWithdrawalRecord, ownerID: UUID) async {
        guard isCurrentOwnerRequest(ownerID, generation: ownerRequestGeneration) else { return }
        let requestGeneration = ownerRequestGeneration
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer {
            if isCurrentOwnerRequest(ownerID, generation: requestGeneration) {
                isWorking = false
            }
        }
        do {
            _ = try await CreatorWalletWithdrawalService.cancel(
                requestID: record.request_id,
                expectedOwnerID: ownerID
            )
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            statusMessage = "Request canceled. Its reserved amount is available again."
            await loadHistory(ownerID: ownerID)
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
        } catch {
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            errorMessage = safeFailureCopy(error, duringRequest: true)
        }
    }

    @MainActor
    private func processPayout(
        _ record: CreatorWalletWithdrawalRecord,
        retryFailed: Bool,
        ownerID: UUID
    ) async {
        guard withdrawalMode == .test, record.providerMode == .test,
              isCurrentOwnerRequest(ownerID, generation: ownerRequestGeneration) else { return }
        let requestGeneration = ownerRequestGeneration
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer {
            if isCurrentOwnerRequest(ownerID, generation: requestGeneration) {
                isWorking = false
            }
        }
        do {
            let result = try await CreatorWalletWithdrawalService.process(
                requestID: record.request_id,
                retryFailed: retryFailed,
                expectedOwnerID: ownerID
            )
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            statusMessage = payoutStatusCopy(result.payout_state)
            await loadHistory(ownerID: ownerID)
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
        } catch {
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            await loadHistory(ownerID: ownerID)
            guard isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            if let latest = records.first(where: { $0.request_id == record.request_id }) {
                statusMessage = withdrawalStatusCopy(latest)
            } else {
                errorMessage = "Cosign couldn’t confirm the payout status. The reserved amount remains in withdrawal history."
            }
        }
    }

    private func withdrawalTitle(_ record: CreatorWalletWithdrawalRecord) -> String {
        if record.needsLivePayoutReview { return "Payout needs review" }
        if record.isHeldForPaymentDispute { return "Withdrawal paused" }
        return switch record.effectivePayoutState {
        case "processing": "Payout processing"
        case "pending": "Payout pending with Stripe"
        case "failed": "Payout needs attention"
        case "paid": "Payout confirmed"
        case "cancelled": "Request canceled"
        default: record.providerMode == .live ? "Withdrawal queued" : "Request on file"
        }
    }

    private func withdrawalStatusCopy(_ record: CreatorWalletWithdrawalRecord) -> String {
        if record.needsLivePayoutReview {
            return record.status == "paid"
                ? "Stripe reported a change after confirming this payout. Contact support for an update."
                : "Your balance remains reserved. Contact support for an update."
        }
        if record.isHeldForPaymentDispute {
            return "A payment dispute paused this withdrawal. Your balance remains reserved."
        }
        return switch record.effectivePayoutState {
        case "processing": "Payout processing. Your balance remains reserved while Stripe prepares it."
        case "pending": "Stripe accepted the payout. Waiting for its final confirmation."
        case "failed": record.providerMode == .live
            ? "Payout needs attention. Your balance remains reserved."
            : "Payout needs attention. Your balance remains reserved; update Stripe details or retry."
        case "paid": "Stripe confirmed the payout."
        case "cancelled": "Request canceled. Its reserved amount is available again."
        default: record.providerMode == .live
            ? "Withdrawal queued. The requested amount is reserved in your wallet."
            : "Withdrawal request saved. Payout processing has not started yet."
        }
    }

    private func payoutStatusCopy(_ payoutState: String) -> String {
        switch payoutState {
        case "processing": "Payout processing. Your balance remains reserved while Stripe prepares it."
        case "pending": "Stripe accepted the payout. Waiting for its final confirmation."
        case "failed": "Payout needs attention. Your balance remains reserved; update Stripe details or retry."
        case "paid": "Stripe confirmed the payout."
        default: "Withdrawal request saved. Refresh withdrawal history for its status."
        }
    }

    @MainActor
    private func loadHistory(ownerID: UUID) async {
        let requestGeneration = ownerRequestGeneration
        guard !Task.isCancelled, isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
        let request = UUID()
        historyRequest = request
        historyFailed = false
        testBalanceRequest = nil
        defer {
            if historyRequest == request {
                historyRequest = nil
            }
        }
        do {
            let currentRecords = try await CreatorWalletWithdrawalService.load(expectedOwnerID: ownerID)
            guard !Task.isCancelled, historyRequest == request,
                  isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            records = currentRecords
        } catch {
            guard !Task.isCancelled, historyRequest == request,
                  isCurrentOwnerRequest(ownerID, generation: requestGeneration) else { return }
            historyFailed = true
        }
        await loadTestBalances(ownerID: ownerID)
    }

    @MainActor
    private func loadTestBalances(ownerID: UUID) async {
        let generation = ownerRequestGeneration
        guard withdrawalMode == .test, let testSession, testSession.ownerID == ownerID,
              isCurrentOwnerRequest(ownerID, generation: generation), !Task.isCancelled else { return }
        let request = UUID()
        testBalanceRequest = request
        testBalanceFailed = false
        do {
            let balances = try await CreatorWalletWithdrawalService.loadTestBalances(expectedSession: testSession)
            guard testBalanceRequest == request,
                  isCurrentOwnerRequest(ownerID, generation: generation), !Task.isCancelled else { return }
            testBalances = balances
            testBalanceRequest = nil
        } catch {
            guard testBalanceRequest == request,
                  isCurrentOwnerRequest(ownerID, generation: generation) else { return }
            testBalances = nil
            testBalanceFailed = !Task.isCancelled
            testBalanceRequest = nil
        }
    }

    private func isCurrentOwnerRequest(_ expectedOwnerID: UUID, generation: Int) -> Bool {
        guard self.ownerID == expectedOwnerID, ownerRequestGeneration == generation,
              let session = try? CosignBackend.client.auth.currentSession,
              session.user.id == expectedOwnerID else { return false }
        guard withdrawalMode == .test else { return true }
        return testSession == EmailRecoverySessionPolicy.identity(ownerID: session.user.id, accessToken: session.accessToken)
    }

    private func safeFailureCopy(_ error: Error, duringRequest: Bool) -> String {
        if let message = paymentDisputeHoldMessage(error) { return message }
        if let error = error as? CreatorWalletWithdrawalError {
            return error.localizedDescription
        }
        return duringRequest
            ? "Cosign couldn’t confirm whether the request was saved. Refresh withdrawal history before trying again."
            : "Cosign couldn’t prepare a verified quote. Check payout setup and try again; no request was made."
    }

    private func paymentDisputeHoldMessage(_ error: Error) -> String? {
        guard let error = error as? PostgrestError, error.code == "55000",
              error.message == "wallet_live_dispute_hold" else { return nil }
        return "A payment dispute has paused withdrawals in this currency."
    }

    private func minorUnits(from rawValue: String, currency: String) -> Int64? {
        let text = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = max(0, min(3, formatter.maximumFractionDigits))
        let separator = formatter.decimalSeparator ?? "."
        let parts = text.components(separatedBy: separator)
        guard parts.count <= 2,
              let wholeText = parts.first,
              !wholeText.isEmpty,
              wholeText.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let fractionText = parts.count == 2 ? parts[1] : ""
        guard fractionText.utf8.allSatisfy({ (48...57).contains($0) }),
              fractionText.count <= digits else { return nil }
        guard let whole = Int64(wholeText) else { return nil }
        let scale = Int64(pow(10.0, Double(digits)))
        let (scaledWhole, wholeOverflow) = whole.multipliedReportingOverflow(by: scale)
        guard !wholeOverflow else { return nil }
        let paddedFraction = fractionText + String(repeating: "0", count: digits - fractionText.count)
        let fraction = Int64(paddedFraction.isEmpty ? "0" : paddedFraction) ?? 0
        let (minor, fractionOverflow) = scaledWhole.addingReportingOverflow(fraction)
        guard !fractionOverflow,
              minor > 0,
              minor <= PaymentLifecycle.maximumSafeMinorUnits else { return nil }
        return minor
    }

    private func money(_ minor: Int64, _ currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let value = NSDecimalNumber(value: minor)
            .multiplying(byPowerOf10: Int16(-formatter.maximumFractionDigits))
        return formatter.string(from: value) ?? "\(currency) \(value.stringValue)"
    }
}

struct CreatorWalletNotificationDestination: View {
    let ownerID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CreatorWalletView(
            appearance: .system,
            boardReady: false,
            communityReady: false,
            dealsReady: false,
            onOpenDesk: { dismiss() },
            onOpenBoard: { dismiss() },
            onOpenCommunity: { dismiss() },
            onOpenDeals: { dismiss() },
            onOpenTraining: { dismiss() },
            onOpenOffice: { dismiss() },
            expectedOwnerID: ownerID
        )
        .navigationTitle("Wallet")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.cosignWorkspaceHeaderIsPresented, false)
    }
}

private struct CreatorWalletView: View {
    private struct PaymentRecord: Identifiable {
        let deal: CreatorDealCard
        let payment: DealPaymentPreflight

        var id: UUID { deal.deal_id }

        var amount: String {
            payment.amount_minor.map(formattedAmount) ?? "Amount unavailable"
        }

        private func formattedAmount(_ amountMinor: Int64) -> String {
            guard let currencyCode = payment.currency_code else { return "Amount unavailable" }
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = currencyCode
            let value = NSDecimalNumber(value: amountMinor)
                .multiplying(byPowerOf10: Int16(-formatter.maximumFractionDigits))
            return formatter.string(from: value) ?? "\(currencyCode) \(value.stringValue)"
        }

        var title: String {
            let campaignTitle = deal.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return campaignTitle.isEmpty ? deal.brand_display_name : campaignTitle
        }

        var statusTitle: String {
            if let title = payment.testReceiptStatusTitle { return title }
            return switch payment.funding_status {
            case .notReceived:
                switch payment.submission_status {
                case .some(.brandReportedSent): "Historical report · unverified"
                case .some(.brandReportedCancelled): "Historical report withdrawn"
                case .some(.notReported), nil: "Cosign checkout pending"
                }
            case .received: "Received"
            case .cleared: "Cleared"
            case .returned: "Returned"
            case nil: "Status unavailable"
            }
        }

        var detail: String {
            if let adjustment = payment.test_adjustment {
                return "Stripe Test recorded a \(formattedAmount(adjustment.amount_minor)) adjustment to this simulated payment."
            }
            if payment.test_receipt_verified == true {
                return "The receipt is recorded in Stripe Test and uses simulated funds."
            }
            return switch payment.funding_status {
            case .notReceived:
                switch payment.submission_status {
                case .some(.brandReportedSent): "Historical Brand transfer report. Receipt isn’t confirmed."
                case .some(.brandReportedCancelled): "Historical transfer report withdrawn. Receipt isn’t confirmed."
                case .some(.notReported), nil: "No Cosign payment receipt is recorded."
                }
            case .received: "Receipt is recorded; clearance hasn’t been recorded."
            case .cleared: "The payment record is marked as cleared."
            case .returned: "The payment record is marked as returned to the Brand."
            case nil: "The payment status couldn’t be confirmed."
            }
        }

        var statusDate: String? {
            guard let rawValue = payment.test_adjustment?.occurred_at ?? payment.status_at,
                  let date = DealPaymentTimestamp.date(from: rawValue) else { return nil }
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: date)
        }

        var accessibilityDetail: String {
            guard let statusDate else { return detail }
            return "\(detail) Updated \(statusDate)."
        }

        var statusColor: Color {
            switch payment.funding_status {
            case .notReceived: .orange
            case .received: CosignTheme.purple
            case .cleared: .green
            case .returned: .red
            case nil: .secondary
            }
        }
    }

    let appearance: CosignAppearance
    let boardReady: Bool
    let communityReady: Bool
    let dealsReady: Bool
    let onOpenDesk: () -> Void
    let onOpenBoard: () -> Void
    let onOpenCommunity: () -> Void
    let onOpenDeals: () -> Void
    let onOpenTraining: () -> Void
    let onOpenOffice: () -> Void
    var expectedOwnerID: UUID? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @State private var records: [PaymentRecord] = []
    @State private var ledgerSnapshot: CreatorWalletLedgerSnapshot?
    @State private var ledgerOverview: [CreatorWalletOverview]?
    @State private var ledgerLoading = true
    @State private var ledgerFailed = false
    @State private var nextCursor: CreatorDealCursor?
    @State private var loading = true
    @State private var loadingMore = false
    @State private var failed = false
    @State private var hasStartedLoad = false
    @State private var sessionUnavailable = false
    @State private var generation = 0
    @State private var listOwnerID: UUID?
    @State private var testWithdrawalSession: EmailRecoverySessionPolicy.Identity?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var walletOwnerMatches: Bool {
        guard let listOwnerID else { return false }
        let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
        return CreatorWalletRequestContext.scopedOwner(
            activeOwnerID: activeOwnerID, expectedOwnerID: expectedOwnerID
        ) == listOwnerID
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button(action: onOpenOffice) {
                        Label("Back to Office", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(CosignTheme.purple)

                    VStack(alignment: .leading, spacing: 5) {
                        if !workspaceHeaderIsPresented {
                            CosignWorkspacePageHeading(
                                title: "Wallet",
                                detail: "Balance and contract payment records",
                                isDark: dark
                            )
                        } else {
                            Text("Balance and contract payment records")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                        }
                    }

                    walletLedgerSection
                    if walletOwnerMatches, ledgerOverview != nil, let listOwnerID {
                        CreatorWalletHistorySection(ownerID: listOwnerID, refreshGeneration: generation,
                                                    dealsReady: dealsReady, dark: dark)
                            .id(listOwnerID)
                    }
                    if expectedOwnerID == nil {
                        CreatorStripePayoutSetupView()
                        CreatorWalletWithdrawalSection(
                            ownerID: walletOwnerMatches ? listOwnerID : nil,
                            balances: walletOwnerMatches && CreatorWalletWithdrawalBuildGate.mode() != .test
                                ? (ledgerOverview?.map(\.recordedBalance) ?? ledgerSnapshot?.balances ?? [])
                                : [],
                            testSession: testWithdrawalSession,
                            refreshGeneration: generation
                        )
                        .id(testWithdrawalSession)
                    }

                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            switch CreatorWalletWithdrawalBuildGate.mode() {
                            case .live:
                                Text("About your wallet balance")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                Text("Your recorded balance includes entries that may still be waiting for clearance. A withdrawal quote shows the amount available to request. Confirming it reserves the amount and queues the withdrawal.")
                                    .font(.subheadline).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            case .test:
                                Text("Test payments and withdrawals")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                Text("Stripe Test payments and payouts use a separate, simulated balance. Open a deal to review its payment records.")
                                    .font(.subheadline).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            case nil:
                                Text("Payment tracking only")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                Text("This page shows recorded balance entries and signed payment obligations. A recorded balance does not mean funds are ready to withdraw; campaign payments and withdrawals are not live yet.")
                                    .font(.subheadline).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Staging payout setup does not enable withdrawals. Cosign is not sending payouts yet.")
                                    .font(.footnote.weight(.medium)).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(dark ? CosignTheme.darkSoftSurface.opacity(0.76) : CosignTheme.softSurface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                        dark ? Color.white.opacity(0.12) : CosignTheme.softBorder, lineWidth: 1
                    ))
                    .accessibilityElement(children: .combine)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Payment activity")
                            .font(.title3.weight(.bold)).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)

                        if sessionUnavailable || (listOwnerID != nil && !walletOwnerMatches) {
                            Text("Sign in to view payment records.")
                                .font(.subheadline).foregroundStyle(muted)
                                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                        } else if loading && records.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("Loading payment records…").font(.subheadline).foregroundStyle(muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                        } else if failed && records.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Payment records couldn’t load.")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                Button("Try again") { Task { await loadPage(reset: true) } }
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                                    .frame(minHeight: 44, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else if records.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(nextCursor == nil ? "No payment records yet." : "No recent payment records.")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                Text(nextCursor == nil
                                     ? "A signed contract payment appears here after the Brand records the obligation."
                                     : "Check older deals for recorded payment obligations.")
                                    .font(.footnote).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                if nextCursor != nil { loadEarlierButton }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(records) { record in
                                    if dealsReady {
                                        NavigationLink {
                                            CreatorDealWorkspaceView(
                                                dealID: record.deal.deal_id,
                                                expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(
                                                    campaignID: record.deal.campaign_id,
                                                    campaignVersion: record.deal.campaign_version,
                                                    campaignType: record.deal.campaign_type.rawValue,
                                                    title: record.deal.title,
                                                    dealOrigin: record.deal.deal_origin.rawValue,
                                                    acceptedAt: record.deal.accepted_at,
                                                    brandProfileID: record.deal.brand_profile_id,
                                                    brandHandle: record.deal.brand_handle,
                                                    brandDisplayName: record.deal.brand_display_name
                                                )
                                            )
                                                .preferredColorScheme(colorScheme(for: appearance))
                                                .onDisappear {
                                                    Task { await loadPage(reset: true) }
                                                }
                                        } label: {
                                            paymentRow(record)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityHint("Opens the deal workspace and its payment history.")
                                    } else {
                                        paymentRow(record)
                                    }
                                    if record.id != records.last?.id {
                                        Divider().overlay(dark ? Color.white.opacity(0.1) : CosignTheme.softBorder)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                                dark ? Color.white.opacity(0.12) : CosignTheme.softBorder, lineWidth: 1
                            ))
                            if failed {
                                Text("Older payment records couldn’t load.")
                                    .font(.footnote).foregroundStyle(muted)
                            }
                            if nextCursor != nil { loadEarlierButton }
                        }
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await loadPage(reset: true) }
        .task { await watchAuthChanges() }
        .refreshable { await loadPage(reset: true) }
    }

    private var loadEarlierButton: some View {
        Button {
            Task { await loadPage(reset: false) }
        } label: {
            HStack(spacing: 8) {
                if loadingMore { ProgressView().controlSize(.small) }
                Text(loadingMore ? "Loading older deals…" : (failed ? "Try loading earlier records" : "Load earlier records"))
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(CosignTheme.purple)
            .frame(minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.plain)
        .disabled(loadingMore)
        .accessibilityHint("Loads payment obligations from older Creator deals.")
    }

    private var walletLedgerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recorded balance")
                .font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if sessionUnavailable {
                Text("Sign in to view your wallet balance.")
                    .font(.subheadline).foregroundStyle(muted)
            } else if !walletOwnerMatches || (ledgerLoading && ledgerSnapshot == nil && ledgerOverview == nil) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Loading balance entries…").font(.subheadline).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            } else if ledgerFailed && ledgerSnapshot == nil && ledgerOverview == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your recorded balance couldn’t load.")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Button("Try again") {
                        guard let ownerID = listOwnerID else { return }
                        Task { await loadLedger(ownerID: ownerID, request: generation) }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                    .frame(minHeight: 44, alignment: .leading)
                    .disabled(ledgerLoading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let ledgerOverview {
                if ledgerOverview.isEmpty {
                    Text("No balance entries yet.")
                        .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                }
                ForEach(ledgerOverview) { summary in
                    walletCurrencySummary(summary)
                    if summary.id != ledgerOverview.last?.id {
                        Divider().overlay(dark ? Color.white.opacity(0.1) : CosignTheme.softBorder)
                    }
                }
                if ledgerFailed {
                    Button("Try refreshing the balance") {
                        guard let ownerID = listOwnerID else { return }
                        Task { await loadLedger(ownerID: ownerID, request: generation) }
                    }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    .disabled(ledgerLoading)
                }
            } else if let ledgerSnapshot {
                if let lifetimeEarnings = ledgerSnapshot.lifetime_campaign_earnings {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lifetime earned")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        if lifetimeEarnings.isEmpty {
                            Text("Campaign payments will appear here after they reach your Cosign Wallet.")
                                .font(.footnote).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ForEach(lifetimeEarnings) { earning in
                                Group {
                                    if dynamicTypeSize.isAccessibilitySize {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(earning.currency_code)
                                                .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                            Text(walletMoney(earning.amount_minor, earning.currency_code))
                                                .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                                                .foregroundStyle(ink)
                                        }
                                    } else {
                                        HStack {
                                            Text(earning.currency_code)
                                                .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                            Spacer()
                                            Text(walletMoney(earning.amount_minor, earning.currency_code))
                                                .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                                                .foregroundStyle(ink)
                                        }
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("Lifetime campaign earnings \(walletMoney(earning.amount_minor, earning.currency_code))")
                            }
                        }
                    }
                }
                if ledgerSnapshot.balances.isEmpty {
                    Text("No balance entries yet.")
                        .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                } else {
                    VStack(spacing: 8) {
                        ForEach(ledgerSnapshot.balances) { balance in
                            Group {
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(balance.currency_code)
                                            .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                        Text(walletMoney(balance.balance_minor, balance.currency_code))
                                            .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                                            .foregroundStyle(ink)
                                    }
                                } else {
                                    HStack {
                                        Text(balance.currency_code)
                                            .font(.subheadline.weight(.medium)).foregroundStyle(muted)
                                        Spacer()
                                        Text(walletMoney(balance.balance_minor, balance.currency_code))
                                            .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                                            .foregroundStyle(ink)
                                    }
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Recorded balance \(walletMoney(balance.balance_minor, balance.currency_code))")
                        }
                    }
                }
                if !ledgerSnapshot.entries.isEmpty {
                    Divider().overlay(dark ? Color.white.opacity(0.1) : CosignTheme.softBorder)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent balance activity")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        ForEach(Array(ledgerSnapshot.entries.prefix(8))) { entry in
                            Group {
                                if dynamicTypeSize.isAccessibilitySize {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.title).font(.footnote.weight(.medium)).foregroundStyle(ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let date = DealPaymentTimestamp.date(from: entry.created_at) {
                                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                                .font(.caption).foregroundStyle(muted)
                                        }
                                        Text(walletMoney(entry.amount_minor, entry.currency_code))
                                            .font(.footnote.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(entry.amount_minor < 0 ? Color.red : ink)
                                    }
                                } else {
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.title).font(.footnote.weight(.medium)).foregroundStyle(ink)
                                            if let date = DealPaymentTimestamp.date(from: entry.created_at) {
                                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                                    .font(.caption).foregroundStyle(muted)
                                            }
                                        }
                                        Spacer(minLength: 6)
                                        Text(walletMoney(entry.amount_minor, entry.currency_code))
                                            .font(.footnote.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(entry.amount_minor < 0 ? Color.red : ink)
                                    }
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            Text("This ledger is not a withdrawal balance. Payout setup must be complete before Cosign can send money.")
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.76) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityIdentifier("creator.wallet.recorded-balance")
    }

    private func walletCurrencySummary(_ row: CreatorWalletOverview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.currency_code).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            walletTotal("Balance", row.balance_minor, currency: row.currency_code)
            if row.reserved_minor > 0 {
                walletTotal("Reserved", row.reserved_minor, currency: row.currency_code)
                walletTotal("Unreserved balance", row.available_minor, currency: row.currency_code)
            }
            if row.awaiting_funding_minor > 0 {
                walletTotal("Awaiting Brand payment", row.awaiting_funding_minor, currency: row.currency_code)
            }
            if row.clearing_minor > 0 {
                walletTotal("Clearing", row.clearing_minor, currency: row.currency_code)
            }
            walletTotal("Lifetime campaign earnings", row.lifetime_campaign_minor, currency: row.currency_code)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("creator.wallet.currency.\(row.currency_code)")
    }

    private func walletTotal(_ title: String, _ amount: Int64, currency: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.footnote).foregroundStyle(muted).fixedSize()
                Spacer(minLength: 4)
                Text(walletMoney(amount, currency)).font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ink).fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                Text(walletMoney(amount, currency)).font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func walletMoney(_ minor: Int64, _ currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let fractionDigits = formatter.maximumFractionDigits
        let value = NSDecimalNumber(value: minor).multiplying(byPowerOf10: Int16(-fractionDigits))
        return formatter.string(from: value) ?? "\(currency) \(value.stringValue)"
    }

    private func paymentRow(_ record: PaymentRecord) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.amount)
                        .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(record.statusTitle)
                        .font(.caption.weight(.semibold)).foregroundStyle(record.statusColor)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(record.amount)
                            .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 4)
                        Text(record.statusTitle)
                            .font(.caption.weight(.semibold)).foregroundStyle(record.statusColor)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.amount)
                            .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(record.statusTitle)
                            .font(.caption.weight(.semibold)).foregroundStyle(record.statusColor)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(record.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(record.deal.brand_display_name)
                .font(.footnote).foregroundStyle(muted)
            Text(record.detail)
                .font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if let statusDate = record.statusDate {
                Text("Updated \(statusDate)")
                    .font(.caption).foregroundStyle(muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(record.title), \(record.amount), \(record.statusTitle). \(record.accessibilityDetail)")
    }

    @MainActor
    private func loadPage(reset: Bool) async {
        let request: Int
        if reset {
            guard !loadingMore && (!loading || !hasStartedLoad) else { return }
            generation += 1
            request = generation
            loading = true
            hasStartedLoad = true
            failed = false
            records = []
            nextCursor = nil
            sessionUnavailable = false
        } else {
            guard !loading && !loadingMore else { return }
            guard nextCursor != nil else { return }
            request = generation
            loadingMore = true
            failed = false
        }

        do {
            let activeOwnerID = try await CosignBackend.client.auth.session.user.id
            guard request == generation else { return }
            guard let ownerID = CreatorWalletRequestContext.scopedOwner(
                activeOwnerID: activeOwnerID, expectedOwnerID: expectedOwnerID
            ) else {
                resetForAuthChange(activeOwnerID: nil)
                return
            }
            if listOwnerID != ownerID {
                records = []
                ledgerSnapshot = nil
                ledgerOverview = nil
                ledgerLoading = true
                ledgerFailed = false
                nextCursor = nil
                listOwnerID = ownerID
            }
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }

            if reset {
                await loadLedger(ownerID: ownerID, request: request)
                guard request == generation else { return }
            }

            let page: CreatorDealPage
            if reset {
                page = try await CreatorDealsService.list(
                    limit: 20,
                    expectedOwnerID: ownerID
                )
            } else {
                guard let nextCursor else { return }
                page = try await CreatorDealsService.list(
                    before: nextCursor,
                    limit: 20,
                    expectedOwnerID: ownerID
                )
            }
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }

            let pageRecords = try await paymentRecords(for: page.deals, ownerID: ownerID, request: request)
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }
            if reset {
                records = pageRecords
            } else {
                let existingIDs = Set(records.map(\.id))
                records.append(contentsOf: pageRecords.filter { !existingIDs.contains($0.id) })
            }
            nextCursor = page.nextCursor
            failed = false
        } catch let error as AuthError where error == .sessionMissing {
            guard request == generation else { return }
            resetForAuthChange(activeOwnerID: nil)
        } catch {
            guard request == generation else { return }
            if let ownerID = listOwnerID {
                guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }
            }
            guard request == generation else { return }
            failed = true
        }
        guard request == generation else { return }
        if reset {
            loading = false
        } else {
            loadingMore = false
        }
    }

    @MainActor
    private func paymentRecords(
        for deals: [CreatorDealCard], ownerID: UUID, request: Int
    ) async throws -> [PaymentRecord] {
        var result: [PaymentRecord] = []
        for deal in deals where Self.checksPayment(deal.deal_stage) {
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else {
                throw DealPaymentsServiceError.mismatchedResult
            }
            let payment = try await DealPaymentsService.preflight(
                dealID: deal.deal_id, expectedOwnerID: ownerID, includingTestReceipt: true
            )
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else {
                throw DealPaymentsServiceError.mismatchedResult
            }
            guard payment.isValid else { throw DealPaymentsServiceError.mismatchedResult }
            guard payment.obligation_id != nil else { continue }
            guard payment.amount_minor != nil,
                  payment.currency_code != nil,
                  payment.funding_status != nil,
                  payment.submission_status != nil else {
                throw DealPaymentsServiceError.mismatchedResult
            }
            result.append(PaymentRecord(deal: deal, payment: payment))
        }
        return result
    }

    @MainActor
    private func isCurrentWalletRequest(ownerID: UUID, request: Int) async -> Bool {
        guard request == generation, listOwnerID == ownerID else { return false }
        let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
        guard let currentOwnerID = CreatorWalletRequestContext.scopedOwner(
            activeOwnerID: activeOwnerID, expectedOwnerID: expectedOwnerID
        ) else {
            guard request == generation else { return false }
            resetForAuthChange(activeOwnerID: nil)
            return false
        }
        guard request == generation else { return false }
        guard CreatorWalletRequestContext.acceptsResponse(
            ownerID: ownerID,
            currentOwnerID: currentOwnerID,
            listOwnerID: listOwnerID,
            requestGeneration: request,
            activeGeneration: generation
        ) else {
            resetForAuthChange(activeOwnerID: currentOwnerID)
            await loadPage(reset: true)
            return false
        }
        return true
    }

    @MainActor
    private func loadLedger(ownerID: UUID, request: Int) async {
        guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }
        ledgerLoading = true
        ledgerFailed = false
        do {
            let overview = try await CreatorWalletLedgerService.overview(expectedOwnerID: ownerID)
            let snapshot: CreatorWalletLedgerSnapshot?
            if overview == nil {
                snapshot = try await CreatorWalletLedgerService.load(expectedOwnerID: ownerID)
            } else {
                snapshot = nil
            }
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }
            ledgerOverview = overview
            ledgerSnapshot = snapshot
            ledgerFailed = false
        } catch {
            guard await isCurrentWalletRequest(ownerID: ownerID, request: request) else { return }
            ledgerFailed = true
        }
        ledgerLoading = false
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { continue }
            if CreatorWalletWithdrawalBuildGate.mode() == .test {
                testWithdrawalSession = session.map {
                    EmailRecoverySessionPolicy.identity(ownerID: $0.user.id, accessToken: $0.accessToken)
                }
            }
            guard event != .initialSession else { continue }
            let activeOwnerID = CreatorWalletRequestContext.scopedOwner(
                activeOwnerID: session?.user.id, expectedOwnerID: expectedOwnerID
            )
            guard CreatorWalletRequestContext.requiresReset(
                activeOwnerID: activeOwnerID,
                loadedOwnerID: listOwnerID
            ) else { continue }
            resetForAuthChange(activeOwnerID: activeOwnerID)
            if activeOwnerID != nil { await loadPage(reset: true) }
        }
    }

    @MainActor
    private func resetForAuthChange(activeOwnerID: UUID?) {
        generation += 1
        records = []
        ledgerSnapshot = nil
        ledgerOverview = nil
        ledgerLoading = activeOwnerID != nil
        ledgerFailed = false
        nextCursor = nil
        listOwnerID = nil
        loading = activeOwnerID != nil
        loadingMore = false
        failed = false
        hasStartedLoad = false
        sessionUnavailable = activeOwnerID == nil
    }

    private static func checksPayment(_ stage: CosignDealStage) -> Bool {
        switch stage {
        case .signedPreStart, .inProgress, .creatorMarkedComplete, .brandDispute,
             .approved, .paymentDue, .paymentInProgress, .completed, .readOnlyArchive:
            true
        case .acceptedOrOutreach, .contractPending:
            false
        }
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3), spacing: 6) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk, accessibilityGrid: true)
                    workspaceNavItem("Board", icon: "rectangle.stack", action: boardReady ? onOpenBoard : nil, accessibilityGrid: true)
                    workspaceNavItem("Community", icon: "person.2", action: communityReady ? onOpenCommunity : nil, accessibilityGrid: true)
                    workspaceNavItem("Deals", icon: "deals", action: dealsReady ? onOpenDeals : nil, accessibilityGrid: true)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining, accessibilityGrid: true)
                    workspaceNavItem("Office", icon: "office", action: onOpenOffice, selected: true, accessibilityGrid: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Creator destinations")
            } else {
                HStack(spacing: 0) {
                    workspaceNavItem("Desk", icon: "desk", action: onOpenDesk)
                    workspaceNavItem("Board", icon: "rectangle.stack", action: boardReady ? onOpenBoard : nil)
                    workspaceNavItem("Community", icon: "person.2", action: communityReady ? onOpenCommunity : nil)
                    workspaceNavItem("Deals", icon: "deals", action: dealsReady ? onOpenDeals : nil)
                    CreatorTrainingLockedNavigationItem(isDark: dark, onSelect: onOpenTraining)
                    workspaceNavItem("Office", icon: "office", action: onOpenOffice, selected: true)
                }
            }
        }
        .cosignRoleDeskFloatingNavigationSurface(isDark: dark)
    }

    @ViewBuilder private func workspaceNavItem(_ title: String, icon: String,
                                                action: (() -> Void)?, selected: Bool = false,
                                                accessibilityGrid: Bool = false) -> some View {
        if let action {
            Button(action: action) {
                navItem(title, icon: icon, selected: selected, accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(CosignNavigationPressStyle())
        } else {
            navItem(title, icon: icon, selected: selected, disabled: !selected, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false, accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: icon, selected: selected, disabled: disabled,
                                     isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct CreatorWalletHistorySection: View {
    let ownerID: UUID
    let refreshGeneration: Int
    let dealsReady: Bool
    let dark: Bool
    var deletionHoldsOnly = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var history: CreatorWalletHistory = .transactions
    @State private var rows: [CreatorWalletActivity] = []
    @State private var cursor: CreatorWalletActivityCursor?
    @State private var loadedScope: Scope?
    @State private var requestID = UUID()
    @State private var loading = true
    @State private var failed = false

    private struct Scope: Equatable {
        let ownerID: UUID
        let history: CreatorWalletHistory
        let refreshGeneration: Int
    }

    private var activeScope: Scope? {
        guard scenePhase == .active,
              (try? CosignBackend.client.auth.currentSession?.user.id) == ownerID else { return nil }
        return Scope(ownerID: ownerID, history: deletionHoldsOnly ? .withdrawals : history,
                     refreshGeneration: refreshGeneration)
    }

    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(deletionHoldsOnly ? "Pending withdrawals" : "Wallet activity")
                .font(.title3.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if !deletionHoldsOnly { historySelector }

            if let activeScope, loadedScope == activeScope {
                ForEach(rows) { row in
                    if let dealID = row.deal_id, dealsReady {
                        NavigationLink {
                            CreatorDealWorkspaceView(dealID: dealID)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                activityRow(row)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the related deal")
                    } else {
                        activityRow(row)
                    }
                    Divider()
                }
                if loading {
                    ProgressView("Loading wallet activity…").font(.subheadline)
                } else if failed {
                    Text(rows.isEmpty ? "Wallet activity couldn’t load." : "Earlier activity couldn’t load.")
                        .font(.subheadline).foregroundStyle(muted)
                    pagingButton("Try again", reset: rows.isEmpty)
                } else if rows.isEmpty {
                    Text(deletionHoldsOnly ? "No pending withdrawals." :
                            (history == .transactions ? "No transactions yet." : "No withdrawals recorded yet."))
                        .font(.subheadline).foregroundStyle(muted)
                } else if cursor != nil {
                    pagingButton("Load older activity", reset: false)
                }
            } else if activeScope != nil {
                ProgressView("Loading wallet activity…").font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.76) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.wallet.activity")
        .task(id: activeScope) {
            guard activeScope != nil else {
                requestID = UUID()
                loadedScope = nil
                rows = []
                cursor = nil
                return
            }
            await load(reset: true)
        }
    }

    private var historySelector: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(CreatorWalletHistory.allCases) { item in
                Button { history = item } label: {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(history == item ? CosignTheme.selectionAccent(isDark: dark) : muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(history == item ? CosignTheme.selectionAccent(isDark: dark).opacity(0.10) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(history == item ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wallet activity type")
    }

    private func pagingButton(_ title: String, reset: Bool) -> some View {
        Button(title) { Task { await load(reset: reset) } }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .frame(minHeight: 44, alignment: .leading)
    }

    private func activityRow(_ row: CreatorWalletActivity) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            if let title = row.campaign_title {
                Text(title).font(.subheadline).foregroundStyle(muted)
            }
            if let payout = row.payout_amount_minor {
                Text("Requested \(amount(row.amount_minor, currency: row.currency_code))")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                let net = amount(payout, currency: row.currency_code)
                Text(row.payout_state == "paid" ? "Net paid \(net)" : "Quoted payout \(net)")
                    .font(.footnote).foregroundStyle(muted)
            } else {
                Text(amount(row.amount_minor, currency: row.currency_code))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            }
            if let date = DealPaymentTimestamp.date(from: row.occurred_at) {
                Text(date, format: .dateTime.month(.abbreviated).day().year())
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("creator.wallet.activity.\(row.id.uuidString)")
    }

    private func amount(_ minor: Int64, currency: String) -> String {
        let formatted = DealPaymentCurrencyPresentation.amount(abs(minor), currencyCode: currency)
        return minor < 0 ? "−\(formatted)" : formatted
    }

    @MainActor
    private func load(reset: Bool) async {
        guard !Task.isCancelled, let scope = activeScope,
              reset || (loadedScope == scope && !loading && cursor != nil) else { return }
        let request = UUID()
        requestID = request
        if reset {
            loadedScope = scope
            rows = []
            cursor = nil
        }
        loading = true
        failed = false
        do {
            let page: CreatorWalletActivityPage
            if deletionHoldsOnly {
                page = try await CreatorWalletLedgerService.deletionWithdrawalHolds(
                    before: cursor, expectedOwnerID: scope.ownerID
                )
            } else {
                page = try await CreatorWalletLedgerService.activity(
                    history: scope.history, before: cursor, expectedOwnerID: scope.ownerID
                )
            }
            guard !Task.isCancelled, request == requestID, activeScope == scope else { return }
            guard Set(rows.map(\.id)).isDisjoint(with: page.rows.map(\.id)) else {
                throw CreatorWalletLedgerServiceError.invalidSnapshot
            }
            rows.append(contentsOf: page.rows)
            cursor = page.cursor
        } catch {
            guard !Task.isCancelled, request == requestID, activeScope == scope else { return }
            failed = true
        }
        loading = false
    }
}

private struct CampaignMixSegment: Identifiable {
    let title: String
    let count: Int
    let color: Color

    var id: String { title }
}

private struct CampaignMixRing: View {
    let segments: [CampaignMixSegment]
    let dark: Bool

    private var total: Int { segments.reduce(0) { $0 + $1.count } }
    private var accessibleSummary: String {
        total == 0 ? "No campaigns" : segments.map { "\($0.title): \($0.count)" }.joined(separator: ", ")
    }

    var body: some View {
        ZStack {
            Circle().stroke(dark ? Color.white.opacity(0.13) : CosignTheme.softBorder, lineWidth: 12)
            if total > 0 {
                ForEach(segments.indices, id: \.self) { index in
                    let segment = segments[index]
                    let preceding = segments.prefix(index).reduce(0) { $0 + $1.count }
                    let start = CGFloat(preceding) / CGFloat(total)
                    let end = CGFloat(preceding + segment.count) / CGFloat(total)
                    Circle().trim(from: start, to: end)
                        .stroke(segment.color, style: StrokeStyle(lineWidth: 12, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
            }
            VStack(spacing: 1) {
                Text(total.formatted())
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
                Text("RECENT").font(.system(size: 8, weight: .bold)).tracking(0.7)
                    .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
            }
        }
        .frame(width: 86, height: 86)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recent campaign mix")
        .accessibilityValue(accessibleSummary)
    }
}

private struct BrandWorkspaceAccessGate<Content: View>: View {
    let workspaceID: UUID
    let profileID: UUID
    let onSignOutRequested: () -> Void
    let onReloadWorkspaces: () async -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var access: Access = .checking
    @State private var retry = 0

    private enum Access {
        case checking, allowed, revoked, unavailable
    }

    var body: some View {
        Group {
            switch access {
            case .allowed:
                content()
            case .checking:
                status(title: "Checking workspace access…") {
                    ProgressView().accessibilityHidden(true)
                }
            case .revoked:
                status(title: "You no longer have access to this workspace.") {
                    Button("Check available workspaces") {
                        Task { await onReloadWorkspaces() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
                    signOutButton
                }
            case .unavailable:
                status(title: "Workspace access couldn’t be checked.") {
                    Button("Try again") {
                        access = .checking
                        retry += 1
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CosignTheme.purple)
                    .frame(minHeight: 44)
                    signOutButton
                }
            }
        }
        .task(id: "\(scenePhase == .active)-\(retry)") {
            guard scenePhase == .active else { return }
            await verifyWhileActive()
        }
    }

    private var signOutButton: some View {
        Button("Sign out on this device", action: onSignOutRequested)
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
    }

    private func status<Actions: View>(title: String, @ViewBuilder actions: () -> Actions) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                actions()
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .background(CosignWorkspaceBackground(isDark: colorScheme == .dark))
    }

    @MainActor private func verifyWhileActive() async {
        while !Task.isCancelled {
            do {
                let allowed = try await IdentityService.canAccessBrandWorkspace(
                    workspaceID: workspaceID, profileID: profileID
                )
                guard !Task.isCancelled else { return }
                access = allowed ? .allowed : .revoked
                if !allowed { return }
            } catch {
                guard !Task.isCancelled else { return }
                // Transient failures leave the open screen and drafts in place.
                if access != .allowed || error is IdentityServiceError {
                    access = .unavailable
                }
            }
            do {
                try await Task.sleep(for: .seconds(15))
            } catch {
                return
            }
        }
    }
}

private struct BrandDeskMembershipRole: Decodable {
    let role: String
    let revoked_at: String?
}

struct BrandDeskView: View {
    let workspaceID: UUID
    let brandProfileID: UUID
    let brandName: String
    @State private var appearance: CosignAppearance
    let onAppearanceChanged: (CosignAppearance) -> Void
    let onSignOutRequested: () -> Void
    let pendingPushNotificationID: UUID?
    let onPushNotificationRouted: (UUID) -> Void
    let pendingPublicProfileHandle: String?
    let onPublicProfileRouted: (String) -> Void

    init(workspaceID: UUID, brandProfileID: UUID, brandName: String, appearance: CosignAppearance,
         onAppearanceChanged: @escaping (CosignAppearance) -> Void = { _ in },
         onSignOutRequested: @escaping () -> Void = {},
         pendingPushNotificationID: UUID? = nil,
         onPushNotificationRouted: @escaping (UUID) -> Void = { _ in },
         pendingPublicProfileHandle: String? = nil,
         onPublicProfileRouted: @escaping (String) -> Void = { _ in }) {
        self.workspaceID = workspaceID
        self.brandProfileID = brandProfileID
        self.brandName = brandName
        _appearance = State(initialValue: appearance)
        self.onAppearanceChanged = onAppearanceChanged
        self.onSignOutRequested = onSignOutRequested
        self.pendingPushNotificationID = pendingPushNotificationID
        self.onPushNotificationRouted = onPushNotificationRouted
        self.pendingPublicProfileHandle = pendingPublicProfileHandle
        self.onPublicProfileRouted = onPublicProfileRouted
    }

    private enum Destination: Hashable {
        case campaigns
        case creators
        case contracts
        case inbox
        case referrals
        case profile
        case publicProfile(String)
        case notifications(initialNotificationID: UUID?)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Destination] = []
    @State private var selectedWorkspaceTab: Destination?
    @State private var campaigns: [BrandCampaignSummary] = []
    @State private var creatorPreviewRows: [BrandDiscoverableCreator] = []
    @State private var creatorPortraits: [UUID: URL] = [:]
    @State private var creatorsLoading = true
    @State private var creatorsFailed = false
    @State private var creatorGeneration = 0
    @State private var loading = true
    @State private var failed = false
    @State private var refreshFailed = false
    @State private var loadedCampaignWorkspaceID: UUID?
    @State private var campaignWorkspaceOwner = false
    @State private var generation = 0
    @State private var lastAnalyticsRoute: ProductAnalyticsRouteKey?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var activeWorkspaceDestination: Destination? {
        path.last ?? selectedWorkspaceTab
    }
    private var workspacePageTitle: String {
        guard let destination = activeWorkspaceDestination else { return "Desk" }
        return switch destination {
        case .campaigns: "Campaigns"
        case .creators: "Creators"
        case .contracts: "Contracts"
        case .inbox: "Inbox"
        case .referrals: "Referral program"
        case .profile: "Profile"
        case .publicProfile: "Creator profile"
        case .notifications: "Notifications"
        }
    }
    private func isNavigationTabSelected(_ destination: Destination?) -> Bool {
        let activeTab = path.reversed().compactMap { workspaceTab(for: $0) }.first
            ?? selectedWorkspaceTab
        return activeTab == destination
    }
    private func workspaceTab(for destination: Destination) -> Destination? {
        switch destination {
        case .campaigns:
            return .campaigns
        case .creators:
            return .creators
        case .contracts:
            return .contracts
        case .inbox:
            return .inbox
        case .referrals, .profile, .publicProfile, .notifications:
            return nil
        }
    }
    private func selectWorkspaceTab(_ destination: Destination?) {
        let root = destination.flatMap { workspaceTab(for: $0) }
        let shouldRefreshDesk = root == nil && selectedWorkspaceTab != nil && path.isEmpty
        setWorkspaceRoot(root, detailPath: [])
        if shouldRefreshDesk {
            Task { await refresh() }
            if creatorsReady { Task { await refreshCreatorPreview() } }
        }
    }
    private func setWorkspaceRoot(_ destination: Destination?, detailPath: [Destination]) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedWorkspaceTab = destination
            path = detailPath
        }
    }
    @ViewBuilder
    private func workspaceTabContent(_ destination: Destination, usesWorkspaceDock: Bool = false) -> some View {
        switch destination {
        case .campaigns:
            BrandCampaignsView(
                workspaceID: workspaceID,
                brandName: brandName,
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenCreators: creatorsReady ? { selectWorkspaceTab(.creators) } : nil,
                onOpenContracts: contractsReady ? { selectWorkspaceTab(.contracts) } : nil,
                onOpenInbox: inboxReady ? { selectWorkspaceTab(.inbox) } : nil
            ).preferredColorScheme(colorScheme(for: appearance))
        case .creators:
            BrandCreatorDiscoveryView(
                workspaceID: workspaceID,
                brandName: brandName,
                usesWorkspaceDock: usesWorkspaceDock,
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenCampaigns: campaignManagementReady ? { selectWorkspaceTab(.campaigns) } : nil,
                onOpenContracts: contractsReady ? { selectWorkspaceTab(.contracts) } : nil,
                onOpenInbox: inboxReady ? { selectWorkspaceTab(.inbox) } : nil
            ).preferredColorScheme(colorScheme(for: appearance))
        case .contracts:
            BrandContractsView(
                workspaceID: workspaceID,
                brandName: brandName,
                usesWorkspaceDock: usesWorkspaceDock,
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenCampaigns: campaignManagementReady ? { selectWorkspaceTab(.campaigns) } : nil,
                onOpenCreators: creatorsReady ? { selectWorkspaceTab(.creators) } : nil,
                onOpenInbox: inboxReady ? { selectWorkspaceTab(.inbox) } : nil
            ).preferredColorScheme(colorScheme(for: appearance))
        case .inbox:
            BrandPrivateInboxView(
                workspaceID: workspaceID,
                brandName: brandName,
                onOpenDesk: { selectWorkspaceTab(nil) },
                onOpenCampaigns: campaignManagementReady ? { selectWorkspaceTab(.campaigns) } : nil,
                onOpenCreators: creatorsReady ? { selectWorkspaceTab(.creators) } : nil,
                onOpenContracts: contractsReady ? { selectWorkspaceTab(.contracts) } : nil,
                onOpenNotifications: { path.append(.notifications(initialNotificationID: nil)) }
            ).preferredColorScheme(colorScheme(for: appearance))
        default:
            EmptyView()
        }
    }
    private func deskGlassSurface(cornerRadius: CGFloat, emphasized: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                // Keep workspace cards on the app's surface color. A material
                // base can pull unrelated system gray from whatever sits below.
                shape.fill(CosignTheme.darkSurface)
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                    .overlay {
                        shape.strokeBorder(CosignTheme.darkBorder.opacity(0.35), lineWidth: 0.7)
                    }
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
        .shadow(color: CosignTheme.purple.opacity(dark ? 0.08 : 0.055), radius: emphasized ? 22 : 16, x: 0, y: emphasized ? 10 : 7)
    }
    private var campaignManagementReady: Bool { CosignBackend.marketplaceEnabled(.brandCampaigns) }
    private var creatorsReady: Bool { CosignBackend.marketplaceEnabled(.brandCreators) }
    private var inboxReady: Bool { CosignBackend.dealCommunicationEnabled(.brandInbox) }
    private var contractsReady: Bool {
        if CosignBackend.isProduction { return CosignBackend.dealAgreementsEnabled }
        return Self.flag("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW") && campaignManagementReady && inboxReady
    }
    private var notificationsReady: Bool {
        CosignBackend.inAppNotificationsEnabled
    }

    private var activeCampaigns: [BrandCampaignSummary] {
        let priorityIDs = Set(priorityCampaigns.map(\.campaign_id))
        return visibleCampaigns.filter {
            $0.campaign_state == .published && !priorityIDs.contains($0.campaign_id)
        }.prefix(2).map { $0 }
    }

    private var visibleCampaigns: [BrandCampaignSummary] {
        campaigns.filter { campaign in
            campaign.view_campaigns_visible ?? campaignWorkspaceOwner
        }
    }

    private var hasCurrentCampaignSnapshot: Bool {
        BrandDeskCampaignRefreshPolicy.snapshotMatchesWorkspace(
            loadedWorkspaceID: loadedCampaignWorkspaceID,
            requestedWorkspaceID: workspaceID
        )
    }

    private var campaignMixSegments: [CampaignMixSegment] {
        [
            CampaignMixSegment(title: "TikTok Shop", count: visibleCampaigns.filter { $0.campaign_type == .tiktokShop }.count,
                               color: Color(red: 0.43, green: 0.35, blue: 0.82)),
            CampaignMixSegment(title: "UGC", count: visibleCampaigns.filter { $0.campaign_type == .ugc }.count,
                               color: Color(red: 0.25, green: 0.59, blue: 0.54)),
            CampaignMixSegment(title: "Meta Ads", count: visibleCampaigns.filter { $0.campaign_type == .metaAds }.count,
                               color: Color(red: 0.83, green: 0.48, blue: 0.34)),
        ]
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let selectedWorkspaceTab {
                    workspaceTabContent(selectedWorkspaceTab, usesWorkspaceDock: true)
                        .transition(.identity)
                        .environment(\.cosignWorkspaceHeaderIsPresented, true)
                } else {
            ZStack {
                CosignWorkspaceBackground(isDark: dark)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        brandHomeHero.padding(.top, 23)
                        if loading && !hasCurrentCampaignSnapshot {
                            loadingPanel("Loading campaign overview…").padding(.top, 16)
                        } else if failed && !hasCurrentCampaignSnapshot {
                            campaignLoadFailure.padding(.top, 17)
                        } else {
                            if loading && hasCurrentCampaignSnapshot {
                                loadingPanel("Refreshing campaign overview…").padding(.top, 16)
                            }
                            if BrandDeskCampaignRefreshPolicy.shouldShowRefreshWarning(
                                hasConfirmedSnapshot: hasCurrentCampaignSnapshot,
                                didFail: refreshFailed
                            ) {
                                campaignRefreshFailure.padding(.top, 16)
                            }
                            campaignWorkflow.padding(.top, 20)
                            if hasCurrentCampaignSnapshot && !visibleCampaigns.isEmpty {
                                campaignMixCard.padding(.top, 18)
                            }
                        }
                        if creatorsReady {
                            creatorsSection.padding(.top, 20)
                        }
                        supportSection.padding(.top, 20)
                        referralSection.padding(.top, 20)
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
                .transition(.identity)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                workspaceHeader(title: workspacePageTitle)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .background(
                        (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                            .ignoresSafeArea(edges: .top)
                    )
            }
            .overlay(alignment: .bottom) {
                CosignWorkspaceDockContentFade(isDark: dark, dynamicTypeSize: dynamicTypeSize)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                navigationBar
                    .background(
                        (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                            .ignoresSafeArea(edges: .bottom)
                    )
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .campaigns, .creators, .contracts, .inbox:
                    screenWithRouteHeader(workspaceTabContent(destination))
                case .referrals:
                    screenWithRouteHeader(
                        ReferralProgramView(appearance: appearance)
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .profile:
                    screenWithRouteHeader(BrandProfileEditorView(
                        workspaceID: workspaceID,
                        brandProfileID: brandProfileID,
                        appearance: appearance,
                        onAppearanceChanged: { value in
                            appearance = value
                            onAppearanceChanged(value)
                        },
                        onSignOutRequested: onSignOutRequested
                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
                case .publicProfile(let handle):
                    screenWithRouteHeader(
                        PublishedProfileView(handle: handle)
                            .preferredColorScheme(colorScheme(for: appearance))
                    )
                case .notifications(let initialNotificationID):
                    screenWithRouteHeader(InAppNotificationsView(
                        role: .brand,
                        initialNotificationID: initialNotificationID
                    ).preferredColorScheme(colorScheme(for: appearance)), coversTopScrollContent: true)
                }
            }
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .onAppear { recordAnalyticsPageView() }
        .onChange(of: path) { oldPath, newPath in
            recordAnalyticsPageView()
            if !oldPath.isEmpty && newPath.isEmpty && selectedWorkspaceTab == nil {
                Task { await refresh() }
                if creatorsReady { Task { await refreshCreatorPreview() } }
            }
        }
        .onChange(of: selectedWorkspaceTab) { _, _ in
            recordAnalyticsPageView()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, path.isEmpty, selectedWorkspaceTab == nil else { return }
            Task { await refresh() }
            if creatorsReady { Task { await refreshCreatorPreview() } }
        }
        .task(id: pendingPushNotificationID) {
            guard let notificationID = pendingPushNotificationID else { return }
            if CosignBackend.isProduction && !notificationsReady {
                onPushNotificationRouted(notificationID)
                return
            }
            setWorkspaceRoot(nil, detailPath: [.notifications(initialNotificationID: notificationID)])
            onPushNotificationRouted(notificationID)
        }
        .onChange(of: pendingPublicProfileHandle, initial: true) { _, handle in
            routeToPublicProfileIfReady(handle)
        }
        .task(id: workspaceID) { await refresh() }
        .task(id: workspaceID) {
            if creatorsReady { await refreshCreatorPreview() }
        }
    }

    private func recordAnalyticsPageView() {
        let route: ProductAnalyticsRouteKey? = switch activeWorkspaceDestination {
        case .campaigns: .brandCampaigns
        case .creators: .brandCreators
        // BrandContractsView records its own appearance because it can also
        // open from inbox, creators, campaigns, and a deal conversation.
        case .contracts: nil
        case .inbox: .brandInbox
        case .referrals: .brandReferrals
        case .publicProfile: .brandPublicProfile
        case .notifications: .brandNotifications
        case .profile: .brandProfileSettings
        case .none: .brandDesk
        }
        guard let route else { return }
        guard route != lastAnalyticsRoute else { return }
        lastAnalyticsRoute = route
        guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
        Task { await ProductAnalyticsService.recordPageView(route, expectedActorID: analyticsOwnerID) }
    }

    private func routeToPublicProfileIfReady(_ handle: String?) {
        guard let handle,
              NativePublicProfileLink.isValidHandle(handle) else { return }
        setWorkspaceRoot(nil, detailPath: [.publicProfile(handle)])
        onPublicProfileRouted(handle)
    }

    private var brandHomeHero: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(nonempty(brandName) ?? "Brand workspace")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .tracking(-1.15)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var campaignLoadFailure: some View {
        VStack(alignment: .leading, spacing: 11) {
            statePanel("Campaigns couldn’t load.")
            Button { Task { await refresh() } } label: {
                Label("Retry", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.purple)
            if campaignManagementReady {
                NavigationLink(value: Destination.campaigns) {
                    Label("Open Campaigns", systemImage: "rectangle.stack")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(CosignTheme.selectionAccent(isDark: dark))
            }
        }
    }

    private var campaignRefreshFailure: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Couldn’t refresh campaign overview.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                Text("Showing the last loaded summaries.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Retry") { Task { await refresh() } }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityHint("Reloads campaign summaries for this workspace")
                .accessibilityIdentifier("brand.desk.campaign-refresh-retry")
        }
        .padding(.horizontal, 13)
        .background(
            (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    private var campaignWorkflow: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !campaigns.isEmpty && visibleCampaigns.isEmpty {
                sectionHeading("Campaign access")
                emptyPanel(
                    title: "Campaign access couldn’t be confirmed",
                    detail: "Refresh after your workspace permissions are updated."
                )
            } else if !priorityCampaigns.isEmpty {
                sectionHeading("Needs attention", trailing: campaignManagementReady ? "All campaigns" : nil) {
                    if campaignManagementReady { path = [.campaigns] }
                }
                ForEach(priorityCampaigns.prefix(2)) { campaign in
                    campaignCard(campaign, priority: true)
                }
            } else if let campaign = activeCampaigns.first {
                sectionHeading("Active campaign", trailing: campaignManagementReady ? "All campaigns" : nil) {
                    if campaignManagementReady { path = [.campaigns] }
                }
                campaignCard(campaign, priority: false)
            } else if visibleCampaigns.isEmpty {
                sectionHeading("Campaigns", trailing: campaignManagementReady ? "New campaign" : nil) {
                    if campaignManagementReady { path = [.campaigns] }
                }
                emptyPanel(
                    title: campaignManagementReady ? "No campaigns yet" : "No campaigns in this overview",
                    detail: campaignManagementReady
                        ? ""
                        : "Campaign management isn’t available in this workspace yet."
                )
            } else {
                sectionHeading("Campaigns", trailing: campaignManagementReady ? "Open all" : nil) {
                    if campaignManagementReady { path = [.campaigns] }
                }
                emptyPanel(
                    title: "No published campaigns",
                    detail: campaignManagementReady
                        ? ""
                        : "Campaign management isn’t available in this workspace yet."
                )
            }
        }
    }

    private var creatorsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionHeading("Creators", trailing: creatorsReady ? "Explore all" : nil) {
                if creatorsReady { path = [.creators] }
            }
            creatorPreview
        }
    }

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeading("Help")
            VStack(spacing: 0) {
                Link(destination: CosignSupportLinks.discordInviteURL) {
                    supportActionRow(
                        "Discord support",
                        detail: "Public community. Keep account, campaign, and payment details private.",
                        icon: "bubble.left.and.bubble.right",
                        showsArrow: true
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Discord. Keep account, campaign, and payment details private.")

                Divider().padding(.leading, 53)
                NavigationLink {
                    SupportTicketsView(appearance: appearance)
                } label: {
                    supportActionRow(
                        "Contact support",
                        detail: SupportTicketsAvailability.ready
                            ? "Send a private support ticket and check replies."
                            : "View in-app support availability.",
                        icon: "questionmark.circle",
                        showsArrow: true
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Cosign’s in-app support status.")
            }
            .background(deskGlassSurface(cornerRadius: 17))
        }
    }

    private var referralSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeading("Grow with Cosign")
            NavigationLink(value: Destination.referrals) {
                supportActionRow(
                    "Referral program",
                    detail: "See your invite code, referrals, and earned rewards.",
                    icon: "person.2.badge.plus",
                    showsArrow: true
                )
            }
            .buttonStyle(.plain)
        .accessibilityIdentifier("brand.desk.referral-program")
        }
    }

    private func supportActionRow(_ title: String, detail: String, icon: String,
                                  showsArrow: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(width: 25, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text(detail).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if showsArrow {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .contentShape(Rectangle())
    }

    private func screenWithRouteHeader<Content: View>(
        _ content: Content,
        coversTopScrollContent: Bool = false
    ) -> some View {
        content
            .environment(\.cosignWorkspaceHeaderIsPresented, true)
            .overlay(alignment: .top) {
                if coversTopScrollContent {
                    let headerHeight: CGFloat = dynamicTypeSize.isAccessibilitySize ? 122 : 62
                    let fadeBelowHeader: CGFloat = dynamicTypeSize.isAccessibilitySize ? 12 : 8
                    let opaqueThroughHeader = headerHeight / (headerHeight + fadeBelowHeader)
                    LinearGradient(
                        stops: [
                            .init(color: dark ? CosignTheme.darkCanvas : CosignTheme.canvas, location: 0),
                            .init(color: dark ? CosignTheme.darkCanvas : CosignTheme.canvas, location: opaqueThroughHeader),
                            .init(color: dark ? CosignTheme.darkCanvas.opacity(0) : CosignTheme.canvas.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: headerHeight + fadeBelowHeader)
                    .frame(maxWidth: .infinity)
                    .offset(y: -headerHeight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                workspaceHeader(title: workspacePageTitle)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .background(
                        (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                            .ignoresSafeArea(edges: .top)
                    )
            }
    }

    private func workspaceHeader(title: String) -> some View {
        CosignWorkspaceRouteHeader(
            title: title,
            isDark: dark,
            actionsWidth: notificationsReady ? 99 : 50
        ) {
            headerActions
        }
    }

    private var headerActions: some View { headerActionButtons }

    private var headerActionButtons: some View {
        HStack(spacing: 0) {
            if notificationsReady {
                InAppNotificationBellLink(role: .brand) {
                    path.append(.notifications(initialNotificationID: nil))
                }
                Rectangle()
                    .fill(dark ? Color.white.opacity(0.18) : CosignTheme.softBorder)
                    .frame(width: 1, height: 22)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)
            }
            NavigationLink(value: Destination.profile) {
                Image(systemName: "person.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ink)
                    .cosignWorkspaceHeaderControl()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit Brand profile")
        }
        .cosignWorkspaceHeaderActionsSurface(isDark: dark)
    }

    private var campaignMixCard: some View {
        let legend = VStack(spacing: 10) {
            ForEach(campaignMixSegments.filter { $0.count > 0 }) { segment in
                HStack(spacing: 8) {
                    Circle().fill(segment.color).frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(segment.title).font(.caption).foregroundStyle(muted)
                    Spacer(minLength: 3)
                    Text(segment.count.formatted()).font(.caption.weight(.semibold)).foregroundStyle(ink)
                }
                .accessibilityElement(children: .combine)
            }
        }

        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Campaign mix").font(.headline.weight(.bold)).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Latest \(visibleCampaigns.count)")
                    .font(.caption.weight(.medium)).foregroundStyle(muted)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 16) {
                    CampaignMixRing(segments: campaignMixSegments, dark: dark)
                        .frame(maxWidth: .infinity)
                    legend
                }
            } else {
                HStack(spacing: 18) {
                    CampaignMixRing(segments: campaignMixSegments, dark: dark)
                    legend
                }
            }
        }
        .padding(17).deskInformationCard(isDark: dark, cornerRadius: 20)
    }

    @ViewBuilder private var creatorPreview: some View {
        if creatorsLoading {
            loadingPanel("Loading published Creators…")
        } else if creatorsFailed {
            VStack(spacing: 9) {
                statePanel("Creators couldn't load for this workspace.")
                Button("Try again") { Task { await refreshCreatorPreview() } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if creatorPreviewRows.isEmpty {
            emptyPanel(
                title: "No published Creator profiles",
                detail: ""
            )
        } else {
            VStack(spacing: 0) {
                ForEach(creatorPreviewRows) { creator in
                    NavigationLink {
                        PublishedProfileView(handle: creator.creator_handle)
                            .preferredColorScheme(colorScheme(for: appearance))
                    } label: {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(alignment: .top, spacing: 12) {
                                        creatorPreviewPortrait(creator)
                                        creatorPreviewIdentity(creator)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    Text("View profile")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(CosignTheme.purple)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                                }
                            } else {
                                HStack(spacing: 12) {
                                    creatorPreviewPortrait(creator)
                                    creatorPreviewIdentity(creator)
                                    Spacer(minLength: 8)
                                    Text("View")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(CosignTheme.purple)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 12 : 0)
                        .frame(minHeight: 74)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View \(creator.creator_display_name)'s profile")
                    if creator.id != creatorPreviewRows.last?.id {
                        Divider().padding(.leading, 70)
                    }
                }
            }
            .deskInformationCard(isDark: dark, cornerRadius: 19)
        }
    }

    private func creatorPreviewIdentity(_ creator: BrandDiscoverableCreator) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(creator.creator_display_name)
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(creator.creator_handle)")
                .font(.caption).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = creatorPreviewDetail(creator) {
                Text(detail)
                    .font(.caption2).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func creatorPreviewPortrait(_ creator: BrandDiscoverableCreator) -> some View {
        Group {
            if let url = creatorPortraits[creator.id] {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { creatorPreviewInitial(creator) }
                }
            } else {
                creatorPreviewInitial(creator)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func creatorPreviewInitial(_ creator: BrandDiscoverableCreator) -> some View {
        Text(String(creator.creator_display_name.prefix(1)).uppercased())
            .font(.headline.weight(.bold))
            .foregroundStyle(CosignTheme.purple)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CosignTheme.lavenderWash)
    }

    private func creatorPreviewDetail(_ creator: BrandDiscoverableCreator) -> String? {
        let niches = creator.creator_niches.prefix(2).joined(separator: " · ")
        if !niches.isEmpty { return niches }
        let campaignTypes = creator.creator_campaign_types.prefix(2).map(typeLabel)
            .joined(separator: " · ")
        return campaignTypes.isEmpty ? nil : campaignTypes
    }

    private var priorityCampaigns: [BrandCampaignSummary] {
        visibleCampaigns.filter {
            visiblePendingReviewCount($0) > 0 || $0.campaign_state == .draft ||
                $0.campaign_state == .pendingChecks
        }
            .sorted { left, right in
                let leftReviewCount = visiblePendingReviewCount(left)
                let rightReviewCount = visiblePendingReviewCount(right)
                if leftReviewCount != rightReviewCount {
                    return leftReviewCount > rightReviewCount
                }
                return left.updated_at > right.updated_at
            }
    }

    private func campaignCard(_ campaign: BrandCampaignSummary, priority: Bool) -> some View {
        let activity = campaignActivity(for: campaign, priority: priority)
        let title = nonempty(campaign.title) ?? nonempty(campaign.latest_draft_title) ?? "Untitled campaign"
        return VStack(alignment: .leading, spacing: 9) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 7) {
                    Text(typeLabel(campaign.campaign_type))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(CosignTheme.purple)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(CosignTheme.lavenderWash, in: Capsule())
                    Text(stateLabel(campaign.campaign_state))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack {
                    Text(typeLabel(campaign.campaign_type)).font(.caption2.weight(.bold))
                        .foregroundStyle(CosignTheme.purple).padding(.horizontal, 8).padding(.vertical, 5)
                        .background(CosignTheme.lavenderWash, in: Capsule())
                    Spacer()
                    Text(stateLabel(campaign.campaign_state)).font(.caption.weight(.semibold)).foregroundStyle(muted)
                }
            }
            Text(title)
                .font(.headline).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            Text(activity).font(.footnote).foregroundStyle(muted)
            if campaignManagementReady {
                if campaign.campaign_state == .draft && campaign.edit_campaigns_visible == true {
                    NavigationLink {
                        BrandCampaignDraftEditorView(campaignID: campaign.campaign_id, workspaceID: workspaceID) {
                            Task { await refresh() }
                        }
                        .preferredColorScheme(colorScheme(for: appearance))
                    } label: {
                        campaignActionLabel("Continue draft", systemImage: "arrow.right")
                    }
                    .buttonStyle(.plain)
                } else if campaign.published_version != nil && campaign.review_applications_visible == true,
                          let version = campaign.published_version {
                    NavigationLink {
                        BrandApplicantsView(
                            campaignID: campaign.campaign_id,
                            workspaceID: workspaceID,
                            version: visiblePendingReviewCount(campaign) > campaign.pending_review_count
                                ? nil : version,
                            title: title,
                            kind: campaign.campaign_type,
                            initialFilter: visiblePendingReviewCount(campaign) > 0 ? .toReview : .all
                        )
                        .preferredColorScheme(colorScheme(for: appearance))
                    } label: {
                        let pendingReviewCount = visiblePendingReviewCount(campaign)
                        let hasReviews = pendingReviewCount > 0
                        let label = hasReviews
                            ? "Review \(pendingReviewCount) application\(pendingReviewCount == 1 ? "" : "s")"
                            : "View applications"
                        campaignActionLabel(label, systemImage: "arrow.right")
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink(value: Destination.campaigns) {
                        let title = campaign.campaign_state == .draft
                            ? "View draft"
                            : "View campaign"
                        campaignActionLabel(title, systemImage: "arrow.right")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(15)
        .deskInformationCard(isDark: dark)
    }

    private func campaignActionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(CosignTheme.purple)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func campaignActivity(for campaign: BrandCampaignSummary, priority: Bool) -> String {
        let reviewCount = visiblePendingReviewCount(campaign)
        if priority {
            if reviewCount > 0 {
                let suffix = reviewCount == 1
                    ? "application to review" : "applications to review"
                return "\(reviewCount) \(suffix)"
            }
            if campaign.campaign_state == .draft { return "Finish campaign setup" }
            if campaign.campaign_state == .pendingChecks { return "Campaign checks pending" }
            return applicationReviewUnavailableCopy(campaign)
        }
        guard campaign.review_applications_visible == true else {
            return applicationReviewUnavailableCopy(campaign)
        }
        guard campaign.applicant_count > 0 else { return "No applicants yet" }
        let applicants = "\(campaign.applicant_count) applicant\(campaign.applicant_count == 1 ? "" : "s")"
        guard reviewCount > 0 else { return applicants }
        let review = reviewCount == 1 ? "1 to review" : "\(reviewCount) to review"
        return "\(applicants) · \(review)"
    }

    private func visiblePendingReviewCount(_ campaign: BrandCampaignSummary) -> Int {
        campaign.review_applications_visible == true ? campaign.allPendingReviewCount : 0
    }

    private func applicationReviewUnavailableCopy(_ campaign: BrandCampaignSummary) -> String {
        campaign.review_applications_visible == false
            ? "Application review isn’t assigned to your role."
            : "Application review access couldn’t be confirmed."
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize >= .xxLarge {
                floatingNavigationSurface {
                    LazyVGrid(columns: accessibilityNavigationColumns, spacing: 5) {
                        accessibilityNavigationItem("Desk", icon: "desk", selected: isNavigationTabSelected(nil))
                        accessibilityNavigationItem("Campaigns", icon: "campaigns", destination: .campaigns,
                                                    enabled: campaignManagementReady, selected: isNavigationTabSelected(.campaigns))
                        accessibilityNavigationItem("Creators", icon: "creators", destination: .creators,
                                                    enabled: creatorsReady, selected: isNavigationTabSelected(.creators))
                        accessibilityNavigationItem("Contracts", icon: "contracts", destination: .contracts,
                                                    enabled: contractsReady, selected: isNavigationTabSelected(.contracts),
                                                    unavailableReason: "Contracts require legal approval and remain unavailable.")
                        accessibilityNavigationItem("Inbox", icon: "inbox", destination: .inbox,
                                                    enabled: inboxReady, selected: isNavigationTabSelected(.inbox))
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Brand destinations")
            } else {
                floatingNavigationSurface {
                    HStack(spacing: 1) {
                    Button { selectWorkspaceTab(nil) } label: {
                        navItem("Desk", icon: "desk", selected: isNavigationTabSelected(nil))
                    }
                    .buttonStyle(CosignNavigationPressStyle())
                    .accessibilityIdentifier("brand-destination-desk")
                    if campaignManagementReady {
                        Button { selectWorkspaceTab(.campaigns) } label: {
                            navItem("Campaigns", icon: "campaigns", selected: isNavigationTabSelected(.campaigns))
                        }.buttonStyle(CosignNavigationPressStyle())
                    } else { navItem("Campaigns", icon: "campaigns", disabled: true) }
                    if creatorsReady {
                        Button { selectWorkspaceTab(.creators) } label: {
                            navItem("Creators", icon: "creators", selected: isNavigationTabSelected(.creators))
                        }.buttonStyle(CosignNavigationPressStyle())
                    } else { navItem("Creators", icon: "creators", disabled: true) }
                    if contractsReady {
                        Button { selectWorkspaceTab(.contracts) } label: {
                            navItem("Contracts", icon: "contracts", selected: isNavigationTabSelected(.contracts))
                        }.buttonStyle(CosignNavigationPressStyle())
                    } else {
                        navItem(
                            "Contracts", icon: "contracts", disabled: true,
                            unavailableReason: "Contracts require legal approval and remain unavailable."
                        )
                    }
                    if inboxReady {
                        Button { selectWorkspaceTab(.inbox) } label: {
                            navItem("Inbox", icon: "inbox", selected: isNavigationTabSelected(.inbox))
                        }.buttonStyle(CosignNavigationPressStyle())
                    } else { navItem("Inbox", icon: "inbox", disabled: true) }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Brand destinations")
            }
        }
    }

    private func navItem(_ title: String, icon: String, selected: Bool = false,
                         disabled: Bool = false, accessibilityGrid: Bool = false,
                         unavailableReason: String? = nil) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: icon, selected: selected, disabled: disabled,
                                     isDark: dark, accessibilityGrid: accessibilityGrid,
                                     unavailableReason: unavailableReason)
    }

    @ViewBuilder
    private func floatingNavigationSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().cosignRoleDeskFloatingNavigationSurface(isDark: dark)
    }

    private var accessibilityNavigationColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
    }

    @ViewBuilder
    private func accessibilityNavigationItem(_ title: String, icon: String,
                                             destination: Destination? = nil,
                                             enabled: Bool = true,
                                             selected: Bool = false,
                                             unavailableReason: String? = nil) -> some View {
        if enabled {
            Button {
                selectWorkspaceTab(destination)
            } label: {
                navItem(title, icon: icon, selected: selected, accessibilityGrid: true)
            }
            .buttonStyle(CosignNavigationPressStyle())
        } else {
            navItem(
                title, icon: icon, selected: selected, disabled: true, accessibilityGrid: true,
                unavailableReason: unavailableReason
            )
        }
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
    }

    @MainActor private func refreshCreatorPreview() async {
        creatorGeneration += 1
        let request = creatorGeneration
        creatorsLoading = true
        creatorsFailed = false
        creatorPreviewRows = []
        creatorPortraits = [:]
        do {
            guard case .ready(let resolvedID, _, _) = try await OnboardingResumeService.brand(
                selectedWorkspaceID: workspaceID
            ), resolvedID == workspaceID else {
                throw OnboardingResumeError.workspaceUnavailable
            }
            let expectedOwnerID = try await CosignBackend.client.auth.session.user.id
            let page = try await BrandCreatorDiscoveryService.list(
                expectedOwnerID: expectedOwnerID,
                workspaceID: workspaceID, limit: 2
            )
            guard !Task.isCancelled, request == creatorGeneration else { return }
            creatorPreviewRows = page.creators
            creatorsLoading = false
            for creator in page.creators {
                guard !Task.isCancelled, request == creatorGeneration else { return }
                if let url = await BrandCreatorDiscoveryService.portraitURL(for: creator) {
                    guard !Task.isCancelled, request == creatorGeneration else { return }
                    creatorPortraits[creator.id] = url
                }
            }
        } catch {
            guard !Task.isCancelled, request == creatorGeneration else { return }
            creatorsLoading = false
            creatorsFailed = true
        }
    }

    private func refresh() async {
        generation += 1
        let request = generation
        let requestWorkspaceID = workspaceID
        if !BrandDeskCampaignRefreshPolicy.snapshotMatchesWorkspace(
            loadedWorkspaceID: loadedCampaignWorkspaceID,
            requestedWorkspaceID: requestWorkspaceID
        ) {
            campaigns = []
            loadedCampaignWorkspaceID = nil
        }
        loading = true
        failed = false
        refreshFailed = false
        let requestOwnerID: UUID
        do {
            requestOwnerID = try await CosignBackend.client.auth.session.user.id
            guard case .ready(let resolvedID, _, _) = try await OnboardingResumeService.brand(
                selectedWorkspaceID: requestWorkspaceID
            ), resolvedID == requestWorkspaceID else {
                throw OnboardingResumeError.workspaceUnavailable
            }
        } catch {
            guard request == generation else { return }
            failed = true
            refreshFailed = false
            loading = false
            campaigns = []
            loadedCampaignWorkspaceID = nil
            return
        }
        guard request == generation else { return }

        do {
            let membership: BrandDeskMembershipRole? = try? await CosignBackend.client
                .from("brand_memberships")
                .select("role,revoked_at")
                .eq("workspace_id", value: requestWorkspaceID.uuidString)
                .eq("user_id", value: requestOwnerID.uuidString)
                .maybeSingle()
                .execute()
                .value
            let page = try await BrandCampaignSummariesService.list(
                workspaceID: requestWorkspaceID, ownerID: requestOwnerID, limit: 20
            )
            guard request == generation else { return }
            campaignWorkspaceOwner = membership?.role == "owner" && membership?.revoked_at == nil
            campaigns = page.campaigns
            loadedCampaignWorkspaceID = requestWorkspaceID
            loading = false
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-cosign.disableBrandReminderMaterializationForUITests") {
                return
            }
#endif
            Task {
                try? await BrandCampaignSummariesService.materializeDeadlineNotifications(
                    workspaceID: requestWorkspaceID,
                    expectedOwnerID: requestOwnerID
                )
            }
        } catch {
            guard request == generation else { return }
            let postgrestCode = (error as? PostgrestError)?.code
            refreshFailed = BrandDeskCampaignRefreshPolicy.shouldRetainLastConfirmedSnapshot(
                hasConfirmedSnapshot: hasCurrentCampaignSnapshot,
                workspaceWasVerified: true,
                errorCode: postgrestCode,
                authenticationFailed: error is AuthError
            )
            if refreshFailed {
                failed = false
            } else {
                failed = true
                campaigns = []
                campaignWorkspaceOwner = false
                loadedCampaignWorkspaceID = nil
            }
            loading = false
        }
    }

    private func loadingPanel(_ value: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(value).font(.subheadline).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .padding(.horizontal, 14)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.softBorder.opacity(0.8), lineWidth: 1
        ))
    }

    @ViewBuilder private func sectionHeading(_ title: String, trailing: String? = nil,
                                             action: (() -> Void)? = nil) -> some View {
        if let trailing {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    sectionHeadingAction(trailing, fullWidth: false) { action?() }
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    sectionHeadingAction(trailing, fullWidth: true) { action?() }
                }
            }
        } else {
            Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func sectionHeadingAction(
        _ title: String, fullWidth: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "arrow.right").font(.caption.weight(.semibold))
            }
            .font(.caption.weight(.semibold)).foregroundStyle(CosignTheme.purple)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func statePanel(_ value: String) -> some View {
        Text(value).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .padding(.horizontal, 14)
            .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
                dark ? Color.white.opacity(0.1) : CosignTheme.softBorder.opacity(0.8), lineWidth: 1
            ))
    }

    private func emptyPanel(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: detail.isEmpty ? 0 : 5) {
            Text(title).font(.headline).foregroundStyle(ink)
            if !detail.isEmpty {
                Text(detail).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: detail.isEmpty ? 56 : 78, alignment: .leading)
        .padding(.horizontal, 15).padding(.vertical, 10)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.softBorder.opacity(0.8), lineWidth: 1
        ))
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type { case .tiktokShop: "TikTok Shop"; case .ugc: "UGC"; case .metaAds: "Meta Ads" }
    }

    private func stateLabel(_ state: BrandCampaignState) -> String {
        switch state {
        case .draft: "Draft"; case .pendingChecks: "Pending checks"; case .published: "Published"
        case .paused: "Paused"; case .filledOrClosed: "Filled or closed"; case .archived: "Archived"
        case .removed: "Removed"
        }
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value { case .light: .light; case .dark: .dark; case .system: nil }
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}
