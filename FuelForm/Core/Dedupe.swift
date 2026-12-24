import Foundation

public struct WorkoutFingerprint: Equatable {
    /// When the workout started.
    public var start: Date
    /// How long it lasted, in seconds.
    public var durationSec: Double
    /// Workout kind, e.g. "strength" or "running".
    public var kind: String
    /// Where it came from: "watch", "health", or "manual".
    public var source: String

    public init(start: Date, durationSec: Double, kind: String, source: String) {
        self.start = start
        self.durationSec = durationSec
        self.kind = kind
        self.source = source
    }
}

/// Decides whether two workout fingerprints describe the same session.
public enum WorkoutDedupe {

    public static func isDuplicate(_ a: WorkoutFingerprint, _ b: WorkoutFingerprint) -> Bool {
        // A negative duration means corrupt data (end before start);
        // such records are never duplicates of anything.
        guard a.durationSec >= 0, b.durationSec >= 0 else { return false }
        guard a.kind.lowercased() == b.kind.lowercased() else { return false }

        let startGap = abs(a.start.timeIntervalSince(b.start))
        guard startGap <= 60 else { return false }

        if a.durationSec < 60 && b.durationSec < 60 {
            return true
        }
        let longest = max(a.durationSec, b.durationSec)
        guard longest > 0 else { return true }
        let difference = abs(a.durationSec - b.durationSec)
        return difference / longest <= 0.25
    }

    public static func preferredSource(_ a: String, _ b: String) -> String {
        return rank(a) >= rank(b) ? a : b
    }

    private static func rank(_ source: String) -> Int {
        switch source.lowercased() {
        case "watch": return 3
        case "health": return 2
        case "manual": return 1
        default: return 0
        }
    }
}
