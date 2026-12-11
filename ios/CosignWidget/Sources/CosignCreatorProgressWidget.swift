import SwiftUI
import WidgetKit

private struct CreatorProgressEntry: TimelineEntry {
    let date: Date
    let snapshot: CosignCreatorWidgetSnapshot?
}

private struct CreatorProgressProvider: TimelineProvider {
    func placeholder(in context: Context) -> CreatorProgressEntry {
        CreatorProgressEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CreatorProgressEntry) -> Void) {
        completion(CreatorProgressEntry(date: .now, snapshot: CosignCreatorWidgetSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CreatorProgressEntry>) -> Void) {
        let entry = CreatorProgressEntry(date: .now, snapshot: CosignCreatorWidgetSnapshotStore.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(6 * 60 * 60))))
    }
}

@main
struct CosignCreatorWidgetBundle: WidgetBundle {
    var body: some Widget {
        CosignCreatorProgressWidget()
        CosignCreatorCampaignWidget()
        CosignCreatorDeadlineWidget()
    }
}

private struct CosignCreatorProgressWidget: Widget {
    let kind = CosignCreatorWidgetSnapshotStore.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CreatorProgressProvider()) { entry in
            CreatorProgressWidgetView(entry: entry)
                .widgetURL(CosignCreatorWidgetSnapshotStore.creatorProgressURL)
        }
        .configurationDisplayName("Creator progress")
        .description("Keep your Credits and next Creator rank close on your Home Screen or Lock Screen.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct CreatorProgressWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var balanceFontSize: CGFloat = 29
    @ScaledMetric(relativeTo: .caption) private var labelFontSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption) private var glyphFontSize: CGFloat = 12
    let entry: CreatorProgressEntry

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? Color(red: 0.97, green: 0.95, blue: 1) : Color(red: 0.12, green: 0.10, blue: 0.16) }
    private var muted: Color { dark ? Color(red: 0.76, green: 0.72, blue: 0.82) : Color(red: 0.40, green: 0.37, blue: 0.47) }
    private var accent: Color { dark ? Color(red: 0.78, green: 0.68, blue: 1) : Color(red: 0.42, green: 0.31, blue: 0.78) }
    @Environment(\.widgetFamily) private var family

    private var isAccessoryFamily: Bool {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            true
        default:
            false
        }
    }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .accessoryCircular:
                    circular(snapshot)
                case .accessoryRectangular:
                    rectangular(snapshot)
                case .accessoryInline:
                    inline(snapshot)
                case .systemMedium:
                    medium(snapshot)
                default:
                    small(snapshot)
                }
            } else {
                emptyState
            }
        }
        .padding(isAccessoryFamily ? 0 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            if isAccessoryFamily {
                Color.clear
            } else {
                dark ? Color(red: 0.13, green: 0.11, blue: 0.16) : Color(red: 0.97, green: 0.96, blue: 0.99)
            }
        }
        .privacySensitive()
    }

    private func small(_ snapshot: CosignCreatorWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(snapshot.creditsBalance.formatted())
                    .font(.system(size: balanceFontSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("Credits")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
            }
            .foregroundStyle(ink)
            progressTrack(snapshot.progressFraction)
            Text(snapshot.nextRankName.map { "Next · \($0)" } ?? "All ranks reached")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            if let remaining = snapshot.creditsToNextRank {
                Text("\(remaining.formatted()) to go")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(muted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private func circular(_ snapshot: CosignCreatorWidgetSnapshot) -> some View {
        Gauge(value: snapshot.progressFraction) {
            Image(systemName: "waveform.path")
        } currentValueLabel: {
            Text(snapshot.creditsBalance.formatted())
                .font(.system(.caption2, design: .rounded).weight(.bold))
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
        .tint(accent)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private func rectangular(_ snapshot: CosignCreatorWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(snapshot.currentRankName ?? "Creator progress")
                .font(.headline.weight(.semibold))
                .lineLimit(1)
            Text(snapshot.nextRankName.map { "\(snapshot.creditsBalance.formatted()) Credits · Next \($0)" }
                 ?? "\(snapshot.creditsBalance.formatted()) Credits · Rank path complete")
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if snapshot.nextRankName != nil {
                ProgressView(value: snapshot.progressFraction)
                    .tint(accent)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private func inline(_ snapshot: CosignCreatorWidgetSnapshot) -> some View {
        Text(snapshot.nextRankName.map { "\(snapshot.creditsBalance.formatted()) Credits · Next \($0)" }
             ?? "\(snapshot.creditsBalance.formatted()) Credits · Rank complete")
            .lineLimit(1)
            .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private func medium(_ snapshot: CosignCreatorWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("CURRENT RANK")
                        .font(.system(size: labelFontSize, weight: .bold))
                        .tracking(1)
                        .foregroundStyle(muted)
                    Text(snapshot.currentRankName ?? "Starting out")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("\(snapshot.creditsBalance.formatted()) Credits")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle()
                    .fill(accent.opacity(0.25))
                    .frame(width: 1, height: 50)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(snapshot.nextRankName == nil ? "COMPLETE" : "NEXT RANK")
                        .font(.system(size: labelFontSize, weight: .bold))
                        .tracking(1)
                        .foregroundStyle(muted)
                    Text(snapshot.nextRankName ?? "Rank path")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(snapshot.creditsToNextRank.map { "\($0.formatted()) Credits to go" } ?? "All configured ranks reached")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            progressTrack(snapshot.progressFraction)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private var emptyState: some View {
        Group {
            switch family {
            case .accessoryCircular:
                Image(systemName: "waveform.path")
                    .font(.title3.weight(.semibold))
                    .accessibilityLabel("Open Cosign to sync Creator progress")
            case .accessoryInline:
                Text("Open Cosign to sync progress")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 3) {
                    Text("Creator progress").font(.headline.weight(.semibold))
                    Text("Open Cosign to sync").font(.caption)
                }
            default:
                VStack(alignment: .leading, spacing: 8) {
                    header
                    Spacer(minLength: 0)
                    Text("Rank path")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                    Text("Open Cosign to sync your progress.")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Label("Open app", systemImage: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
                .accessibilityLabel("Creator progress. Open Cosign to sync your rank path.")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "waveform.path")
                .font(.system(size: glyphFontSize, weight: .bold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text("cosign")
                .font(.system(size: glyphFontSize, weight: .bold, design: .rounded))
                .foregroundStyle(ink)
            Spacer(minLength: 0)
            Text("PROGRESS")
                .font(.system(size: labelFontSize, weight: .bold))
                .tracking(1)
                .foregroundStyle(muted)
        }
    }

    private func progressTrack(_ fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(accent.opacity(dark ? 0.2 : 0.12))
                Capsule().fill(accent).frame(width: max(6, geometry.size.width * fraction))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private func accessibilitySummary(_ snapshot: CosignCreatorWidgetSnapshot) -> String {
        let next = snapshot.nextRankName.map { "Next rank \($0)." } ?? "All configured ranks reached."
        let remaining = snapshot.creditsToNextRank.map { "\($0) Credits to go." } ?? ""
        return "Creator progress. \(snapshot.creditsBalance) Credits. \(next) \(remaining)"
    }
}

private struct CreatorCampaignEntry: TimelineEntry {
    let date: Date
    let snapshot: CosignCreatorCampaignWidgetSnapshot?
}

private struct CreatorCampaignProvider: TimelineProvider {
    func placeholder(in context: Context) -> CreatorCampaignEntry {
        CreatorCampaignEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CreatorCampaignEntry) -> Void) {
        completion(CreatorCampaignEntry(date: .now, snapshot: CosignCreatorCampaignWidgetSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CreatorCampaignEntry>) -> Void) {
        let now = Date.now
        let snapshot = CosignCreatorCampaignWidgetSnapshotStore.load()
        var entries = [CreatorCampaignEntry(date: now, snapshot: snapshot)]
        if let closeEntry = snapshot?.nextApplicationsCloseEntry(after: now) {
            entries.append(CreatorCampaignEntry(date: closeEntry, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 60 * 60))))
    }
}

private struct CosignCreatorCampaignWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: CosignCreatorCampaignWidgetSnapshotStore.widgetKind,
            provider: CreatorCampaignProvider()
        ) { entry in
            CreatorCampaignWidgetView(entry: entry)
                .widgetURL(entry.snapshot.flatMap { snapshot in
                    guard let campaignID = UUID(uuidString: snapshot.campaignID) else { return nil }
                    return CosignCreatorCampaignWidgetSnapshotStore.boardURL(for: campaignID)
                })
        }
        .configurationDisplayName("Campaign Board")
        .description("Keep a public Creator campaign brief close and open the Board in Cosign.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct CreatorCampaignWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family
    @ScaledMetric(relativeTo: .caption) private var labelFontSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption) private var glyphFontSize: CGFloat = 12
    let entry: CreatorCampaignEntry

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? Color(red: 0.97, green: 0.95, blue: 1) : Color(red: 0.12, green: 0.10, blue: 0.16) }
    private var muted: Color { dark ? Color(red: 0.76, green: 0.72, blue: 0.82) : Color(red: 0.40, green: 0.37, blue: 0.47) }
    private var accent: Color { dark ? Color(red: 0.78, green: 0.68, blue: 1) : Color(red: 0.42, green: 0.31, blue: 0.78) }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                campaign(snapshot)
            } else {
                emptyState
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            dark ? Color(red: 0.13, green: 0.11, blue: 0.16) : Color(red: 0.97, green: 0.96, blue: 0.99)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func campaign(_ snapshot: CosignCreatorCampaignWidgetSnapshot) -> some View {
        if snapshot.acceptsApplications(at: entry.date) {
            openCampaign(snapshot)
        } else {
            closedCampaign(snapshot)
        }
    }

    @ViewBuilder
    private func openCampaign(_ snapshot: CosignCreatorCampaignWidgetSnapshot) -> some View {
        if family == .systemMedium {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    Text(snapshot.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.82)
                    Text("\(snapshot.brandName) · \(snapshot.campaignType)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let compensation = snapshot.compensation {
                        Text(compensation)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(accent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                VStack(alignment: .trailing, spacing: 8) {
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(accent)
                    Text("Open Board")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                heading
                Spacer(minLength: 0)
                Text(snapshot.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(3)
                    .minimumScaleFactor(0.78)
                Text(snapshot.brandName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                if let compensation = snapshot.compensation {
                    Text(compensation)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accent)
                }
            }
        }
    }

    @ViewBuilder
    private func closedCampaign(_ snapshot: CosignCreatorCampaignWidgetSnapshot) -> some View {
        if family == .systemMedium {
            VStack(alignment: .leading, spacing: 9) {
                heading(title: "CAMPAIGN CLOSED")
                Text(snapshot.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                Text("\(snapshot.brandName) · \(snapshot.campaignType)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                Label("Browse more on Board", systemImage: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "Applications closed. \(snapshot.title) from \(snapshot.brandName). Open the Creator Board to browse other campaigns."
            )
        } else {
            VStack(alignment: .leading, spacing: 8) {
                heading(title: "CLOSED")
                Spacer(minLength: 0)
                Text(snapshot.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(3)
                    .minimumScaleFactor(0.78)
                Text("Applications closed")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "Applications closed. \(snapshot.title). Open the Creator Board to browse other campaigns."
            )
        }
    }

    private var heading: some View {
        heading(title: "CREATOR BOARD")
    }

    private func heading(title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: glyphFontSize, weight: .bold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: labelFontSize, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .tracking(1)
                .foregroundStyle(muted)
            Spacer(minLength: 0)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading
            Spacer(minLength: 0)
            Text("Browse campaigns")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
            Text("Open the Creator Board to explore published briefs.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Label("Open Board", systemImage: "arrow.up.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
        }
        .accessibilityLabel("Campaign Board. Open Cosign to explore published briefs.")
    }
}

private struct CreatorDeadlineEntry: TimelineEntry {
    let date: Date
    let snapshot: CosignCreatorDeadlineWidgetSnapshot?
}

private struct CreatorDeadlineProvider: TimelineProvider {
    func placeholder(in context: Context) -> CreatorDeadlineEntry {
        CreatorDeadlineEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CreatorDeadlineEntry) -> Void) {
        completion(CreatorDeadlineEntry(
            date: .now,
            snapshot: CosignCreatorDeadlineWidgetSnapshotStore.load()
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CreatorDeadlineEntry>) -> Void) {
        let now = Date.now
        let snapshot = CosignCreatorDeadlineWidgetSnapshotStore.load()
        var entries = [CreatorDeadlineEntry(date: now, snapshot: snapshot)]
        if let snapshot, snapshot.dueAt > now {
            entries.append(CreatorDeadlineEntry(date: snapshot.dueAt, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 60 * 60))))
    }
}

private struct CosignCreatorDeadlineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: CosignCreatorDeadlineWidgetSnapshotStore.widgetKind,
            provider: CreatorDeadlineProvider()
        ) { entry in
            CreatorDeadlineWidgetView(entry: entry)
                .widgetURL(entry.snapshot.flatMap { snapshot in
                    guard let dealID = UUID(uuidString: snapshot.dealID) else { return nil }
                    return CosignCreatorDeadlineWidgetSnapshotStore.calendarURL(for: dealID)
                })
        }
        .configurationDisplayName("Next campaign deadline")
        .description("Keep your next accepted-campaign deadline in view.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

private struct CreatorDeadlineWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family
    let entry: CreatorDeadlineEntry

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? Color(red: 0.97, green: 0.95, blue: 1) : Color(red: 0.12, green: 0.10, blue: 0.16) }
    private var muted: Color { dark ? Color(red: 0.76, green: 0.72, blue: 0.82) : Color(red: 0.40, green: 0.37, blue: 0.47) }
    private var accent: Color { dark ? Color(red: 0.78, green: 0.68, blue: 1) : Color(red: 0.42, green: 0.31, blue: 0.78) }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemMedium:
                    medium(snapshot)
                case .accessoryRectangular:
                    accessory(snapshot)
                case .accessoryInline:
                    Text("\(status(snapshot)) · \(snapshot.title)")
                        .lineLimit(1)
                        .accessibilityLabel(accessibilitySummary(snapshot))
                default:
                    small(snapshot)
                }
            } else {
                emptyState
            }
        }
        .padding(family == .accessoryRectangular || family == .accessoryInline ? 0 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            if family == .accessoryRectangular || family == .accessoryInline {
                Color.clear
            } else {
                dark ? Color(red: 0.13, green: 0.11, blue: 0.16) : Color(red: 0.97, green: 0.96, blue: 0.99)
            }
        }
        .privacySensitive()
    }

    private func small(_ snapshot: CosignCreatorDeadlineWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Text(snapshot.title)
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .lineLimit(3)
                .minimumScaleFactor(0.78)
            Spacer(minLength: 0)
            Text(snapshot.brandName)
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
                .lineLimit(1)
            Label("\(status(snapshot)) · \(dateLabel(snapshot))", systemImage: "calendar")
                .font(.caption.weight(.bold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private func medium(_ snapshot: CosignCreatorDeadlineWidgetSnapshot) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                header
                Text(snapshot.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(snapshot.brandName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                Label("Open Calendar", systemImage: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 2) {
                Text(snapshot.dueAt.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                Text(snapshot.dueAt.formatted(.dateTime.day()))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(status(snapshot))
                    .font(.caption2.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(accent)
            .frame(width: 76, height: 82)
            .background(accent.opacity(dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private func accessory(_ snapshot: CosignCreatorDeadlineWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(status(snapshot).uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(accent)
            Text(snapshot.title)
                .font(.headline.weight(.semibold))
                .lineLimit(1)
            Text("\(dateLabel(snapshot)) · \(snapshot.brandName)")
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(snapshot))
    }

    private var header: some View {
        Label("NEXT DEADLINE", systemImage: "calendar.badge.clock")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(muted)
            .lineLimit(1)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            Spacer(minLength: 0)
            Text("No deadline yet")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
            Text("Accepted campaign deadlines appear here.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityLabel("No campaign deadline. Open Cosign Calendar to see accepted campaign deadlines.")
    }

    private func status(_ snapshot: CosignCreatorDeadlineWidgetSnapshot) -> String {
        if snapshot.dueAt <= entry.date { return "Past due" }
        if Calendar.current.isDate(snapshot.dueAt, inSameDayAs: entry.date) { return "Due today" }
        return "Due"
    }

    private func dateLabel(_ snapshot: CosignCreatorDeadlineWidgetSnapshot) -> String {
        snapshot.dueAt.formatted(.dateTime.month(.abbreviated).day())
    }

    private func accessibilitySummary(_ snapshot: CosignCreatorDeadlineWidgetSnapshot) -> String {
        "Next campaign deadline. \(snapshot.title), for \(snapshot.brandName). \(status(snapshot)), \(snapshot.dueAt.formatted(date: .long, time: .omitted)). Open Calendar."
    }
}
