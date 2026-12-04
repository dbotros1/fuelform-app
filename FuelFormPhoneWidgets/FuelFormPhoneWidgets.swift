import SwiftUI
import WidgetKit

/// FuelForm iPhone widgets: today's deficit on the Home Screen
/// (small + medium) and the Lock Screen (circular, rectangular,
/// inline).
///
/// Self-contained: values come only from the app-group snapshot the
/// app writes after each Today refresh (see TodaySnapshot in the
/// app): ff.deficitKcal, ff.eatenKcal, ff.burnedKcal, ff.targetKcal,
/// ff.snapshotDayStart (epoch seconds). A snapshot whose day is not
/// today is never presented as today's number — the widget falls
/// back to the "open FuelForm" state instead.

// MARK: - Shared

private let appGroupSuiteName = "group.com.fuelform.app"
private let lime = Color(red: 0.639, green: 0.902, blue: 0.212)
private let darkBackground = Color(red: 0.043, green: 0.043, blue: 0.047)
private let secondaryText = Color(red: 0.62, green: 0.62, blue: 0.64)

private func roundedText(_ value: Double) -> String {
    String(format: "%.0f", abs(value).rounded())
}

// MARK: - Timeline entry

struct DeficitEntry: TimelineEntry {
    let date: Date
    /// burned − eaten for today. Positive = deficit.
    let deficitKcal: Double
    let eatenKcal: Double
    let burnedKcal: Double
    let targetKcal: Double
    /// False until the app has written a snapshot dated today.
    let hasData: Bool
    /// True while the app's WHOOP source is the mock server: the
    /// burned/deficit numbers can be demo data and every layout
    /// labels them "Sample data" in plain sight.
    let isSampleData: Bool

    /// Gallery/preview only — never shown on a real Home Screen.
    static var placeholder: DeficitEntry {
        DeficitEntry(date: Date(), deficitKcal: 620, eatenKcal: 1580,
                     burnedKcal: 2200, targetKcal: 2100, hasData: true,
                     isSampleData: false)
    }

    static func current() -> DeficitEntry {
        let defaults = UserDefaults(suiteName: appGroupSuiteName)
        let storedDay = defaults?.object(forKey: "ff.snapshotDayStart") as? Double
        let isToday = storedDay.map {
            Calendar.current.isDateInToday(Date(timeIntervalSince1970: $0))
        } ?? false
        guard isToday, let defaults else {
            return DeficitEntry(date: Date(), deficitKcal: 0, eatenKcal: 0,
                                burnedKcal: 0, targetKcal: 0, hasData: false,
                                isSampleData: false)
        }
        return DeficitEntry(
            date: Date(),
            deficitKcal: defaults.double(forKey: "ff.deficitKcal"),
            eatenKcal: defaults.double(forKey: "ff.eatenKcal"),
            burnedKcal: defaults.double(forKey: "ff.burnedKcal"),
            targetKcal: defaults.double(forKey: "ff.targetKcal"),
            hasData: true,
            isSampleData: defaults.bool(forKey: "ff.whoopSampleData"))
    }
}

// MARK: - Timeline provider

struct DeficitTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> DeficitEntry {
        DeficitEntry.placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (DeficitEntry) -> Void) {
        completion(context.isPreview ? DeficitEntry.placeholder : DeficitEntry.current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DeficitEntry>) -> Void) {
        let entry = DeficitEntry.current()
        // Roll over at midnight so a new day never shows yesterday's
        // number; the app also reloads timelines on every refresh.
        let midnight = Calendar.current.startOfDay(for: entry.date)
        let nextMidnight = Calendar.current.date(byAdding: .day, value: 1, to: midnight) ?? entry.date
        completion(Timeline(entries: [entry], policy: .after(nextMidnight)))
    }
}

// MARK: - Views

struct DeficitWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DeficitEntry
    /// The deficit readout is a display numeral; it keeps its
    /// design size and scales with Dynamic Type relative to
    /// largeTitle (A29, same pattern as the app target).
    @ScaledMetric(relativeTo: .largeTitle) private var deficitNumberSize: CGFloat = 40

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
                .containerBackground(darkBackground, for: .widget)
        case .systemMedium:
            mediumView
                .containerBackground(darkBackground, for: .widget)
        case .accessoryCircular:
            circularView
        case .accessoryRectangular:
            rectangularView
        case .accessoryInline:
            inlineView
        default:
            smallView
                .containerBackground(darkBackground, for: .widget)
        }
    }

    private var zoneWord: String {
        entry.deficitKcal >= 0 ? "deficit" : "surplus"
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.hasData ? zoneWord.capitalized : "Today")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(secondaryText)
            if entry.hasData {
                Text(roundedText(entry.deficitKcal))
                    .font(.system(size: deficitNumberSize, weight: .bold))
                    .foregroundStyle(entry.deficitKcal >= 0 ? lime : .orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("kcal \(zoneWord) so far")
                    .font(.system(.footnote))
                    .foregroundStyle(secondaryText)
                if entry.isSampleData {
                    Text("Sample data")
                        .font(.system(.caption2, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            } else {
                Text("No data yet")
                    .font(.system(.headline))
                    .foregroundStyle(.white)
                Text("Open FuelForm to see today's deficit")
                    .font(.system(.footnote))
                    .foregroundStyle(secondaryText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(4)
    }

    private var mediumView: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.hasData ? zoneWord.capitalized : "Today")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(secondaryText)
                if entry.hasData {
                    Text(roundedText(entry.deficitKcal))
                        .font(.system(size: deficitNumberSize, weight: .bold))
                        .foregroundStyle(entry.deficitKcal >= 0 ? lime : .orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("kcal \(zoneWord) so far")
                        .font(.system(.footnote))
                        .foregroundStyle(secondaryText)
                    if entry.isSampleData {
                        Text("Sample data")
                            .font(.system(.caption2, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("No data yet")
                        .font(.system(.headline))
                        .foregroundStyle(.white)
                    Text("Open FuelForm to sync today")
                        .font(.system(.footnote))
                        .foregroundStyle(secondaryText)
                }
            }
            Spacer()
            if entry.hasData {
                VStack(alignment: .leading, spacing: 8) {
                    statRow("Eaten", "\(roundedText(entry.eatenKcal)) kcal")
                    statRow("Burned", "\(roundedText(entry.burnedKcal)) kcal")
                    statRow("Target", "\(roundedText(entry.targetKcal)) kcal")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(4)
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(.caption2))
                .foregroundStyle(secondaryText)
            Text(value)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private var circularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(entry.hasData ? roundedText(entry.deficitKcal) : "—")
                    .font(.system(.title3, design: .rounded))
                    .fontWeight(.bold)
                    .foregroundStyle(lime)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(entry.hasData ? (entry.isSampleData ? "sample" : zoneWord) : "no data")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(2)
        }
    }

    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 1) {
            if entry.hasData {
                Text("\(roundedText(entry.deficitKcal)) kcal \(zoneWord)")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(lime)
                    .lineLimit(1)
                Text("\(roundedText(entry.eatenKcal)) eaten · \(roundedText(entry.burnedKcal)) burned\(entry.isSampleData ? " · Sample data" : "")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("No data yet")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundStyle(lime)
                    .lineLimit(1)
                Text("Open FuelForm to see today's deficit")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inlineView: some View {
        Text(entry.hasData
             ? "\(roundedText(entry.deficitKcal)) kcal \(zoneWord) today\(entry.isSampleData ? " (sample data)" : "")"
             : "FuelForm: no data yet")
    }
}

// MARK: - Widget

struct DeficitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DeficitWidget",
                            provider: DeficitTimelineProvider()) { entry in
            DeficitWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's Deficit")
        .description("Your calorie deficit so far today.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular,
                            .accessoryInline])
    }
}

@main
struct FuelFormPhoneWidgetsBundle: WidgetBundle {
    var body: some Widget {
        DeficitWidget()
    }
}
