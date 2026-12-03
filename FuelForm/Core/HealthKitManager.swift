import Foundation
import HealthKit
import Combine

public struct HealthSnapshot: Equatable {
    public var activeCalories: Double = 0
    public var restingCalories: Double = 0
    public var steps: Double = 0
    public var heartRateBPM: Double? = nil
    public var restingHeartRateBPM: Double? = nil
    public var hrvSDNNms: Double? = nil
    public var vo2Max: Double? = nil
    public var sleepHours: Double? = nil
    public var weightKg: Double? = nil
    public var bodyFatPct: Double? = nil   // 0...1 fraction as HealthKit stores
    public var distanceKm: Double = 0
    public var standHours: Double = 0
    public var exerciseMinutes: Double = 0
    public var waterML: Double = 0
    public init() {}
}

public struct ImportedWorkout: Equatable {
    public var externalID: String   // HKObject uuid uuidString
    public var activityName: String // e.g. "Running", "Traditional Strength Training"
    public var kind: String         // "running" | "cycling" | "swimming" | "strength" | "other"
    public var start: Date
    public var end: Date
    public var activeCalories: Double?

    public init(externalID: String, activityName: String, kind: String, start: Date, end: Date, activeCalories: Double?) {
        self.externalID = externalID
        self.activityName = activityName
        self.kind = kind
        self.start = start
        self.end = end
        self.activeCalories = activeCalories
    }
}

/// Bookkeeping for the HealthKit samples this app writes (A35).
///
/// HealthKit only lets an app delete samples it created, and only
/// by UUID. Workout UUIDs also live on the WorkoutSession, but food,
/// water, and weight samples have no model object to hang an ID on,
/// so every successful write registers its sample UUIDs here.
/// Account deletion removes exactly these samples from Apple
/// Health — nothing FuelForm did not write, and nothing written by
/// the Watch app (a different HealthKit source). Entries are
/// removed from the registry only after HealthKit confirms the
/// deletion, so a failed attempt can be retried by deleting again.
public enum HealthWriteRegistry {
    /// UserDefaults key holding one "typeIdentifier|uuid" string
    /// per written sample.
    static let storageKey = "ff.health.writtenSamples"
    /// Registry type identifier for workouts (not a quantity type).
    public static let workoutIdentifier = "workout"

    public static func register(typeIdentifier: String, uuid: UUID,
                                defaults: UserDefaults = .standard) {
        let value = "\(typeIdentifier)|\(uuid.uuidString)"
        var values = defaults.stringArray(forKey: storageKey) ?? []
        guard !values.contains(value) else { return }
        values.append(value)
        defaults.set(values, forKey: storageKey)
    }

    public static func entries(defaults: UserDefaults = .standard)
        -> [(typeIdentifier: String, uuid: UUID)] {
        let values = defaults.stringArray(forKey: storageKey) ?? []
        return values.compactMap { value in
            let parts = value.split(separator: "|", maxSplits: 1)
            guard parts.count == 2,
                  let uuid = UUID(uuidString: String(parts[1])) else { return nil }
            return (typeIdentifier: String(parts[0]), uuid: uuid)
        }
    }

    public static func remove(uuids: Set<UUID>,
                              defaults: UserDefaults = .standard) {
        guard !uuids.isEmpty else { return }
        let values = defaults.stringArray(forKey: storageKey) ?? []
        let kept = values.filter { value in
            guard let uuidPart = value.split(separator: "|", maxSplits: 1).last,
                  let uuid = UUID(uuidString: String(uuidPart)) else { return true }
            return !uuids.contains(uuid)
        }
        defaults.set(kept, forKey: storageKey)
    }
}

@MainActor
public final class HealthKitManager: ObservableObject {
    public static let shared = HealthKitManager()

    @Published public private(set) var snapshot = HealthSnapshot()
    @Published public private(set) var authorizationRequested = false

    private let store = HKHealthStore()
    private static let requestedKey = "ff.health.requested"

    public init() {
        authorizationRequested = UserDefaults.standard.bool(forKey: Self.requestedKey)
    }

    public var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    // MARK: - Type Sets

    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = []
        let quantityIDs: [HKQuantityTypeIdentifier] = [
            .activeEnergyBurned,
            .basalEnergyBurned,
            .stepCount,
            .heartRate,
            .restingHeartRate,
            .heartRateVariabilitySDNN,
            .vo2Max,
            .bodyMass,
            .bodyFatPercentage,
            .distanceWalkingRunning,
            .appleExerciseTime,
            .dietaryWater
        ]
        for id in quantityIDs {
            if let type = HKQuantityType.quantityType(forIdentifier: id) {
                types.insert(type)
            }
        }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        if let stand = HKCategoryType.categoryType(forIdentifier: .appleStandHour) {
            types.insert(stand)
        }
        types.insert(HKObjectType.workoutType())
        return types
    }

    private var shareTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = []
        types.insert(HKObjectType.workoutType())
        let quantityIDs: [HKQuantityTypeIdentifier] = [
            .dietaryEnergyConsumed,
            .dietaryProtein,
            .dietaryCarbohydrates,
            .dietaryFatTotal,
            .dietaryWater,
            .bodyMass
        ]
        for id in quantityIDs {
            if let type = HKQuantityType.quantityType(forIdentifier: id) {
                types.insert(type)
            }
        }
        return types
    }

    // MARK: - Authorization

    public func requestAuthorization() async -> Bool {
        guard isAvailable else {
            log("HealthKit unavailable on this device")
            return false
        }
        let success: Bool = await withCheckedContinuation { continuation in
            store.requestAuthorization(toShare: shareTypes, read: readTypes) { granted, error in
                if let error {
                    Self.debugLog("requestAuthorization error: \(error.localizedDescription)")
                }
                continuation.resume(returning: granted)
            }
        }
        authorizationRequested = true
        UserDefaults.standard.set(true, forKey: Self.requestedKey)
        return success
    }

    // MARK: - Refresh

    public func refreshToday() async {
        guard isAvailable else { return }
        let calendar = Calendar.current
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)

        var next = HealthSnapshot()

        async let active = sumQuantity(.activeEnergyBurned, unit: .kilocalorie(), from: startOfDay, to: now)
        async let resting = sumQuantity(.basalEnergyBurned, unit: .kilocalorie(), from: startOfDay, to: now)
        async let steps = sumQuantity(.stepCount, unit: .count(), from: startOfDay, to: now)
        async let distance = sumQuantity(.distanceWalkingRunning, unit: HKUnit.meterUnit(with: .kilo), from: startOfDay, to: now)
        async let exercise = sumQuantity(.appleExerciseTime, unit: .minute(), from: startOfDay, to: now)
        async let water = sumQuantity(.dietaryWater, unit: HKUnit.literUnit(with: .milli), from: startOfDay, to: now)

        next.activeCalories = await active
        next.restingCalories = await resting
        next.steps = await steps
        next.distanceKm = await distance
        next.exerciseMinutes = await exercise
        next.waterML = await water

        next.heartRateBPM = await mostRecentQuantity(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()))
        next.restingHeartRateBPM = await mostRecentQuantity(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()))
        next.hrvSDNNms = await mostRecentQuantity(.heartRateVariabilitySDNN, unit: HKUnit.secondUnit(with: .milli))
        next.vo2Max = await mostRecentQuantity(.vo2Max, unit: HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute())))
        next.weightKg = await mostRecentQuantity(.bodyMass, unit: HKUnit.gramUnit(with: .kilo))
        next.bodyFatPct = await mostRecentQuantity(.bodyFatPercentage, unit: .percent())

        next.standHours = await standHoursToday(from: startOfDay, to: now)
        next.sleepHours = await lastNightSleepHours(now: now, calendar: calendar)

        snapshot = next
    }

    // MARK: - Workouts (read)

    public func recentWorkouts(limit: Int) async -> [ImportedWorkout] {
        guard isAvailable, limit > 0 else { return [] }
        let type = HKObjectType.workoutType()
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        let samples: [HKSample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: limit, sortDescriptors: [sort]) { _, results, error in
                if let error {
                    Self.debugLog("recentWorkouts error: \(error.localizedDescription)")
                }
                continuation.resume(returning: results ?? [])
            }
            store.execute(query)
        }
        var workouts: [ImportedWorkout] = []
        for sample in samples {
            guard let workout = sample as? HKWorkout else { continue }
            let mapped = Self.mapActivityType(workout.workoutActivityType)
            var calories: Double? = nil
            if let quantity = workout.totalEnergyBurned {
                calories = quantity.doubleValue(for: .kilocalorie())
            }
            workouts.append(ImportedWorkout(
                externalID: workout.uuid.uuidString,
                activityName: mapped.name,
                kind: mapped.kind,
                start: workout.startDate,
                end: workout.endDate,
                activeCalories: calories
            ))
        }
        return workouts
    }

    // MARK: - Writes

    public func saveWorkout(activityName: String, start: Date, end: Date, activeCalories: Double?) async -> String? {
        guard isAvailable, end > start else { return nil }
        let activityType = Self.activityType(forNameOrKind: activityName)
        // HKWorkoutBuilder replaces the deprecated HKWorkout
        // initializer: same activity type and start/end (the
        // builder derives the same duration), energy carried as an
        // active-energy sample on the workout — which is where a
        // built workout's totalEnergyBurned comes from — and no
        // distance or metadata, exactly as before. The finished
        // workout registers in HealthWriteRegistry the same way.
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        let builder = HKWorkoutBuilder(healthStore: store,
                                       configuration: configuration,
                                       device: .local())
        let began: Bool = await withCheckedContinuation { continuation in
            builder.beginCollection(withStart: start) { success, error in
                if let error {
                    Self.debugLog("saveWorkout error: \(error.localizedDescription)")
                }
                continuation.resume(returning: success)
            }
        }
        guard began else { return nil }
        if let activeCalories,
           let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            let sample = HKQuantitySample(
                type: energyType,
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: activeCalories),
                start: start,
                end: end)
            let added: Bool = await withCheckedContinuation { continuation in
                builder.add([sample]) { success, error in
                    if let error {
                        Self.debugLog("saveWorkout error: \(error.localizedDescription)")
                    }
                    continuation.resume(returning: success)
                }
            }
            guard added else { return nil }
        }
        let ended: Bool = await withCheckedContinuation { continuation in
            builder.endCollection(withEnd: end) { success, error in
                if let error {
                    Self.debugLog("saveWorkout error: \(error.localizedDescription)")
                }
                continuation.resume(returning: success)
            }
        }
        guard ended else { return nil }
        let workout: HKWorkout? = await withCheckedContinuation { continuation in
            builder.finishWorkout { workout, error in
                if let error {
                    Self.debugLog("saveWorkout error: \(error.localizedDescription)")
                }
                continuation.resume(returning: workout)
            }
        }
        guard let workout else { return nil }
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: workout.uuid)
        return workout.uuid.uuidString
    }

    public func saveFood(calories: Double, protein: Double, carbs: Double, fat: Double, date: Date) async {
        guard isAvailable else { return }
        var writes: [(identifier: HKQuantityTypeIdentifier, sample: HKQuantitySample)] = []
        if let sample = quantitySample(.dietaryEnergyConsumed, value: calories, unit: .kilocalorie(), date: date) {
            writes.append((.dietaryEnergyConsumed, sample))
        }
        if let sample = quantitySample(.dietaryProtein, value: protein, unit: .gram(), date: date) {
            writes.append((.dietaryProtein, sample))
        }
        if let sample = quantitySample(.dietaryCarbohydrates, value: carbs, unit: .gram(), date: date) {
            writes.append((.dietaryCarbohydrates, sample))
        }
        if let sample = quantitySample(.dietaryFatTotal, value: fat, unit: .gram(), date: date) {
            writes.append((.dietaryFatTotal, sample))
        }
        guard !writes.isEmpty else { return }
        if await saveSamples(writes.map { $0.sample }) {
            for write in writes {
                HealthWriteRegistry.register(
                    typeIdentifier: write.identifier.rawValue,
                    uuid: write.sample.uuid)
            }
        }
    }

    public func saveWater(ml: Double, date: Date) async {
        guard isAvailable else { return }
        guard let sample = quantitySample(.dietaryWater, value: ml, unit: HKUnit.literUnit(with: .milli), date: date) else { return }
        if await saveSamples([sample]) {
            HealthWriteRegistry.register(
                typeIdentifier: HKQuantityTypeIdentifier.dietaryWater.rawValue,
                uuid: sample.uuid)
        }
    }

    public func saveWeight(kg: Double, date: Date) async {
        guard isAvailable else { return }
        guard let sample = quantitySample(.bodyMass, value: kg, unit: HKUnit.gramUnit(with: .kilo), date: date) else { return }
        if await saveSamples([sample]) {
            HealthWriteRegistry.register(
                typeIdentifier: HKQuantityTypeIdentifier.bodyMass.rawValue,
                uuid: sample.uuid)
        }
    }

    // MARK: - Deletion of own writes (A35)

    /// Deletes the HealthKit workouts with the given UUID strings.
    /// Used at account deletion for workouts logged on this phone:
    /// their UUIDs live on the WorkoutSession (externalID), including
    /// workouts written before the write registry existed. HealthKit
    /// refuses to delete samples written by other apps, so passing
    /// an imported workout's UUID is a no-op, never a data loss.
    public func deleteWorkouts(uuidStrings: [String]) async {
        guard isAvailable else { return }
        let uuids = Set(uuidStrings.compactMap { UUID(uuidString: $0) })
        guard !uuids.isEmpty else { return }
        if await deleteObjects(of: HKObjectType.workoutType(), uuids: uuids) {
            HealthWriteRegistry.remove(uuids: uuids)
        }
    }

    /// Deletes every HealthKit sample in the write registry — the
    /// food, water, weight, and workout samples this app wrote and
    /// recorded. Registry entries are dropped only for types whose
    /// deletion HealthKit confirmed.
    public func deleteOwnHealthData() async {
        guard isAvailable else { return }
        let entries = HealthWriteRegistry.entries()
        guard !entries.isEmpty else { return }
        var uuidsByType: [String: Set<UUID>] = [:]
        for entry in entries {
            uuidsByType[entry.typeIdentifier, default: []].insert(entry.uuid)
        }
        var deleted = Set<UUID>()
        for (identifier, uuids) in uuidsByType {
            guard let type = Self.objectType(forRegistryIdentifier: identifier) else { continue }
            if await deleteObjects(of: type, uuids: uuids) {
                deleted.formUnion(uuids)
            }
        }
        HealthWriteRegistry.remove(uuids: deleted)
    }

    private func deleteObjects(of type: HKObjectType, uuids: Set<UUID>) async -> Bool {
        let predicate = HKQuery.predicateForObjects(with: uuids)
        return await withCheckedContinuation { continuation in
            store.deleteObjects(of: type, predicate: predicate) { success, _, error in
                if let error {
                    Self.debugLog("deleteObjects \(type.identifier) error: \(error.localizedDescription)")
                }
                continuation.resume(returning: success)
            }
        }
    }

    private static func objectType(forRegistryIdentifier identifier: String) -> HKObjectType? {
        if identifier == HealthWriteRegistry.workoutIdentifier {
            return HKObjectType.workoutType()
        }
        return HKQuantityType.quantityType(
            forIdentifier: HKQuantityTypeIdentifier(rawValue: identifier))
    }

    // MARK: - Private query helpers

    private func sumQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return 0 }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, statistics, error in
                if let error {
                    Self.debugLog("sumQuantity \(identifier.rawValue) error: \(error.localizedDescription)")
                }
                let value = statistics?.sumQuantity()?.doubleValue(for: unit) ?? 0
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    private func mostRecentQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let samples: [HKSample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, results, error in
                if let error {
                    Self.debugLog("mostRecentQuantity \(identifier.rawValue) error: \(error.localizedDescription)")
                }
                continuation.resume(returning: results ?? [])
            }
            store.execute(query)
        }
        guard let quantitySample = samples.first as? HKQuantitySample else { return nil }
        return quantitySample.quantity.doubleValue(for: unit)
    }

    private func standHoursToday(from start: Date, to end: Date) async -> Double {
        guard let type = HKCategoryType.categoryType(forIdentifier: .appleStandHour) else { return 0 }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples: [HKSample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, results, error in
                if let error {
                    Self.debugLog("standHours error: \(error.localizedDescription)")
                }
                continuation.resume(returning: results ?? [])
            }
            store.execute(query)
        }
        var count = 0
        for sample in samples {
            guard let categorySample = sample as? HKCategorySample else { continue }
            if categorySample.value == HKCategoryValueAppleStandHour.stood.rawValue {
                count += 1
            }
        }
        return Double(count)
    }

    private func lastNightSleepHours(now: Date, calendar: Calendar) async -> Double? {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        // Window: yesterday 18:00 -> today 12:00 (local time).
        let todayStart = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .hour, value: -6, to: todayStart),
              let windowEnd = calendar.date(byAdding: .hour, value: 12, to: todayStart) else {
            return nil
        }
        let predicate = HKQuery.predicateForSamples(withStart: windowStart, end: windowEnd, options: [])
        let samples: [HKSample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, results, error in
                if let error {
                    Self.debugLog("sleep error: \(error.localizedDescription)")
                }
                continuation.resume(returning: results ?? [])
            }
            store.execute(query)
        }
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue
        ]
        var totalSeconds: TimeInterval = 0
        for sample in samples {
            guard let categorySample = sample as? HKCategorySample else { continue }
            guard asleepValues.contains(categorySample.value) else { continue }
            let overlapStart = max(categorySample.startDate, windowStart)
            let overlapEnd = min(categorySample.endDate, windowEnd)
            if overlapEnd > overlapStart {
                totalSeconds += overlapEnd.timeIntervalSince(overlapStart)
            }
        }
        guard totalSeconds > 0 else { return nil }
        return totalSeconds / 3600.0
    }

    private func quantitySample(_ identifier: HKQuantityTypeIdentifier, value: Double, unit: HKUnit, date: Date) -> HKQuantitySample? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let quantity = HKQuantity(unit: unit, doubleValue: value)
        return HKQuantitySample(type: type, quantity: quantity, start: date, end: date)
    }

    @discardableResult
    private func saveSamples(_ samples: [HKObject]) async -> Bool {
        guard !samples.isEmpty else { return false }
        return await withCheckedContinuation { continuation in
            store.save(samples) { success, error in
                if let error {
                    Self.debugLog("saveSamples error: \(error.localizedDescription)")
                }
                continuation.resume(returning: success)
            }
        }
    }

    // MARK: - Activity mapping

    private static func activityType(forNameOrKind input: String) -> HKWorkoutActivityType {
        let value = input.lowercased()
        if value.contains("strength") || value == "strength" {
            return .traditionalStrengthTraining
        }
        if value.contains("run") || value == "running" {
            return .running
        }
        if value.contains("cycl") || value.contains("bike") || value == "cycling" {
            return .cycling
        }
        if value.contains("swim") || value == "swimming" {
            return .swimming
        }
        return .other
    }

    private static func mapActivityType(_ type: HKWorkoutActivityType) -> (name: String, kind: String) {
        switch type {
        case .running:
            return ("Running", "running")
        case .cycling:
            return ("Cycling", "cycling")
        case .swimming:
            return ("Swimming", "swimming")
        case .swimBikeRun:
            return ("Swim Bike Run", "other")
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            return ("Traditional Strength Training", "strength")
        case .walking:
            return ("Walking", "other")
        case .hiking:
            return ("Hiking", "other")
        case .yoga:
            return ("Yoga", "other")
        case .elliptical:
            return ("Elliptical", "other")
        case .rowing:
            return ("Rowing", "other")
        case .stairs, .stairClimbing:
            return ("Stair Climbing", "other")
        case .highIntensityIntervalTraining:
            return ("High Intensity Interval Training", "other")
        case .crossTraining:
            return ("Cross Training", "other")
        default:
            return ("Other", "other")
        }
    }

    // MARK: - Logging

    private func log(_ message: String) {
        Self.debugLog(message)
    }

    private nonisolated static func debugLog(_ message: String) {
        #if DEBUG
        print("[HealthKitManager] \(message)")
        #endif
    }
}
