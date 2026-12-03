import Foundation
import MetricKit

/// Crash and hang diagnostics, Apple's way: MetricKit delivers
/// MXDiagnosticPayloads (crashes, hangs, CPU exceptions) to the app
/// on a later launch. FuelForm persists each payload as a JSON file
/// in the app group container and counts them for the Profile
/// Diagnostics row, where the user can share them out. No
/// third-party SDK, no network: payloads never leave the device
/// unless the user shares them.
///
/// MetricKit only delivers on real devices (the simulator never
/// produces payloads), so on CI hardware the count simply stays 0 —
/// the store, counting, and sharing paths are unit-tested directly.
enum CrashLogStore {
    static let directoryName = "CrashDiagnostics"
    static let filePrefix = "diagnostic-"

    /// Where payload files live: the app group container when it is
    /// available, Application Support otherwise (unsigned simulator
    /// builds may not resolve the group container).
    static func directory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.fuelform.app")
            ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent(directoryName, isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func savedPayloadURLs(fileManager: FileManager = .default) -> [URL] {
        let dir = directory(fileManager: fileManager)
        let files = (try? fileManager.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix(filePrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static var count: Int { savedPayloadURLs().count }

    @discardableResult
    static func save(payloadData: Data, fileManager: FileManager = .default) -> URL? {
        let name = filePrefix + UUID().uuidString + ".json"
        let url = directory(fileManager: fileManager).appendingPathComponent(name)
        do {
            try payloadData.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }

    static func removeAll(fileManager: FileManager = .default) {
        for url in savedPayloadURLs(fileManager: fileManager) {
            try? fileManager.removeItem(at: url)
        }
    }
}

/// The MXMetricManager subscriber. Registered once at app startup;
/// deliveries arrive on a background queue, so the store is plain
/// file I/O with no shared mutable state.
final class CrashDiagnosticsSubscriber: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashDiagnosticsSubscriber()

    static func register() {
        MXMetricManager.shared.add(shared)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            CrashLogStore.save(payloadData: payload.jsonRepresentation())
        }
    }
}
