import Foundation
import HealthKit

/// Measures how much of today's HealthKit energy came from WHOOP
/// (WHOOP writes its own samples into Apple Health). The reconciliation
/// engine subtracts these amounts from the Watch totals so WHOOP burn
/// is never counted twice. Uses its own HKHealthStore instance.
public enum HealthSourceBreakdown {

    public struct Result: Equatable {
        public var whoopActiveKcal: Double = 0
        public var whoopRestingKcal: Double = 0
    }

    public static func todayWhoopEnergy() async -> Result {
        guard HKHealthStore.isHealthDataAvailable() else { return Result() }
        let store = HKHealthStore()
        let whoopSources = await sources(store: store, matchingWhoop: true)
        guard !whoopSources.isEmpty else { return Result() }
        async let active = sum(store: store, typeID: .activeEnergyBurned,
                               sources: whoopSources, unit: .kilocalorie())
        async let resting = sum(store: store, typeID: .basalEnergyBurned,
                                sources: whoopSources, unit: .kilocalorie())
        return Result(whoopActiveKcal: await active, whoopRestingKcal: await resting)
    }

    private static func sources(store: HKHealthStore, matchingWhoop: Bool) async -> Set<HKSource> {
        guard let type = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) else {
            return []
        }
        return await withCheckedContinuation { cont in
            let q = HKSourceQuery(sampleType: type, samplePredicate: nil) { _, sources, _ in
                let found = (sources ?? []).filter {
                    $0.bundleIdentifier.lowercased().contains("whoop")
                        || $0.name.lowercased().contains("whoop")
                }
                cont.resume(returning: Set(found))
            }
            store.execute(q)
        }
    }

    private static func sum(store: HKHealthStore, typeID: HKQuantityTypeIdentifier,
                            sources: Set<HKSource>, unit: HKUnit) async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: typeID) else { return 0 }
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let timePredicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        let sourcePredicate = HKQuery.predicateForObjects(from: sources)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [timePredicate, sourcePredicate])
        return await withCheckedContinuation { cont in
            let q = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate,
                                      options: .cumulativeSum) { _, stats, _ in
                cont.resume(returning: stats?.sumQuantity()?.doubleValue(for: unit) ?? 0)
            }
            store.execute(q)
        }
    }
}
