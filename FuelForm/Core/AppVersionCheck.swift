import Foundation
import SwiftUI

/// A newer version is available on the App Store.
public struct AppUpdateInfo: Equatable, Identifiable {
    public let storeVersion: String
    public let storeURL: URL
    public var id: String { storeVersion }
}

/// Checks the App Store lookup for this bundle ID and reports when
/// the store version is newer than the running build.
///
/// Deliberate no-ops (returns nil, shows nothing):
/// - TestFlight and debug builds (sandbox receipt): beta users are
///   on their own update channel, and prompting them to "update" to
///   an older store build would be wrong.
/// - Simulator and other receipt-less builds.
/// - XCTest launches.
/// - Offline or any lookup failure: a version check must never
///   surface an error to the user.
/// - The store version is not actually newer (string compare is
///   numeric per component, so 1.10 > 1.9).
public enum AppVersionChecker {

    public static let bundleID = "com.fuelformapp.app"

    private static let lastPromptKey = "ff.versionCheck.lastPromptDate"
    /// At most one prompt a week, however often the app launches.
    public static let minimumDaysBetweenPrompts = 7

    /// True when this build did not come from the App Store
    /// (TestFlight, debug, simulator, CI). Version prompts are
    /// meaningless for all of them.
    public static var isStoreBuild: Bool {
        guard let receipt = Bundle.main.appStoreReceiptURL,
              receipt.lastPathComponent == "receipt" else { return false }
        // The simulator reports a receipt URL even though no
        // receipt file exists there; only a real file counts.
        return FileManager.default.fileExists(atPath: receipt.path)
    }

    public static func check(session: URLSession = .shared) async -> AppUpdateInfo? {
        guard isStoreBuild, !FuelFormApp.isRunningTests else { return nil }
        guard let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: "US"),
        ]
        guard let url = components?.url else { return nil }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = payload["results"] as? [[String: Any]],
              let first = results.first,
              let storeVersion = first["version"] as? String,
              let storeURLString = first["trackViewUrl"] as? String,
              let storeURL = URL(string: storeURLString)
        else { return nil }
        guard isVersion(storeVersion, newerThan: current) else { return nil }
        return AppUpdateInfo(storeVersion: storeVersion, storeURL: storeURL)
    }

    /// Numeric per-component comparison: "1.10.0" is newer than
    /// "1.9.0"; missing components count as zero.
    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Whether enough time has passed since the last prompt. The
    /// prompt date is recorded when a prompt is shown, not when the
    /// check runs, so checks stay free to run on every launch.
    public static func shouldPrompt(now: Date = Date(),
                                    defaults: UserDefaults = .standard) -> Bool {
        guard let last = defaults.object(forKey: lastPromptKey) as? Date else { return true }
        let days = Calendar.current.dateComponents([.day], from: last, to: now).day ?? 0
        return days >= minimumDaysBetweenPrompts
    }

    public static func recordPromptShown(now: Date = Date(),
                                         defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: lastPromptKey)
    }
}

/// The update prompt itself: what is new is one tap away, and "Not
/// now" is a full-size, equal-weight choice — never a dark pattern.
public struct UpdateAvailableView: View {
    let info: AppUpdateInfo
    /// Display pieces keep their design sizes and scale with
    /// Dynamic Type relative to a text style (A29).
    @ScaledMetric(relativeTo: .largeTitle) private var headerIconSize: CGFloat = 40
    @ScaledMetric(relativeTo: .title2) private var headlineSize: CGFloat = 24
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    public init(info: AppUpdateInfo) {
        self.info = info
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: headerIconSize))
                .foregroundStyle(Color.ffAccent)
                .accessibilityHidden(true)
            Text("A new version of FuelForm is available")
                .font(.system(size: headlineSize, weight: .bold))
                .foregroundStyle(Color.ffTextPrimary)
            Text("Version \(info.storeVersion) is on the App Store. Updates bring fixes and improvements, and your data comes along untouched.")
                .font(.ff(.callout))
                .foregroundStyle(Color.ffTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            FFPrimaryButton(title: "Update on the App Store") {
                openURL(info.storeURL)
                dismiss()
            }
            Button {
                dismiss()
            } label: {
                Text("Not now")
                    .font(.ff(.body, weight: .medium))
                    .foregroundStyle(Color.ffTextSecondary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ffScreen()
    }
}

public extension View {
    /// Attach to the root view: runs one lookup per appearance and
    /// presents UpdateAvailableView at most once a week, only on
    /// App Store builds. See AppVersionChecker for the no-op cases.
    func ffUpdateCheck() -> some View {
        modifier(UpdateCheckModifier())
    }
}

private struct UpdateCheckModifier: ViewModifier {
    @State private var update: AppUpdateInfo?

    func body(content: Content) -> some View {
        content
            .task {
                guard AppVersionChecker.shouldPrompt(),
                      let info = await AppVersionChecker.check() else { return }
                AppVersionChecker.recordPromptShown()
                update = info
            }
            .sheet(item: $update) { info in
                UpdateAvailableView(info: info)
                    .presentationDetents([.medium])
            }
    }
}
