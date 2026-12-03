import Foundation
import UIKit

/// Builds the payload for an in-app bug report: a screenshot of the
/// current screen plus the facts support always asks for first —
/// device model, iOS version, and app version.
///
/// There is no FuelForm backend and no support inbox yet, so the
/// report is handed to the system share sheet and the user sends it
/// wherever they choose (Mail, Messages, Files). Nothing is sent
/// anywhere by the app itself, and nothing is collected silently:
/// the report exists only when the user creates it and shares it.
public enum BugReport {

    /// The facts attached to every report. Plain values, no
    /// identifiers: no device ID, no account label, no health data.
    public struct Context: Equatable {
        public var appVersion: String      // "1.0"
        public var appBuild: String        // "1"
        public var systemName: String      // "iOS"
        public var systemVersion: String   // "27.2"
        public var deviceModel: String     // "iPhone 17 Pro Max"
        public var deviceIdentifier: String // "iPhone18,2"

        public var versionSummary: String {
            "\(appVersion) (\(appBuild))"
        }
    }

    public static func currentContext() -> Context {
        let info = Bundle.main.infoDictionary
        let device = UIDevice.current
        let identifier = machineIdentifier()
        return Context(
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "Unknown",
            appBuild: info?["CFBundleVersion"] as? String ?? "Unknown",
            systemName: device.systemName,
            systemVersion: device.systemVersion,
            deviceModel: friendlyModelName(for: identifier),
            deviceIdentifier: identifier)
    }

    /// The plain-text body of the report, shown to the user before
    /// sharing so nothing goes out they have not seen.
    public static func reportText(context: Context, notes: String) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        FuelForm bug report

        What happened:
        \(trimmed.isEmpty ? "(no description added)" : trimmed)

        Device: \(context.deviceModel) (\(context.deviceIdentifier))
        System: \(context.systemName) \(context.systemVersion)
        App: FuelForm \(context.versionSummary)
        """
    }

    /// Captures the key window's current contents. Call this at the
    /// moment the user asks for a report (before any report UI is
    /// presented) so the image shows the screen they were looking
    /// at. Returns nil when no window is available; the report then
    /// goes out as text only.
    @MainActor
    public static func captureScreenshot() -> UIImage? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let window = scene?.windows.first(where: { $0.isKeyWindow })
                ?? scene?.windows.first else { return nil }
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        return renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }

    /// The hardware identifier ("iPhone18,2"), from uname. This is
    /// a model string, not a device identifier — it names the model
    /// line, never the individual device.
    private static func machineIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce("") { partial, element in
            guard let value = element.value as? Int8, value != 0 else { return partial }
            return partial + String(UnicodeScalar(UInt8(value)))
        }
    }

    /// Friendly names for recent model lines. Unknown identifiers
    /// fall back to the raw identifier, which still tells support
    /// exactly which hardware it is.
    private static func friendlyModelName(for identifier: String) -> String {
        let known: [String: String] = [
            "iPhone18,1": "iPhone 17 Pro",
            "iPhone18,2": "iPhone 17 Pro Max",
            "iPhone18,3": "iPhone 17",
            "iPhone18,4": "iPhone Air",
            "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16",
            "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e",
            "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus",
            "iPhone14,7": "iPhone 14",
            "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro",
            "iPhone15,3": "iPhone 14 Pro Max",
        ]
        if let name = known[identifier] { return name }
        if identifier.hasPrefix("iPhone") { return "iPhone" }
        if identifier.hasPrefix("iPad") { return "iPad" }
        if identifier.hasPrefix("x86_64") || identifier.hasPrefix("arm64") {
            return "Simulator"
        }
        return identifier
    }
}
