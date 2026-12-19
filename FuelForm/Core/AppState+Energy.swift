import Foundation
import SwiftData

/// Energy services: WHOOP sync, burn reconciliation inputs, deficit
/// summaries, the reality check, and WHOOP × food pattern insights.
extension AppState {

    // MARK: - WHOOP sync

    /// Pulls the last `days` days from the WHOOP API (when configured and
    /// connected), upserts WhoopDay rows, and imports WHOOP workouts —
    /// merging them into existing entries when they duplicate a Watch or
    /// manual log of the same workout.
    public func syncWhoop(days: Int = 30) async {
        await syncWhoop(days: days, api: WhoopAPI())
    }

    /// The sync itself, with the API injected so unit tests can run
    /// it end to end over a mock transport (mid-pagination failure
    /// atomicity, retry dedupe). Production always uses the public
    /// entry point above, which builds the real API.
    func syncWhoop(days: Int, api: WhoopAPI) async {
        // WHOOP is a FuelForm Pro feature: for free users nothing is
        // fetched, merged, or stored. If the entitlement has not
        // resolved yet (cold launch), resolve it first so a Pro user
        // is never skipped by a race.
        if EntitlementManager.shared.status == .unknown {
            await EntitlementManager.shared.refresh()
        }
        guard EntitlementManager.shared.isUnlocked(.whoop) else { return }
        guard let context = modelContext, WhoopConfig.isConfigured else { return }
        let connected = await api.isConnected
        whoopConnected = connected
        guard connected else { return }
        let end = Date()
        guard let start = Calendar.current.date(byAdding: .day, value: -days, to: end) else { return }
        whoopSyncing = true
        whoopLastError = nil
        let bundles: [WhoopDayBundle]
        do {
            bundles = try await api.fetchDays(start: start, end: end)
        } catch {
            whoopSyncing = false
            whoopConnected = await api.isConnected
            whoopLastError = Self.whoopUserMessage(for: error, stillConnected: whoopConnected)
            return
        }

        let existingDays = (try? context.fetch(FetchDescriptor<WhoopDay>())) ?? []
        let byDay = Dictionary(existingDays.map { (Calendar.current.startOfDay(for: $0.dayStart), $0) },
                               uniquingKeysWith: { a, _ in a })
        for bundle in bundles {
            let dayStart = Calendar.current.startOfDay(for: bundle.date)
            let row = byDay[dayStart] ?? {
                let r = WhoopDay(); r.dayStart = dayStart; context.insert(r); return r
            }()
            row.strain = bundle.cycle.score?.strain
            row.kilojoules = bundle.cycle.score?.kilojoules
            let c = bundle.cycle
            // D4 (Dec 3, 2026): coverage is derived from the hours
            // WHOOP actually scored, not the raw cycle span — see
            // WhoopCycle.scoredCoverageFraction. An unscored cycle
            // stores 0, and a stale open cycle's coverage freezes at
            // its last score instead of growing to "now".
            row.coverageFraction = c.scoredCoverageFraction(now: Date())
            row.recoveryScore = bundle.recovery?.score?.recoveryScore
            // An HRV of exactly 0 is corrupt data, not physiology.
            let hrvRmssdMilli: Double? = bundle.recovery?.score?.hrvRmssdMilli
            row.hrvMs = hrvRmssdMilli.flatMap { $0 > 0 ? $0 : nil }
            row.restingHR = bundle.recovery?.score?.restingHeartRate
            row.spo2 = bundle.recovery?.score?.spo2Percentage
            row.skinTempC = bundle.recovery?.score?.skinTempCelsius
            row.sleepPerformance = bundle.sleep?.score?.sleepPerformancePercentage
            row.sleepHours = bundle.sleep?.totalSleepHours
            row.updatedAt = Date()

            for w in bundle.workouts {
                mergeWhoopWorkout(w, context: context)
            }
        }
        do {
            try context.save()
            whoopLastSyncAt = Date()
            whoopLastError = nil
            whoopConnected = true
        } catch {
            whoopLastError = "WHOOP data arrived but could not be saved. Try Sync now."
        }
        whoopSyncing = false
    }

    /// Plain-language WHOOP failure. Last saved days stay visible.
    static func whoopUserMessage(for error: Error, stillConnected: Bool) -> String {
        if !stillConnected {
            return "WHOOP signed out. Connect again to keep recovery and burn updating."
        }
        if let whoop = error as? WhoopError {
            switch whoop {
            case .network:
                return "Couldn't reach WHOOP. Showing the last saved data."
            case .rateLimited:
                return "WHOOP asked us to wait. Showing the last saved data."
            case .notConnected:
                return "WHOOP signed out. Connect again to keep recovery and burn updating."
            case .notConfigured:
                return "WHOOP isn't set up on this build."
            case .http, .decoding:
                return "WHOOP sync failed. Showing the last saved data."
            }
        }
        return "WHOOP sync failed. Showing the last saved data."
    }

    private func mergeWhoopWorkout(_ w: WhoopWorkout, context: ModelContext) {
        // Corrupt records (end at or before start) are skipped, never stored.
        guard w.end > w.start else { return }
        let kind = AppState.kind(forTitle: w.sportName ?? "")
        let externalID = "whoop:\(w.id)"
        let existing = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        if existing.contains(where: { $0.externalID == externalID }) { return }
        let candidate = WorkoutFingerprint(start: w.start,
                                           durationSec: w.end.timeIntervalSince(w.start),
                                           kind: kind, source: "whoop")
        for s in existing {
            let other = WorkoutFingerprint(start: s.startDate, durationSec: s.durationSec,
                                           kind: AppState.kind(forTitle: s.title), source: s.source)
            if WorkoutDedupe.isDuplicate(candidate, other) {
                var merged = Set((s.mergedFrom ?? s.source).split(separator: ",").map { String($0) })
                merged.insert("whoop")
                s.mergedFrom = merged.sorted().joined(separator: ",")
                return
            }
        }
        let session = WorkoutSession()
        session.startDate = w.start
        session.endDate = w.end
        session.title = w.sportName ?? "WHOOP Workout"
        session.source = "whoop"
        session.externalID = externalID
        session.activeCalories = w.score.flatMap { s in
            (s.kilojoules > 0 && s.kilojoules <= 20000) ? s.kilojoules / 4.184 : nil
        }
        context.insert(session)
    }

    // MARK: - Burn inputs (today)

    /// Builds today's reconciliation inputs from live sources.
    public func todayBurnInputs(profile: UserProfile, currentWeightKg: Double) async -> BurnInputs {
        guard let context = modelContext else { return BurnInputs() }
        let snap = health.snapshot
        let breakdown = await HealthSourceBreakdown.todayWhoopEnergy()
        let today = Calendar.current.startOfDay(for: Date())
        // Free users get the basic Today number: Apple Health and
        // manual logs only. The WHOOP day total joins the math only
        // for Pro, so a lapsed subscription visibly returns the app
        // to the free burn (Health-side WHOOP sample handling inside
        // the reconciliation engine is unchanged).
        let whoopDay = EntitlementManager.shared.isUnlocked(.whoop)
            ? (try? context.fetch(FetchDescriptor<WhoopDay>()))?
                .first { Calendar.current.isDate($0.dayStart, inSameDayAs: today) }
            : nil

        // Manual workouts today that match nothing else.
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let todays = sessions.filter { Calendar.current.isDate($0.startDate, inSameDayAs: today) }
        var manualUnmatched: Double = 0
        for s in todays where s.source == "manual" {
            let fp = WorkoutFingerprint(start: s.startDate, durationSec: s.durationSec,
                                        kind: AppState.kind(forTitle: s.title), source: "manual")
            let matched = todays.contains { other in
                other.id != s.id && WorkoutDedupe.isDuplicate(fp,
                    WorkoutFingerprint(start: other.startDate, durationSec: other.durationSec,
                                       kind: AppState.kind(forTitle: other.title), source: other.source))
            }
            if !matched { manualUnmatched += AppState.estimatedWorkoutKcal(session: s, weightKg: currentWeightKg) }
        }

        let bmr = NutritionMath.bmr(sex: profile.sex, weightKg: currentWeightKg,
                                    heightCm: profile.heightCm, age: profile.age)
        return BurnInputs(
            whoopTotalKcal: whoopDay?.kcal,
            whoopCoverageFraction: whoopDay?.coverageFraction ?? 0,
            watchActiveKcal: snap.activeCalories,
            watchRestingKcal: snap.restingCalories,
            healthWhoopActiveKcal: breakdown.whoopActiveKcal,
            healthWhoopRestingKcal: breakdown.whoopRestingKcal,
            manualUnmatchedKcal: manualUnmatched,
            estimatedRestingKcal: bmr)
    }

    public static func estimatedWorkoutKcal(session: WorkoutSession, weightKg: Double) -> Double {
        let distance = session.sortedSets.compactMap(\.distanceKm).reduce(0, +)
        if distance > 0 { return distance * weightKg * 1.02 }
        let minutes = max(1, session.durationSec / 60)
        return minutes * weightKg * 0.09   // ≈ moderate strength/cardio mix
    }

    public func todayBurn(profile: UserProfile, currentWeightKg: Double) async -> BurnResult {
        let inputs = await todayBurnInputs(profile: profile, currentWeightKg: currentWeightKg)
        let fraction = profile.conservativeEnabled ? profile.conservativePercent / 100.0 : 1.0
        let mode = BurnSourceMode(rawValue: profile.burnSourceModeRaw) ?? .smartBlend
        return Reconciliation.dailyBurn(inputs, mode: mode, conservativeFraction: fraction)
    }

    /// True once bootstrap has attached the SwiftData store.
    /// Today must not compute a burn before this: empty inputs
    /// reconcile to 0 kcal and flash a false surplus.
    public var isEnergyStoreReady: Bool { modelContext != nil }

    /// Waits until `modelContext` is attached, or until the
    /// calling task is cancelled. Today's launch path uses this
    /// so `loadingHero` stays up instead of a 0-burn surplus.
    public func waitForEnergyStore() async {
        while !Task.isCancelled && modelContext == nil {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Today's burn, or nil while the store is not attached.
    /// Callers keep the loading hero up on nil rather than
    /// treating a missing store as a zero-burn day.
    public func todayBurnIfStoreReady(profile: UserProfile,
                                      currentWeightKg: Double) async -> BurnResult? {
        guard isEnergyStoreReady else { return nil }
        return await todayBurn(profile: profile, currentWeightKg: currentWeightKg)
    }

    /// Typical fraction of daily burn elapsed by `now`. About
    /// 45% of a day's burn has usually landed by midday; the
    /// value is clamped so the projection never divides by a
    /// near-zero morning fraction.
    public static func typicalBurnFractionElapsed(now: Date = Date(),
                                                  calendar: Calendar = .current) -> Double {
        let seconds = now.timeIntervalSince(calendar.startOfDay(for: now))
        let linear = seconds / 86400
        return min(0.98, max(0.05, linear * 0.92 + 0.04))
    }

    /// End-of-day burn projection used by Today's hero. Changing
    /// the measured burn (WHOOP 2,477 → 3,100 kcal) moves this
    /// value by the same delta at a fixed time of day.
    public static func projectedEndOfDayBurn(burnSoFar: Double,
                                             typicalDailyBurn: Double,
                                             now: Date = Date(),
                                             calendar: Calendar = .current) -> Double {
        DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: burnSoFar,
            typicalFractionElapsedByNow: typicalBurnFractionElapsed(now: now, calendar: calendar),
            typicalDailyBurn: typicalDailyBurn)
    }

    // MARK: - Day energy series (week / month / reality check)

    /// Burn for past days, REAL-DATA RULE: a past day enters the
    /// series only when something real was recorded for it — a WHOOP
    /// day with a valid measured burn, or food the user actually
    /// logged that day. Days with neither are omitted entirely.
    /// Filling them with a TDEE estimate and zero eaten (the old
    /// behavior) fabricated history out of thin air: a fresh install
    /// showed "This month +84,471 kcal, est. fat change −24.1 lb"
    /// before the user had recorded a single thing. A logged day
    /// with no measured burn still uses the TDEE estimate as its
    /// burn (labeled "Estimate" in Sources) — the eaten side is
    /// real, and the estimate is the same one the rest of the app
    /// uses for unmeasured days. Today is never emitted here:
    /// callers add the live reconciled today themselves, so it can
    /// never be double-counted.
    ///
    /// `requireFood` (the default, used by every deficit total):
    /// a WHOOP day with nothing logged is left out too. Counting it
    /// as 0 kcal eaten turned an untracked day into a full-burn
    /// deficit, inflating the week and month totals, the reality
    /// check, and the adaptive target's average intake. The Sources
    /// screen passes false to list every measured burn.
    public func dayEnergySeries(days: Int, profile: UserProfile,
                                currentWeightKg: Double,
                                requireFood: Bool = true) -> [(day: DayEnergy, source: String)] {
        guard let context = modelContext else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let foods = (try? context.fetch(FetchDescriptor<FoodEntry>())) ?? []
        let whoopDays = (try? context.fetch(FetchDescriptor<WhoopDay>())) ?? []
        let bmr = NutritionMath.bmr(sex: profile.sex, weightKg: currentWeightKg,
                                    heightCm: profile.heightCm, age: profile.age)
        let tdee = NutritionMath.tdee(bmr: bmr, level: profile.activity)
        var out: [(DayEnergy, String)] = []
        for offset in stride(from: days - 1, through: 1, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let eaten = foods.filter { cal.isDate($0.dayStart, inSameDayAs: day) }
                .reduce(0) { $0 + $1.calories }
            if let wd = whoopDays.first(where: { cal.isDate($0.dayStart, inSameDayAs: day) }),
               let kcal = wd.kcal, eaten > 0 || !requireFood {
                out.append((DayEnergy(date: day, burned: kcal, eaten: eaten), "WHOOP"))
            } else if eaten > 0 {
                out.append((DayEnergy(date: day, burned: tdee, eaten: eaten), "Estimate"))
            }
        }
        return out
    }

    /// Smoothed weight change (kg) over the period: difference between the
    /// 7-day average weight at the end and at the start (needs >= 14 days
    /// of weight data to be meaningful; returns nil otherwise).
    public func smoothedWeightChange(days: Int) -> Double? {
        guard let context = modelContext else { return nil }
        let weights = ((try? context.fetch(FetchDescriptor<WeightEntry>())) ?? [])
            .sorted { $0.date < $1.date }
        guard let last = weights.last else { return nil }
        let cal = Calendar.current
        func avg(endingAt end: Date, span: Int) -> Double? {
            guard let start = cal.date(byAdding: .day, value: -span, to: end) else { return nil }
            let slice = weights.filter { $0.date >= start && $0.date <= end }
            guard slice.count >= 3 else { return nil }
            return slice.reduce(0) { $0 + $1.weightKg } / Double(slice.count)
        }
        guard let endAvg = avg(endingAt: last.date, span: 7),
              let startDate = cal.date(byAdding: .day, value: -days, to: last.date),
              let startAvg = avg(endingAt: startDate, span: 7) else { return nil }
        return endAvg - startAvg
    }

    // MARK: - Insights (WHOOP × food patterns; 14+ days only)

    public struct Insight: Equatable {
        public var title: String
        public var detail: String
    }

    public func computeInsights(profile: UserProfile, currentWeightKg: Double) -> [Insight] {
        guard let context = modelContext else { return [] }
        let cal = Calendar.current
        let targets = self.targets(profile: profile, currentWeightKg: currentWeightKg)
        let foods = (try? context.fetch(FetchDescriptor<FoodEntry>())) ?? []
        let whoopDays = ((try? context.fetch(FetchDescriptor<WhoopDay>())) ?? [])
            .filter { $0.recoveryScore != nil }
            .sorted { $0.dayStart < $1.dayStart }
        var insights: [Insight] = []

        func dayFood(_ day: Date) -> [FoodEntry] {
            foods.filter { cal.isDate($0.dayStart, inSameDayAs: day) }
        }

        // Recovery vs yesterday's protein.
        var hitRec: [Double] = [], missRec: [Double] = []
        for wd in whoopDays {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: wd.dayStart),
                  let rec = wd.recoveryScore else { continue }
            let protein = dayFood(yesterday).reduce(0) { $0 + $1.protein }
            if protein >= targets.protein * 0.9 { hitRec.append(rec) } else { missRec.append(rec) }
        }
        if hitRec.count + missRec.count >= 14, !hitRec.isEmpty, !missRec.isEmpty {
            let a = hitRec.reduce(0, +) / Double(hitRec.count)
            let b = missRec.reduce(0, +) / Double(missRec.count)
            insights.append(Insight(
                title: "Protein and recovery",
                detail: "On days after you hit your protein target, your average WHOOP recovery is \(Int(a.rounded())) vs \(Int(b.rounded())) after days you missed it. Pattern from \(hitRec.count + missRec.count) days, not medical advice."))
        }

        // Sleep performance vs last meal time.
        var earlySleep: [Double] = [], lateSleep: [Double] = []
        let sleepDays = ((try? context.fetch(FetchDescriptor<WhoopDay>())) ?? [])
            .filter { $0.sleepPerformance != nil }
        for wd in sleepDays {
            guard let perf = wd.sleepPerformance else { continue }
            let entries = dayFood(wd.dayStart).filter { $0.calories > 0 }
            guard let lastMeal = entries.map(\.date).max() else { continue }
            let hour = cal.component(.hour, from: lastMeal)
            if hour < 20 { earlySleep.append(perf) } else if hour >= 21 { lateSleep.append(perf) }
        }
        if earlySleep.count + lateSleep.count >= 14, !earlySleep.isEmpty, !lateSleep.isEmpty {
            let a = earlySleep.reduce(0, +) / Double(earlySleep.count)
            let b = lateSleep.reduce(0, +) / Double(lateSleep.count)
            insights.append(Insight(
                title: "Late eating and sleep",
                detail: "Your average sleep performance is \(Int(a.rounded()))% when your last meal is before 8 PM and \(Int(b.rounded()))% when it is after 9 PM. Pattern from \(earlySleep.count + lateSleep.count) days, not medical advice."))
        }

        // Strain vs intake.
        var highStrainEaten: [Double] = [], lowStrainEaten: [Double] = []
        for wd in ((try? context.fetch(FetchDescriptor<WhoopDay>())) ?? []) {
            guard let strain = wd.strain else { continue }
            let eaten = dayFood(wd.dayStart).reduce(0) { $0 + $1.calories }
            guard eaten > 0 else { continue }
            if strain >= 14 { highStrainEaten.append(eaten) } else if strain <= 10 { lowStrainEaten.append(eaten) }
        }
        if highStrainEaten.count + lowStrainEaten.count >= 14,
           !highStrainEaten.isEmpty, !lowStrainEaten.isEmpty {
            let a = highStrainEaten.reduce(0, +) / Double(highStrainEaten.count)
            let b = lowStrainEaten.reduce(0, +) / Double(lowStrainEaten.count)
            insights.append(Insight(
                title: "Strain and fueling",
                detail: "On high-strain days (14+) you average \(Int(a.rounded())) kcal eaten vs \(Int(b.rounded())) on low-strain days (under 10). Your target is \(Int(targets.calories.rounded())) kcal. Pattern, not medical advice."))
        }
        return insights
    }
}
