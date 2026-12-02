import Foundation

/// Parses free-text workout logs into structured exercises and sets.
///
/// Examples:
/// - "bench 185x8, 185x8, 205x5" -> Bench Press, 3 sets
/// - "squat 225x5; deadlift 405x3" -> two exercises
/// - "ran 3 miles 27 min" -> Running, one cardio set
/// - "ran 5k in 24:30" -> Running, 5 km, 1470 seconds
///
/// The parser never crashes on garbage input: anything it cannot turn into a
/// valid set lands in `ParsedWorkout.unparsedRemainder`.
public enum WorkoutParser {

    // MARK: - Public API

    /// Parses workout text assuming bare weights are pounds.
    public static func parse(_ text: String) -> ParsedWorkout {
        return parse(text, inputUnit: .lb)
    }

    /// Parses workout text. Bare weights (no explicit unit in the text) are
    /// read as `inputUnit`; weights with an explicit "lb"/"kg" keep that unit.
    public static func parse(_ text: String, inputUnit: WeightUnit) -> ParsedWorkout {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ParsedWorkout(exercises: [], totalDurationSec: nil, unparsedRemainder: "")
        }

        var exercises: [ParsedExercise] = []
        var remainder: [String] = []
        var builder = ExerciseBuilder()

        func flush() {
            if let exercise = builder.build() {
                exercises.append(exercise)
            } else if builder.hasContent {
                let raw = builder.rawText
                if !raw.isEmpty { remainder.append(raw) }
            }
            builder = ExerciseBuilder()
        }

        for rawPiece in splitPieces(trimmed) {
            let piece = rawPiece.trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.isEmpty { continue }
            guard piece.contains(where: { $0.isLetter || $0.isNumber }) else {
                remainder.append(piece)
                continue
            }
            let lowered = piece.lowercased()
            let isSetFragment = lowered.hasPrefix("x")
                || lowered.hasPrefix("×")
                || lowered.hasPrefix("rpe")
                || (piece.first.map { !$0.isLetter } ?? false)
            if isSetFragment {
                // A set fragment (starts with a number, "x8", "rpe 8", ...):
                // it belongs to the exercise currently being built.
                if builder.hasName {
                    builder.addRaw(piece)
                    processChunk(piece, builder: builder, inputUnit: inputUnit)
                } else {
                    remainder.append(piece)
                }
            } else {
                // Starts with words: a new exercise name plus maybe a first set.
                let (namePhrase, rest) = splitName(from: piece)
                flush()
                builder.start(namePhrase: namePhrase, raw: piece)
                if !rest.isEmpty {
                    processChunk(rest, builder: builder, inputUnit: inputUnit)
                }
            }
        }
        flush()

        var totalDuration: Double? = nil
        var durationSum = 0.0
        var sawDuration = false
        for exercise in exercises {
            for set in exercise.sets {
                if let d = set.durationSec {
                    durationSum += d
                    sawDuration = true
                }
            }
        }
        if sawDuration { totalDuration = durationSum }

        return ParsedWorkout(
            exercises: exercises,
            totalDurationSec: totalDuration,
            unparsedRemainder: remainder.joined(separator: "; ")
        )
    }

    // MARK: - Piece splitting

    /// Splits raw text into pieces: exercises are separated by ";" or
    /// newlines, sets and exercises by commas and the word "then".
    private static func splitPieces(_ text: String) -> [String] {
        var pieces: [String] = []
        let majorChunks = text.components(separatedBy: CharacterSet(charactersIn: ";\n"))
        for chunk in majorChunks {
            for thenPart in splitOnThen(chunk) {
                pieces.append(contentsOf: thenPart.components(separatedBy: ","))
            }
        }
        return pieces
    }

    private static func splitOnThen(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "\\bthen\\b", options: [.caseInsensitive]) else {
            return [text]
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        if matches.isEmpty { return [text] }
        var parts: [String] = []
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                parts.append(nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < nsText.length {
            parts.append(nsText.substring(from: cursor))
        }
        return parts
    }

    /// Splits a piece like "bench press 185x8" into ("bench press", "185x8").
    /// The name is the leading run of word tokens; scanning stops at the first
    /// token containing a digit or a standalone "x".
    private static func splitName(from piece: String) -> (name: String, rest: String) {
        let tokens = piece.split(separator: " ", omittingEmptySubsequences: true)
        var nameTokens: [Substring] = []
        for token in tokens {
            let lower = token.lowercased()
            if lower == "x" || lower == "×" { break }
            if token.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }) {
                nameTokens.append(token)
            } else {
                break
            }
        }
        let name = nameTokens.joined(separator: " ")
        let rest = tokens.dropFirst(nameTokens.count).joined(separator: " ")
        return (name, rest)
    }

    // MARK: - Exercise name normalization

    private static let aliases: [String: String] = [
        "bench": "Bench Press",
        "bench press": "Bench Press",
        "squat": "Squat",
        "squats": "Squat",
        "deadlift": "Deadlift",
        "deadlifts": "Deadlift",
        "ohp": "Overhead Press",
        "overhead press": "Overhead Press",
        "shoulder press": "Overhead Press",
        "row": "Barbell Row",
        "rows": "Barbell Row",
        "barbell row": "Barbell Row",
        "pullup": "Pull-Up",
        "pullups": "Pull-Up",
        "pull-up": "Pull-Up",
        "pull-ups": "Pull-Up",
        "pull up": "Pull-Up",
        "curl": "Bicep Curl",
        "curls": "Bicep Curl",
        "bicep curl": "Bicep Curl",
        "bicep curls": "Bicep Curl",
        "run": "Running",
        "ran": "Running",
        "runs": "Running",
        "running": "Running",
        "cycle": "Cycling",
        "cycled": "Cycling",
        "cycling": "Cycling",
        "bike": "Cycling",
        "biked": "Cycling",
        "biking": "Cycling",
        "swim": "Swimming",
        "swam": "Swimming",
        "swimming": "Swimming",
    ]

    private static let cardioNames: Set<String> = ["Running", "Cycling", "Swimming"]

    private static func normalizeName(_ raw: String) -> String {
        let lowered = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lowered.isEmpty { return "" }
        if let hit = aliases[lowered] { return hit }
        // Longest alias that starts the phrase, e.g. "bench press close grip".
        let keysLongestFirst = aliases.keys.sorted { $0.count > $1.count }
        for key in keysLongestFirst {
            if lowered == key || lowered.hasPrefix(key + " ") {
                if let hit = aliases[key] { return hit }
            }
        }
        // First-word alias, e.g. "squat jumps" -> Squat.
        if let first = lowered.split(separator: " ").first, let hit = aliases[String(first)] {
            return hit
        }
        // Unknown name: keep the user's words, title-cased.
        return lowered
            .split(separator: " ")
            .map { titleCaseWord($0) }
            .joined(separator: " ")
    }

    private static func titleCaseWord(_ word: Substring) -> String {
        return word
            .split(separator: "-", omittingEmptySubsequences: false)
            .map { part -> String in
                guard let first = part.first else { return "" }
                return String(first).uppercased() + String(part.dropFirst())
            }
            .joined(separator: "-")
    }

    // MARK: - Chunk processing

    /// Routes one set-sized chunk of text to the builder: strength set,
    /// bodyweight set, or cardio data. Unrecognized chunks are ignored here;
    /// if the whole exercise ends up with no sets, its raw text is reported
    /// as unparsed remainder by the caller.
    private static func processChunk(_ chunk: String, builder: ExerciseBuilder, inputUnit: WeightUnit) {
        var working = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty { return }

        // Pull out an RPE marker ("@8" or "rpe 8") if present.
        var rpe: Double? = nil
        if let found = findRPE(in: working) {
            rpe = found.value
            working.removeSubrange(found.range)
            working = working.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if working.isEmpty {
            // The chunk was only an RPE marker: attach it to the last set.
            if let value = rpe, !builder.strengthSets.isEmpty {
                builder.strengthSets[builder.strengthSets.count - 1].rpe = value
            }
            return
        }

        // Strength sets: "185x8", "60 kg x 10", ...
        let strengthSets = parseStrengthSets(working, inputUnit: inputUnit)
        if !strengthSets.isEmpty {
            for var set in strengthSets {
                if set.rpe == nil { set.rpe = rpe }
                builder.strengthSets.append(set)
            }
            return
        }

        // Bodyweight set: "x10", "x 12".
        if let reps = parseRepsOnly(working) {
            var set = ParsedSet()
            set.reps = reps
            set.rpe = rpe
            builder.strengthSets.append(set)
            return
        }

        // Cardio data: distance and/or duration, merged into one set.
        let distance = parseDistanceKm(working)
        let duration = parseDuration(working)
        var merged = builder.cardioSet ?? ParsedSet()
        var mergedAnything = false
        if let d = distance, d > 0, d <= 1000 {
            merged.distanceKm = d
            mergedAnything = true
        }
        if let t = duration, t > 0, t <= 86400 {
            merged.durationSec = t
            mergedAnything = true
        }
        if mergedAnything {
            if merged.rpe == nil { merged.rpe = rpe }
            builder.cardioSet = merged
        }
    }

    // MARK: - Set parsing

    /// Finds every "weight x reps" set in the text and converts weights to kg.
    /// Sets with negative, zero, or absurd values are rejected.
    private static func parseStrengthSets(_ text: String, inputUnit: WeightUnit) -> [ParsedSet] {
        guard let regex = try? NSRegularExpression(
            pattern: "(\\d+(?:\\.\\d+)?)\\s*(lbs?|kg)?\\s*[x×]\\s*(\\d+)",
            options: [.caseInsensitive]
        ) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var sets: [ParsedSet] = []
        for match in matches {
            // Reject a match that is really the tail of a negative number
            // or a longer decimal, e.g. "-185x8".
            if match.range.location > 0 {
                let prev = nsText.substring(with: NSRange(location: match.range.location - 1, length: 1))
                if prev == "-" || prev == "." { continue }
            }
            let weightText = nsText.substring(with: match.range(at: 1))
            let repsText = nsText.substring(with: match.range(at: 3))
            guard let weightValue = Double(weightText), let reps = Int(repsText) else { continue }
            var unit = inputUnit
            if match.range(at: 2).location != NSNotFound {
                let unitText = nsText.substring(with: match.range(at: 2)).lowercased()
                if unitText == "kg" { unit = .kg } else { unit = .lb }
            }
            let weightKg = (unit == .kg) ? weightValue : weightValue * 0.45359237
            guard reps >= 1, reps <= 1000 else { continue }
            guard weightKg > 0, weightKg <= 2000 else { continue }
            var set = ParsedSet()
            set.reps = reps
            set.weightKg = weightKg
            sets.append(set)
        }
        return sets
    }

    /// Parses a bodyweight set like "x10". Returns nil when there is no match
    /// or the rep count is out of range.
    private static func parseRepsOnly(_ text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "[x×]\\s*(\\d+)", options: [.caseInsensitive]) else {
            return nil
        }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }
        // Reject an "x8" that is really the tail of a weight set this parser
        // already refused, e.g. "-185x8" or "99999x8": the x must not be
        // preceded by a digit, a decimal point, or a minus sign.
        if match.range.location > 0 {
            let prev = nsText.substring(with: NSRange(location: match.range.location - 1, length: 1))
            if prev == "-" || prev == "." || Int(prev) != nil { return nil }
        }
        guard let reps = Int(nsText.substring(with: match.range(at: 1))) else { return nil }
        guard reps >= 1, reps <= 1000 else { return nil }
        return reps
    }

    /// Finds an RPE marker: "@8", "@ 8.5", "rpe 8". Values outside 1...10 are
    /// stripped but not used.
    private static func findRPE(in text: String) -> (value: Double?, range: Range<String.Index>)? {
        guard let regex = try? NSRegularExpression(
            pattern: "(?:@|\\brpe)\\s*(\\d+(?:\\.\\d+)?)",
            options: [.caseInsensitive]
        ) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }
        guard let range = Range(match.range, in: text) else { return nil }
        var value: Double? = nil
        if let parsed = Double(nsText.substring(with: match.range(at: 1))), parsed > 0, parsed <= 10 {
            value = parsed
        }
        return (value, range)
    }

    // MARK: - Cardio parsing

    /// Parses a distance in miles/mi/km/k and returns kilometers.
    private static func parseDistanceKm(_ text: String) -> Double? {
        guard let regex = try? NSRegularExpression(
            pattern: "(\\d+(?:\\.\\d+)?)\\s*(miles?|mi|km|k)\\b",
            options: [.caseInsensitive]
        ) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }
        guard let value = Double(nsText.substring(with: match.range(at: 1))) else { return nil }
        let unit = nsText.substring(with: match.range(at: 2)).lowercased()
        if unit == "km" || unit == "k" {
            return value
        }
        return value * 1.609344 // miles -> km
    }

    /// Parses a duration: "24:30" (mm:ss), "1:02:30" (hh:mm:ss), "27 min",
    /// "1h 30m", "45 sec". Returns seconds.
    private static func parseDuration(_ text: String) -> Double? {
        // Colon formats first.
        if let colon = try? NSRegularExpression(pattern: "(\\d+):(\\d{2})(?::(\\d{2}))?") {
            let nsText = text as NSString
            if let match = colon.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) {
                guard let first = Double(nsText.substring(with: match.range(at: 1))),
                      let second = Double(nsText.substring(with: match.range(at: 2))) else {
                    return nil
                }
                if match.range(at: 3).location != NSNotFound,
                   let third = Double(nsText.substring(with: match.range(at: 3))) {
                    return first * 3600 + second * 60 + third
                }
                return first * 60 + second
            }
        }
        // Unit formats; sum whatever units are present.
        var total = 0.0
        var found = false
        let unitPatterns: [(pattern: String, multiplier: Double)] = [
            ("(\\d+(?:\\.\\d+)?)\\s*(?:hours?|hrs?|h)\\b", 3600),
            ("(\\d+(?:\\.\\d+)?)\\s*(?:minutes?|mins?|min|m)\\b", 60),
            ("(\\d+(?:\\.\\d+)?)\\s*(?:seconds?|secs?|sec|s)\\b", 1),
        ]
        let nsText = text as NSString
        for entry in unitPatterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern, options: [.caseInsensitive]) else {
                continue
            }
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
               let value = Double(nsText.substring(with: match.range(at: 1))) {
                total += value * entry.multiplier
                found = true
            }
        }
        return found ? total : nil
    }

    // MARK: - Builder

    /// Accumulates the pieces of one exercise while parsing.
    private final class ExerciseBuilder {
        var name: String = ""
        var hasName = false
        var rawParts: [String] = []
        var strengthSets: [ParsedSet] = []
        var cardioSet: ParsedSet? = nil

        var hasContent: Bool { hasName || !rawParts.isEmpty }
        var rawText: String { rawParts.joined(separator: ", ") }

        func start(namePhrase: String, raw: String) {
            name = WorkoutParser.normalizeName(namePhrase)
            hasName = true
            rawParts = [raw]
        }

        func addRaw(_ piece: String) {
            rawParts.append(piece)
        }

        func build() -> ParsedExercise? {
            guard hasName, !name.isEmpty else { return nil }
            var sets = strengthSets
            if let cardio = cardioSet { sets.append(cardio) }
            guard !sets.isEmpty else { return nil }
            let isCardio = WorkoutParser.cardioNames.contains(name)
                || (cardioSet != nil && strengthSets.isEmpty)
            return ParsedExercise(name: name, sets: sets, isCardio: isCardio)
        }
    }
}
