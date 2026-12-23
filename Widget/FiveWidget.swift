import SwiftUI
import WidgetKit

struct FiveEntry: TimelineEntry {
    let date: Date
    let five: FiveSummary?
    var outdated: Bool { five?.nextChoice.map { $0 <= date } ?? false }

    static let sample = FiveEntry(date: .now, five: FiveSummary(picks: [
        .init(id: 1, title: String(localized: "How a star blows a bubble into space"), source: "Orbit", minutes: 4, done: true),
        .init(id: 2, title: String(localized: "Why good interfaces need pauses"), source: "Form", minutes: 3, done: false),
        .init(id: 3, title: String(localized: "Tokyo, just after the last train"), source: "Nachtzug", minutes: 6, done: false),
        .init(id: 4, title: String(localized: "The camera that stayed at home"), source: "Blende", minutes: 2, done: false),
        .init(id: 5, title: String(localized: "A lake before the wind rises"), source: "Draußen", minutes: 5, done: false)
    ], nextChoice: nil))
}

/// Shows what the app last saw. Without a token there is nothing the widget could fetch itself.
struct FiveProvider: TimelineProvider {
    func placeholder(in context: Context) -> FiveEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (FiveEntry) -> Void) {
        let five = AppGroup.five
        completion(context.isPreview && five == nil ? .sample : FiveEntry(date: .now, five: five))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FiveEntry>) -> Void) {
        let five = AppGroup.five
        var entries = [FiveEntry(date: .now, five: five)]
        if let next = five?.nextChoice, next > .now { entries.append(FiveEntry(date: next, five: five)) }
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct FiveWidgetView: View {
    let entry: FiveEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: FiveGauge(entry: entry)
        case .accessoryRectangular: FiveLockScreen(entry: entry)
        case .accessoryInline: Text(FiveText.status(entry))
        default: FiveList(entry: entry, rows: family == .systemLarge ? 5 : family == .systemMedium ? 2 : 1, small: family == .systemSmall)
        }
    }
}

private enum FiveText {
    static func status(_ entry: FiveEntry) -> String {
        guard let five = entry.five, !five.picks.isEmpty else { return String(localized: "Open Five") }
        if entry.outdated { return String(localized: "New choice ready") }
        if five.done == five.picks.count { return String(localized: "Done for today") }
        return String(localized: "\(five.picks.count - five.done) left to read")
    }
}

private struct FiveGauge: View {
    let entry: FiveEntry

    var body: some View {
        let done = entry.five?.done ?? 0
        let total = max(entry.five?.picks.count ?? 5, 1)
        Gauge(value: Double(done), in: 0...Double(total)) {
            Image(systemName: "book")
        } currentValueLabel: {
            if done == total { Image(systemName: "checkmark") } else { Text(total - done, format: .number) }
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel(FiveText.status(entry))
        .widgetURL(AppLink.five.url)
        .containerBackground(.clear, for: .widget)
    }
}

private struct FiveLockScreen: View {
    let entry: FiveEntry

    var body: some View {
        let next = entry.outdated ? nil : entry.five?.picks.first { !$0.done }
        VStack(alignment: .leading, spacing: 1) {
            Text(FiveText.status(entry)).font(.caption).foregroundStyle(.secondary)
            if let next { Text(next.title).font(.headline).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL((next.map { AppLink.article($0.id) } ?? .five).url)
        .containerBackground(.clear, for: .widget)
    }
}

private struct FiveList: View {
    let entry: FiveEntry
    let rows: Int
    let small: Bool

    var body: some View {
        let picks = entry.outdated ? [] : entry.five?.ordered ?? []
        VStack(alignment: .leading, spacing: small ? 7 : 9) {
            HStack(spacing: 4) {
                ForEach(entry.five?.picks ?? []) { pick in
                    Capsule().fill(pick.done ? Color.orange : Color.secondary.opacity(0.25)).frame(height: 4)
                }
            }.accessibilityHidden(true)
            Text(FiveText.status(entry)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(picks.prefix(rows)) { pick in
                Link(destination: AppLink.article(pick.id).url) { FivePick(pick: pick, lines: small ? 4 : 2) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A small widget has a single target.
        .widgetURL((small ? picks.first.map { AppLink.article($0.id) } : nil)?.url ?? AppLink.five.url)
        .containerBackground(.background, for: .widget)
    }
}

private struct FivePick: View {
    let pick: FiveSummary.Pick
    let lines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(pick.title).font(.system(.subheadline, design: .serif, weight: .semibold)).lineLimit(lines)
                .foregroundStyle(pick.done ? .secondary : .primary)
            Group {
                if pick.minutes > 0 { Text("\(pick.source) · \(pick.minutes) min") } else { Text(verbatim: pick.source) }
            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

@main
struct FiveWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "five", provider: FiveProvider()) { FiveWidgetView(entry: $0) }
            .configurationDisplayName("Your 5")
            .description("What is left of today’s choice.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

#Preview("Small", as: .systemSmall) { FiveWidget() } timeline: { FiveEntry.sample }
#Preview("Medium", as: .systemMedium) { FiveWidget() } timeline: { FiveEntry.sample }
#Preview("Large", as: .systemLarge) { FiveWidget() } timeline: { FiveEntry.sample }
#Preview("Lock Screen", as: .accessoryRectangular) { FiveWidget() } timeline: { FiveEntry.sample }
