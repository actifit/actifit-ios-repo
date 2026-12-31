//
//  HealthKitManager.swift
//  Actifit
//
//  Created by Ali Jaber on 11/07/2024.
//

import HealthKit
import UIKit

class HealthKitManager {
    static let shared = HealthKitManager()
    private let healthStore = HKHealthStore()

    private init() {}

    func requestAuthorization(completion: @escaping (Bool, Error?) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(false, NSError(domain: "com.example.HealthKit", code: 0, userInfo: [NSLocalizedDescriptionKey: "HealthKit is unavailable"]))
            return
        }

        // Read steps plus walking/running distance and active energy so the dashboard can
        // show real distance/calories (not just a step estimate) when Health has the data.
        var read: Set<HKObjectType> = []
        [HKQuantityTypeIdentifier.stepCount,
         .distanceWalkingRunning,
         .activeEnergyBurned].forEach {
            if let t = HKObjectType.quantityType(forIdentifier: $0) { read.insert(t) }
        }
        healthStore.requestAuthorization(toShare: [], read: read) { (success, error) in
            completion(success, error)
        }
    }

    /// Steps typed into the Health app by hand don't count (as Android skips Health Connect's
    /// manual entries): only what a phone or watch recorded earns rewards.
    static func recordedOnly(_ predicate: NSPredicate) -> NSPredicate {
        let notTyped = NSPredicate(format: "metadata.%K != YES", HKMetadataKeyWasUserEntered)
        return NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, notTyped])
    }

    /// One day's recorded total so far, or nil when Health has nothing readable for that day.
    /// A reading that crosses midnight is split between the two days, as the Health app does; a
    /// plain sum over the day either drops it or counts all of it.
    func dayTotal(_ id: HKQuantityTypeIdentifier, unit: HKUnit, day: Date = Date(), completion: @escaping (Double?) -> Void) {
        let start = Calendar.current.startOfDay(for: day)
        guard let type = HKObjectType.quantityType(forIdentifier: id),
              let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return completion(nil) }
        // Where the clocks skip midnight a day starts at 01:00, so "one day later" is an hour too far.
        let end = Calendar.current.startOfDay(for: nextDay)
        // Up to now: a reading dated later today doesn't count yet.
        let predicate = HealthKitManager.recordedOnly(HKQuery.predicateForSamples(withStart: start, end: min(end, Date()), options: []))
        let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum,
                                                anchorDate: start, intervalComponents: DateComponents(second: Int(end.timeIntervalSince(start))))
        query.initialResultsHandler = { _, results, error in
            if let error = error { print("Failed to read \(id.rawValue): \(error.localizedDescription)") }
            completion(results?.statistics(for: start)?.sumQuantity()?.doubleValue(for: unit))
        }
        healthStore.execute(query)
    }

    /// Whole steps (a split reading leaves a fraction), or nil when Health has nothing readable.
    func retrieveStepCount(day: Date = Date(), completion: @escaping (Int?) -> Void) {
        dayTotal(.stepCount, unit: .count(), day: day) { completion($0.map { Int($0.rounded()) }) }
    }

    /// Today's steps plus real distance (metres) and active calories (kcal) from Health.
    /// distanceMeters / kcal come back as `-1` when Health has no data source for that
    /// metric today, so callers can fall back to a step-derived estimate (Android parity).
    func retrieveTodayMetrics(completion: @escaping (_ steps: Double, _ distanceMeters: Double, _ kcal: Double) -> Void) {
        let now = Date()
        var steps = 0.0, distanceMeters = -1.0, kcal = -1.0
        let group = DispatchGroup()

        func sum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, assign: @escaping (Double) -> Void) {
            group.enter()
            dayTotal(id, unit: unit, day: now) { total in
                if let total = total { assign(total) }
                group.leave()
            }
        }

        sum(.stepCount, unit: .count()) { steps = $0.rounded() }
        sum(.distanceWalkingRunning, unit: .meter()) { distanceMeters = $0 }
        sum(.activeEnergyBurned, unit: .kilocalorie()) { kcal = $0 }

        group.notify(queue: .main) { completion(steps, distanceMeters, kcal) }
    }
}
