import Foundation
import MetricKit

enum CrashLogStore {
    static let directoryName = "CrashDiagnostics"
    static let filePrefix = "diagnostic-"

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
