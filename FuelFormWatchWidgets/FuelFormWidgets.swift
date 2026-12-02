import SwiftUI
import WidgetKit

/// FuelForm complications (watchOS widget extension).
///
/// Self-contained: values come only from the app group
/// "group.com.fuelform.app", written by the watch app when the phone
/// sends new nutrition totals. Keys: ff.caloriesLeft, ff.proteinLeft,
/// ff.caloriesGoal, ff.proteinGoal.

// MARK: - Shared

private let appGroupSuiteName = "group.com.fuelform.app"
private let lime = Color(red: 0.639, green: 0.902, blue: 0.212)

private func storedValue(forKey key: String) -> Double {
    guard let defaults = UserDefaults(suiteName: appGroupSuiteName) else { return 0 }
    return defaults.double(forKey: key)
}

private func hasStoredValue(forKey key: String) -> Bool {
    guard let defaults = UserDefaults(suiteName: appGroupSuiteName) else { return false }
    return defaults.object(forKey: key) != nil
}

// MARK: - Timeline entry

struct FuelFormEntry: TimelineEntry {
    let date: Date
    let caloriesLeft: Double
    let proteinLeft: Double
    let caloriesGoal: Double
    let proteinGoal: Double
    /// False until the phone/watch has written real values at least
    /// once. A fresh install (or a cleared account) must render
    /// "no data", never a fake-looking "0 left".
    let hasData: Bool

    /// Gallery/preview only — WidgetKit shows this in the widget
    /// gallery, never on a real watch face.
    static var placeholder: FuelFormEntry {
        FuelFormEntry(date: Date(), caloriesLeft: 850, proteinLeft: 62,
                      caloriesGoal: 2200, proteinGoal: 160, hasData: true)
    }

    static func current() -> FuelFormEntry {
        FuelFormEntry(date: Date(),
                      caloriesLeft: storedValue(forKey: "ff.caloriesLeft"),
                      proteinLeft: storedValue(forKey: "ff.proteinLeft"),
                      caloriesGoal: storedValue(forKey: "ff.caloriesGoal"),
                      proteinGoal: storedValue(forKey: "ff.proteinGoal"),
                      hasData: hasStoredValue(forKey: "ff.caloriesLeft")
                            || hasStoredValue(forKey: "ff.proteinLeft"))
    }
}

// MARK: - Timeline provider

struct FuelFormTimelineProvider: TimelineProvider {

    func placeholder(in context: Context) -> FuelFormEntry {
        FuelFormEntry.placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (FuelFormEntry) -> Void) {
        if context.isPreview {
            completion(FuelFormEntry.placeholder)
        } else {
            completion(FuelFormEntry.current())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FuelFormEntry>) -> Void) {
        let entry = FuelFormEntry.current()
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: entry.date) ?? entry.date
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - Calories left views

struct CaloriesLeftWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FuelFormEntry

    var body: some View {
        switch family {
        case .accessoryRectangular:
            rectangularView
        default:
            circularView
        }
    }

    private var circularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(entry.hasData ? "\(Int(entry.caloriesLeft.rounded()))" : "—")
                    .font(.system(.title3, design: .rounded))
                    .fontWeight(.bold)
                    .foregroundStyle(lime)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(entry.hasData ? "kcal left" : "no data")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(2)
        }
    }

    private var rectangularView: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(entry.hasData ? "\(Int(entry.caloriesLeft.rounded())) left" : "No data yet")
                        .font(.headline)
                        .fontWeight(.bold)
                        .foregroundStyle(lime)
                        .lineLimit(1)
                    Text("kcal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if !entry.hasData {
                    Text("Open FuelForm to sync today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if entry.caloriesGoal > 0 {
                    Text("of \(Int(entry.caloriesGoal.rounded())) kcal goal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Calories remaining today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Protein left view

struct ProteinLeftWidgetView: View {
    let entry: FuelFormEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(entry.hasData ? "\(Int(entry.proteinLeft.rounded()))" : "—")
                    .font(.system(.title3, design: .rounded))
                    .fontWeight(.bold)
                    .foregroundStyle(lime)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(entry.hasData ? "g protein" : "no data")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(2)
        }
    }
}

// MARK: - Widgets

struct CaloriesLeftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CaloriesLeftWidget",
                            provider: FuelFormTimelineProvider()) { entry in
            CaloriesLeftWidgetView(entry: entry)
        }
        .configurationDisplayName("Calories Left")
        .description("Calories remaining today.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

struct ProteinLeftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ProteinLeftWidget",
                            provider: FuelFormTimelineProvider()) { entry in
            ProteinLeftWidgetView(entry: entry)
        }
        .configurationDisplayName("Protein Left")
        .description("Protein remaining today.")
        .supportedFamilies([.accessoryCircular])
    }
}

// MARK: - Widget bundle

@main
struct FuelFormWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CaloriesLeftWidget()
        ProteinLeftWidget()
    }
}
