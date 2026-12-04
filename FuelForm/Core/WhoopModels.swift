import Foundation

// MARK: - WHOOP API v2 models
//
// Decodable structs for the WHOOP Developer API v2
// (https://developer.whoop.com). Collection endpoints wrap records as
// { "records": [...], "next_token": "..." } and use snake_case keys.
//
// Corrupt-data tolerance: collection decoding is LOSSY (see WhoopPage).
// One malformed record never fails a whole page — it is skipped.
// Numeric sanity is NOT enforced here: negative or absurd kilojoules
// (the mock server deliberately serves some) decode as-is; clamping
// happens later in the app's reconciliation layer, not at decode time.
//
// All `score` objects are optional: unscored records
// (score_state PENDING_SCORE / UNSCORABLE) carry a null score.

// MARK: Flexible decoding helpers

/// Shared JSONDecoder configured for WHOOP payloads: ISO-8601 dates
/// with or without fractional seconds.
public enum WhoopJSON {
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = WhoopDateParser.date(from: string) { return date }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Invalid ISO-8601 date: \(string)")
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

/// Parses ISO-8601 timestamps with or without fractional seconds,
/// e.g. "2026-09-03T04:31:12.123Z" and "2026-09-03T04:31:12Z",
/// including numeric offsets such as "+05:00".
public enum WhoopDateParser {
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    public static func date(from string: String) -> Date? {
        fractionalFormatter.date(from: string) ?? plainFormatter.date(from: string)
    }

    /// Formats a date the way WHOOP expects in `start` / `end` query
    /// parameters.
    public static func string(from date: Date) -> String {
        fractionalFormatter.string(from: date)
    }
}

extension KeyedDecodingContainer {
    /// Decodes a Double that WHOOP may send as an integer literal
    /// (e.g. "recovery_score": 67, "resting_heart_rate": 54,
    /// "spo2_percentage": 98) or as a fractional number
    /// (e.g. "hrv_rmssd_milli": 82.5). A plain Double decode throws on
    /// integer literals only on some platforms, so accept both.
    func decodeFlexibleDouble(forKey key: Key) throws -> Double {
        if let value = try? decode(Double.self, forKey: key) { return value }
        let intValue = try decode(Int.self, forKey: key)
        return Double(intValue)
    }
}

// MARK: Lossy collection page

/// Wrapper that drops elements which fail to decode instead of
/// failing the whole array.
private struct LossyElement<Element: Decodable>: Decodable {
    let value: Element?
    init(from decoder: Decoder) throws {
        value = try? Element(from: decoder)
    }
}

/// One page of a WHOOP collection response:
/// { "records": [...], "next_token": "..." }.
/// Records decode element-wise; malformed records are skipped.
public struct WhoopPage<Element: Decodable & Equatable>: Decodable, Equatable {
    public let records: [Element]
    public let nextToken: String?

    private enum CodingKeys: String, CodingKey {
        case records
        case nextToken = "next_token"
    }

    public init(records: [Element], nextToken: String?) {
        self.records = records
        self.nextToken = nextToken
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lossy = try container.decode([LossyElement<Element>].self, forKey: .records)
        records = lossy.compactMap(\.value)
        nextToken = try container.decodeIfPresent(String.self, forKey: .nextToken)
    }
}

// MARK: - Cycle

public struct WhoopCycle: Decodable, Equatable {
    public let id: Int
    public let userId: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let start: Date
    public let end: Date?
    public let timezoneOffset: String
    /// "SCORED", "PENDING_SCORE", or "UNSCORABLE".
    public let scoreState: String
    public let score: CycleScore?

    private enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case start, end
        case timezoneOffset = "timezone_offset"
        case scoreState = "score_state"
        case score
    }

    public init(id: Int, userId: Int, createdAt: Date, updatedAt: Date,
                start: Date, end: Date?, timezoneOffset: String,
                scoreState: String, score: CycleScore?) {
        self.id = id
        self.userId = userId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.start = start
        self.end = end
        self.timezoneOffset = timezoneOffset
        self.scoreState = scoreState
        self.score = score
    }

    /// Energy for the day in kcal, converted from the cycle's
    /// kilojoules. Nil when the cycle has no score yet — unscored
    /// days contribute no energy figure. Also nil for corrupt
    /// kilojoules (zero, negative, or absurd): the same (0, 40000]
    /// sanity rule WhoopDay.kcal applies, enforced here too so no
    /// consumer of the API bundle can receive a negative or absurd
    /// burn figure. The raw value stays on the score itself for the
    /// developer debug view.
    public var kcal: Double? {
        score.flatMap { s in
            (s.kilojoules > 0 && s.kilojoules <= 40000)
                ? Reconciliation.kilojoulesToKcal(s.kilojoules)
                : nil
        }
    }

    /// Fraction of the day (0...1) covered by hours WHOOP actually
    /// scored — the scored span ÷ 24 (D4, Dec 3, 2026; audit A32).
    ///
    /// This replaces the old "cycle span ÷ 24" coverage, which counted
    /// time WHOOP had not scored yet and so almost never let Smart
    /// Blend's Watch gap-fill engage. The rules:
    ///  - An unscored cycle (no score, or score_state other than
    ///    "SCORED") covers nothing: 0.
    ///  - A closed cycle is scored over its span, start to end.
    ///  - A still-open cycle is scored only up to its last update
    ///    (`updatedAt`): hours since then are unscored, so a stale
    ///    in-progress total cannot inflate coverage as the day goes
    ///    on — its coverage freezes at the last score.
    ///  - The scored span never extends past `now`.
    public func scoredCoverageFraction(now: Date) -> Double {
        guard scoreState == "SCORED", score != nil else { return 0 }
        let scoredEnd = min(end ?? updatedAt, now)
        let scoredHours = scoredEnd.timeIntervalSince(start) / 3600
        return min(1, max(0, scoredHours / 24))
    }
}

public struct CycleScore: Decodable, Equatable {
    public let strain: Double
    public let kilojoules: Double
    public let averageHeartRate: Int
    public let maxHeartRate: Int

    private enum CodingKeys: String, CodingKey {
        case strain, kilojoules
        // The mock server spells the energy field "kilojoule"
        // (singular); the live API uses "kilojoules". Accept both —
        // same dual-spelling tolerance as WorkoutScore's zone keys.
        case kilojoule
        case averageHeartRate = "average_heart_rate"
        case maxHeartRate = "max_heart_rate"
    }

    public init(strain: Double, kilojoules: Double,
                averageHeartRate: Int, maxHeartRate: Int) {
        self.strain = strain
        self.kilojoules = kilojoules
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        strain = try container.decodeFlexibleDouble(forKey: .strain)
        if container.contains(.kilojoules) {
            kilojoules = try container.decodeFlexibleDouble(forKey: .kilojoules)
        } else {
            kilojoules = try container.decodeFlexibleDouble(forKey: .kilojoule)
        }
        averageHeartRate = try container.decode(Int.self, forKey: .averageHeartRate)
        maxHeartRate = try container.decode(Int.self, forKey: .maxHeartRate)
    }
}

// MARK: - Recovery

public struct WhoopRecovery: Decodable, Equatable {
    public let cycleId: Int
    public let sleepId: String
    public let userId: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let scoreState: String
    public let score: RecoveryScore?

    private enum CodingKeys: String, CodingKey {
        case cycleId = "cycle_id"
        case sleepId = "sleep_id"
        case userId = "user_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case scoreState = "score_state"
        case score
    }

    public init(cycleId: Int, sleepId: String, userId: Int,
                createdAt: Date, updatedAt: Date, scoreState: String,
                score: RecoveryScore?) {
        self.cycleId = cycleId
        self.sleepId = sleepId
        self.userId = userId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.scoreState = scoreState
        self.score = score
    }
}

public struct RecoveryScore: Decodable, Equatable {
    public let recoveryScore: Double
    public let restingHeartRate: Double
    public let hrvRmssdMilli: Double
    public let spo2Percentage: Double
    public let skinTempCelsius: Double

    private enum CodingKeys: String, CodingKey {
        case recoveryScore = "recovery_score"
        case restingHeartRate = "resting_heart_rate"
        case hrvRmssdMilli = "hrv_rmssd_milli"
        case spo2Percentage = "spo2_percentage"
        case skinTempCelsius = "skin_temp_celsius"
    }

    public init(recoveryScore: Double, restingHeartRate: Double,
                hrvRmssdMilli: Double, spo2Percentage: Double,
                skinTempCelsius: Double) {
        self.recoveryScore = recoveryScore
        self.restingHeartRate = restingHeartRate
        self.hrvRmssdMilli = hrvRmssdMilli
        self.spo2Percentage = spo2Percentage
        self.skinTempCelsius = skinTempCelsius
    }

    // Custom decode: WHOOP sends recovery_score / resting_heart_rate /
    // spo2_percentage as integers and hrv / skin temp as fractions.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        recoveryScore = try container.decodeFlexibleDouble(forKey: .recoveryScore)
        restingHeartRate = try container.decodeFlexibleDouble(forKey: .restingHeartRate)
        hrvRmssdMilli = try container.decodeFlexibleDouble(forKey: .hrvRmssdMilli)
        spo2Percentage = try container.decodeFlexibleDouble(forKey: .spo2Percentage)
        skinTempCelsius = try container.decodeFlexibleDouble(forKey: .skinTempCelsius)
    }
}

// MARK: - Workout

public struct WhoopWorkout: Decodable, Equatable {
    /// UUID string in v2.
    public let id: String
    public let userId: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let start: Date
    public let end: Date
    public let timezoneOffset: String
    /// v2 name of the sport (e.g. "Running"); may be absent on older
    /// records, where only `sportId` is present.
    public let sportName: String?
    public let sportId: Int?
    public let scoreState: String
    public let score: WorkoutScore?

    private enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case start, end
        case timezoneOffset = "timezone_offset"
        case sportName = "sport_name"
        case sportId = "sport_id"
        case scoreState = "score_state"
        case score
    }

    public init(id: String, userId: Int, createdAt: Date, updatedAt: Date,
                start: Date, end: Date, timezoneOffset: String,
                sportName: String?, sportId: Int?, scoreState: String,
                score: WorkoutScore?) {
        self.id = id
        self.userId = userId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.start = start
        self.end = end
        self.timezoneOffset = timezoneOffset
        self.sportName = sportName
        self.sportId = sportId
        self.scoreState = scoreState
        self.score = score
    }
}

public struct WorkoutScore: Decodable, Equatable {
    public let strain: Double
    public let kilojoules: Double
    public let averageHeartRate: Int
    public let maxHeartRate: Int
    /// Raw heart-rate zone durations in milliseconds, keyed by WHOOP's
    /// zone names (e.g. "zone_zero_milli" … "zone_five_milli"). Kept
    /// raw: zone semantics are a display concern, not a model concern.
    public let zoneDurations: [String: Int]

    private enum CodingKeys: String, CodingKey {
        case strain, kilojoules
        // Singular spelling served by the mock; see CycleScore.
        case kilojoule
        case averageHeartRate = "average_heart_rate"
        case maxHeartRate = "max_heart_rate"
        case zoneDuration = "zone_duration"
        case zoneDurations = "zone_durations"
    }

    public init(strain: Double, kilojoules: Double, averageHeartRate: Int,
                maxHeartRate: Int, zoneDurations: [String: Int]) {
        self.strain = strain
        self.kilojoules = kilojoules
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
        self.zoneDurations = zoneDurations
    }

    // WHOOP v2 names this field "zone_duration" in the current
    // OpenAPI spec; some payloads use "zone_durations". Accept both.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        strain = try container.decodeFlexibleDouble(forKey: .strain)
        if container.contains(.kilojoules) {
            kilojoules = try container.decodeFlexibleDouble(forKey: .kilojoules)
        } else {
            kilojoules = try container.decodeFlexibleDouble(forKey: .kilojoule)
        }
        averageHeartRate = try container.decode(Int.self, forKey: .averageHeartRate)
        maxHeartRate = try container.decode(Int.self, forKey: .maxHeartRate)
        if let zones = try container.decodeIfPresent([String: Int].self, forKey: .zoneDuration) {
            zoneDurations = zones
        } else if let zones = try container.decodeIfPresent([String: Int].self, forKey: .zoneDurations) {
            zoneDurations = zones
        } else {
            zoneDurations = [:]
        }
    }
}

// MARK: - Sleep

public struct WhoopSleep: Decodable, Equatable {
    /// UUID string in v2.
    public let id: String
    public let cycleId: Int?
    public let userId: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let start: Date
    public let end: Date
    public let timezoneOffset: String
    public let nap: Bool
    public let scoreState: String
    public let score: SleepScore?

    private enum CodingKeys: String, CodingKey {
        case id
        case cycleId = "cycle_id"
        case userId = "user_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case start, end
        case timezoneOffset = "timezone_offset"
        case nap
        case scoreState = "score_state"
        case score
    }

    public init(id: String, cycleId: Int?, userId: Int, createdAt: Date,
                updatedAt: Date, start: Date, end: Date,
                timezoneOffset: String, nap: Bool, scoreState: String,
                score: SleepScore?) {
        self.id = id
        self.cycleId = cycleId
        self.userId = userId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.start = start
        self.end = end
        self.timezoneOffset = timezoneOffset
        self.nap = nap
        self.scoreState = scoreState
        self.score = score
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        cycleId = try container.decodeIfPresent(Int.self, forKey: .cycleId)
        userId = try container.decode(Int.self, forKey: .userId)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        start = try container.decode(Date.self, forKey: .start)
        end = try container.decode(Date.self, forKey: .end)
        timezoneOffset = try container.decode(String.self, forKey: .timezoneOffset)
        nap = try container.decodeIfPresent(Bool.self, forKey: .nap) ?? false
        scoreState = try container.decode(String.self, forKey: .scoreState)
        score = try container.decodeIfPresent(SleepScore.self, forKey: .score)
    }

    /// Hours actually asleep (light + slow-wave + REM), excluding
    /// awake and in-bed-but-not-asleep time. Nil when unscored.
    public var totalSleepHours: Double? {
        guard let stage = score?.stageSummary else { return nil }
        let asleepMilli = stage.totalLightSleepTimeMilli
            + stage.totalSlowWaveSleepTimeMilli
            + stage.totalRemSleepTimeMilli
        return Double(asleepMilli) / 3_600_000.0
    }
}

public struct SleepScore: Decodable, Equatable {
    public let stageSummary: SleepStageSummary
    public let sleepNeeded: SleepNeeded?
    public let respiratoryRate: Double
    public let sleepPerformancePercentage: Double
    public let sleepEfficiencyPercentage: Double

    private enum CodingKeys: String, CodingKey {
        case stageSummary = "stage_summary"
        case sleepNeeded = "sleep_needed"
        case respiratoryRate = "respiratory_rate"
        case sleepPerformancePercentage = "sleep_performance_percentage"
        case sleepEfficiencyPercentage = "sleep_efficiency_percentage"
    }

    public init(stageSummary: SleepStageSummary, sleepNeeded: SleepNeeded?,
                respiratoryRate: Double, sleepPerformancePercentage: Double,
                sleepEfficiencyPercentage: Double) {
        self.stageSummary = stageSummary
        self.sleepNeeded = sleepNeeded
        self.respiratoryRate = respiratoryRate
        self.sleepPerformancePercentage = sleepPerformancePercentage
        self.sleepEfficiencyPercentage = sleepEfficiencyPercentage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stageSummary = try container.decode(SleepStageSummary.self, forKey: .stageSummary)
        sleepNeeded = try container.decodeIfPresent(SleepNeeded.self, forKey: .sleepNeeded)
        respiratoryRate = try container.decodeFlexibleDouble(forKey: .respiratoryRate)
        sleepPerformancePercentage = try container.decodeFlexibleDouble(forKey: .sleepPerformancePercentage)
        sleepEfficiencyPercentage = try container.decodeFlexibleDouble(forKey: .sleepEfficiencyPercentage)
    }
}

public struct SleepStageSummary: Decodable, Equatable {
    public let totalInBedTimeMilli: Int
    public let totalAwakeTimeMilli: Int
    public let totalNoDataTimeMilli: Int
    public let totalLightSleepTimeMilli: Int
    public let totalSlowWaveSleepTimeMilli: Int
    public let totalRemSleepTimeMilli: Int
    public let sleepCycleCount: Int?
    public let disturbanceCount: Int?

    private enum CodingKeys: String, CodingKey {
        case totalInBedTimeMilli = "total_in_bed_time_milli"
        case totalAwakeTimeMilli = "total_awake_time_milli"
        case totalNoDataTimeMilli = "total_no_data_time_milli"
        case totalLightSleepTimeMilli = "total_light_sleep_time_milli"
        case totalSlowWaveSleepTimeMilli = "total_slow_wave_sleep_time_milli"
        case totalRemSleepTimeMilli = "total_rem_sleep_time_milli"
        case sleepCycleCount = "sleep_cycle_count"
        case disturbanceCount = "disturbance_count"
    }

    public init(totalInBedTimeMilli: Int, totalAwakeTimeMilli: Int,
                totalNoDataTimeMilli: Int = 0, totalLightSleepTimeMilli: Int,
                totalSlowWaveSleepTimeMilli: Int, totalRemSleepTimeMilli: Int,
                sleepCycleCount: Int? = nil, disturbanceCount: Int? = nil) {
        self.totalInBedTimeMilli = totalInBedTimeMilli
        self.totalAwakeTimeMilli = totalAwakeTimeMilli
        self.totalNoDataTimeMilli = totalNoDataTimeMilli
        self.totalLightSleepTimeMilli = totalLightSleepTimeMilli
        self.totalSlowWaveSleepTimeMilli = totalSlowWaveSleepTimeMilli
        self.totalRemSleepTimeMilli = totalRemSleepTimeMilli
        self.sleepCycleCount = sleepCycleCount
        self.disturbanceCount = disturbanceCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalInBedTimeMilli = try container.decode(Int.self, forKey: .totalInBedTimeMilli)
        totalAwakeTimeMilli = try container.decode(Int.self, forKey: .totalAwakeTimeMilli)
        totalNoDataTimeMilli = try container.decodeIfPresent(Int.self, forKey: .totalNoDataTimeMilli) ?? 0
        totalLightSleepTimeMilli = try container.decode(Int.self, forKey: .totalLightSleepTimeMilli)
        totalSlowWaveSleepTimeMilli = try container.decode(Int.self, forKey: .totalSlowWaveSleepTimeMilli)
        totalRemSleepTimeMilli = try container.decode(Int.self, forKey: .totalRemSleepTimeMilli)
        sleepCycleCount = try container.decodeIfPresent(Int.self, forKey: .sleepCycleCount)
        disturbanceCount = try container.decodeIfPresent(Int.self, forKey: .disturbanceCount)
    }
}

public struct SleepNeeded: Decodable, Equatable {
    public let baselineMilli: Int
    public let needFromSleepDebtMilli: Int
    public let needFromRecentStrainMilli: Int
    public let needFromRecentNapMilli: Int

    private enum CodingKeys: String, CodingKey {
        case baselineMilli = "baseline_milli"
        case needFromSleepDebtMilli = "need_from_sleep_debt_milli"
        case needFromRecentStrainMilli = "need_from_recent_strain_milli"
        case needFromRecentNapMilli = "need_from_recent_nap_milli"
    }

    public init(baselineMilli: Int, needFromSleepDebtMilli: Int,
                needFromRecentStrainMilli: Int, needFromRecentNapMilli: Int) {
        self.baselineMilli = baselineMilli
        self.needFromSleepDebtMilli = needFromSleepDebtMilli
        self.needFromRecentStrainMilli = needFromRecentStrainMilli
        self.needFromRecentNapMilli = needFromRecentNapMilli
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baselineMilli = try container.decode(Int.self, forKey: .baselineMilli)
        needFromSleepDebtMilli = try container.decodeIfPresent(Int.self, forKey: .needFromSleepDebtMilli) ?? 0
        needFromRecentStrainMilli = try container.decodeIfPresent(Int.self, forKey: .needFromRecentStrainMilli) ?? 0
        needFromRecentNapMilli = try container.decodeIfPresent(Int.self, forKey: .needFromRecentNapMilli) ?? 0
    }
}

// MARK: - Body measurement

/// Response of GET /user/measurement/body.
public struct WhoopBody: Decodable, Equatable {
    public let heightMeter: Double
    public let weightKilogram: Double
    public let maxHeartRate: Int

    private enum CodingKeys: String, CodingKey {
        case heightMeter = "height_meter"
        case weightKilogram = "weight_kilogram"
        case maxHeartRate = "max_heart_rate"
    }

    public init(heightMeter: Double, weightKilogram: Double, maxHeartRate: Int) {
        self.heightMeter = heightMeter
        self.weightKilogram = weightKilogram
        self.maxHeartRate = maxHeartRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        heightMeter = try container.decodeFlexibleDouble(forKey: .heightMeter)
        weightKilogram = try container.decodeFlexibleDouble(forKey: .weightKilogram)
        maxHeartRate = try container.decode(Int.self, forKey: .maxHeartRate)
    }
}

// MARK: - Profile

/// Response of GET /user/profile/basic.
public struct WhoopProfile: Decodable, Equatable {
    public let userId: Int
    public let email: String
    public let firstName: String
    public let lastName: String

    private enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case email
        case firstName = "first_name"
        case lastName = "last_name"
    }

    public init(userId: Int, email: String, firstName: String, lastName: String) {
        self.userId = userId
        self.email = email
        self.firstName = firstName
        self.lastName = lastName
    }
}

// MARK: - Day bundle

/// Everything WHOOP knows about one physiological day, joined from
/// the cycle / recovery / sleep / workout collections.
public struct WhoopDayBundle: Equatable {
    /// Start of day (local calendar) of the cycle's start.
    public let date: Date
    public let cycle: WhoopCycle
    public let recovery: WhoopRecovery?
    public let sleep: WhoopSleep?
    public let workouts: [WhoopWorkout]

    public init(date: Date, cycle: WhoopCycle, recovery: WhoopRecovery?,
                sleep: WhoopSleep?, workouts: [WhoopWorkout]) {
        self.date = date
        self.cycle = cycle
        self.recovery = recovery
        self.sleep = sleep
        self.workouts = workouts
    }

    /// Day energy in kcal from the cycle score; nil when the cycle
    /// is unscored (PENDING_SCORE / UNSCORABLE).
    public var kcal: Double? { cycle.kcal }

    /// Hours asleep that night, when sleep was scored.
    public var sleepHours: Double? { sleep?.totalSleepHours }
}
