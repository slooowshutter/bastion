import Foundation

#if os(iOS)
import HealthKit
#endif

// Part 26 (CONTRACTS-26.md): HealthKit provider (`source: "health"`).
// HealthKit is available on iOS only; on macOS this reports `.unavailable`.

public final class HealthProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .health

    #if os(iOS)
    private let box = HealthStoreBox()
    #endif

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        #if os(iOS)
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        // HealthKit hides exact read-denied status for privacy; we inspect
        // whether authorization has already been requested.
        let types = Self.readTypes
        let status = await withCheckedContinuation { continuation in
            box.store.getRequestStatusForAuthorization(toShare: Self.writeTypes, read: types) { status, _ in
                continuation.resume(returning: status)
            }
        }
        switch status {
        case .unnecessary: return .allowed
        case .shouldRequest: return .notAsked
        default: return .notAsked
        }
        #else
        return .unavailable
        #endif
    }

    public func requestPermission() async -> PhonePermissionState {
        #if os(iOS)
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        do {
            try await box.store.requestAuthorization(toShare: Self.writeTypes, read: Self.readTypes)
            return .allowed
        } catch {
            return .denied
        }
        #else
        return .unavailable
        #endif
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        #if os(iOS)
        guard HKHealthStore.isHealthDataAvailable() else {
            return .failure("HealthKit is not available on this device.")
        }
        do {
            switch action {
            case "summary":
                return try await summary(params)
            case "workouts":
                return try await workouts(params)
            case "sleep":
                return try await sleep(params)
            case "samples":
                return try await samples(params)
            case "write_sample":
                return await writeSample(params)
            default:
                return .failure("Unknown health action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
            }
        } catch {
            // A locked phone makes every query fail; that is not "no data".
            return .failure("Health query failed: \(error.localizedDescription)")
        }
        #else
        return .failure("HealthKit is only available on iPhone.")
        #endif
    }

    #if os(iOS)
    private static var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .stepCount, .activeEnergyBurned, .basalEnergyBurned, .distanceWalkingRunning,
            .flightsClimbed, .heartRate, .restingHeartRate, .heartRateVariabilitySDNN,
            .respiratoryRate, .oxygenSaturation, .bodyMass, .bodyFatPercentage,
            .dietaryWater, .dietaryCaffeine,
        ]
        var types: Set<HKObjectType> = Set(quantities.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        if let mindful = HKObjectType.categoryType(forIdentifier: .mindfulSession) { types.insert(mindful) }
        types.insert(HKObjectType.workoutType())
        return types
    }

    private static var writeTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = []
        for id: HKQuantityTypeIdentifier in [.dietaryWater, .dietaryCaffeine, .bodyMass] {
            if let t = HKObjectType.quantityType(forIdentifier: id) { types.insert(t) }
        }
        if let mindful = HKObjectType.categoryType(forIdentifier: .mindfulSession) { types.insert(mindful) }
        return types
    }

    private func summary(_ params: [String: BridgeJSON]) async throws -> PhoneQueryOutput {
        let end = BridgeDates.parse(params["to"]?.stringValue) ?? Date()
        let start = BridgeDates.parse(params["from"]?.stringValue) ?? end.addingTimeInterval(-7 * 86_400)
        var obj: [String: BridgeJSON] = [
            "from": .string(BridgeDates.format(start)),
            "to": .string(BridgeDates.format(end)),
        ]
        if let steps = try await sumQuantity(.stepCount, unit: .count(), from: start, to: end) {
            obj["steps"] = .double(steps.rounded())
        }
        if let kcal = try await sumQuantity(.activeEnergyBurned, unit: .kilocalorie(), from: start, to: end) {
            obj["active_kcal"] = .double((kcal * 10).rounded() / 10)
        }
        if let dist = try await sumQuantity(.distanceWalkingRunning, unit: .meter(), from: start, to: end) {
            obj["distance_m"] = .double(dist.rounded())
        }
        if let flights = try await sumQuantity(.flightsClimbed, unit: .count(), from: start, to: end) {
            obj["flights_climbed"] = .double(flights.rounded())
        }
        if let water = try await sumQuantity(.dietaryWater, unit: .literUnit(with: .milli), from: start, to: end) {
            obj["water_ml"] = .double(water.rounded())
        }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        if let hr = try await avgQuantity(.heartRate, unit: bpm, from: start, to: end) {
            obj["heart_rate_avg_bpm"] = .double((hr * 10).rounded() / 10)
        }
        if let rhr = try await avgQuantity(.restingHeartRate, unit: bpm, from: start, to: end) {
            obj["resting_hr_avg_bpm"] = .double((rhr * 10).rounded() / 10)
        }
        if let hrv = try await avgQuantity(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), from: start, to: end) {
            obj["hrv_avg_ms"] = .double((hrv * 10).rounded() / 10)
        }
        if let weight = try await latestQuantity(.bodyMass, unit: .gramUnit(with: .kilo), from: start, to: end) {
            obj["latest_weight_kg"] = .double((weight * 100).rounded() / 100)
        }
        let sleepHours = try await totalSleepHours(from: start, to: end)
        obj["sleep_hours"] = .double((sleepHours * 100).rounded() / 100)
        return .success(.object(obj))
    }

    private func workouts(_ params: [String: BridgeJSON]) async throws -> PhoneQueryOutput {
        let end = BridgeDates.parse(params["to"]?.stringValue) ?? Date()
        let start = BridgeDates.parse(params["from"]?.stringValue) ?? end.addingTimeInterval(-30 * 86_400)
        let limit = max(1, min(params["limit"]?.intValue ?? 50, 200))
        let pred = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let rows = try await fetch(.workoutType(), pred, limit: limit).compactMap { $0 as? HKWorkout }
        let items: [BridgeJSON] = rows.map { w in
            var obj: [String: BridgeJSON] = [
                "activity": .string(workoutName(w.workoutActivityType)),
                "start": .string(BridgeDates.format(w.startDate)),
                "end": .string(BridgeDates.format(w.endDate)),
                "duration_s": .double(w.duration.rounded()),
            ]
            if let dist = w.totalDistance?.doubleValue(for: .meter()) {
                obj["distance_m"] = .double(dist.rounded())
            }
            if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
                let energy = w.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
            {
                obj["active_kcal"] = .double((energy * 10).rounded() / 10)
            }
            return .object(obj)
        }
        return .success(.object(["workouts": .array(items), "count": .int(items.count)]))
    }

    private func sleep(_ params: [String: BridgeJSON]) async throws -> PhoneQueryOutput {
        let end = BridgeDates.parse(params["to"]?.stringValue) ?? Date()
        let start = BridgeDates.parse(params["from"]?.stringValue) ?? end.addingTimeInterval(-7 * 86_400)
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return .failure("Sleep type unavailable.")
        }
        let pred = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples = try await fetch(sleepType, pred, limit: 400).compactMap { $0 as? HKCategorySample }
        let items: [BridgeJSON] = samples.map { s in
            let stage: String = switch HKCategoryValueSleepAnalysis(rawValue: s.value) {
            case .inBed: "in_bed"
            case .awake: "awake"
            case .asleepCore: "asleep_core"
            case .asleepDeep: "asleep_deep"
            case .asleepREM: "asleep_rem"
            case .asleepUnspecified: "asleep"
            default: "other"
            }
            return .object([
                "stage": .string(stage),
                "start": .string(BridgeDates.format(s.startDate)),
                "end": .string(BridgeDates.format(s.endDate)),
                "duration_min": .double((s.endDate.timeIntervalSince(s.startDate) / 60 * 10).rounded() / 10),
            ])
        }
        return .success(.object(["sleep": .array(items), "count": .int(items.count)]))
    }

    private func samples(_ params: [String: BridgeJSON]) async throws -> PhoneQueryOutput {
        guard let metric = params["metric"]?.stringValue?.lowercased() else {
            return .failure("metric is required (steps, heart_rate, hrv, resting_hr, spo2, respiratory_rate, active_energy, distance, weight, water, caffeine).")
        }
        let end = BridgeDates.parse(params["to"]?.stringValue) ?? Date()
        let start = BridgeDates.parse(params["from"]?.stringValue) ?? end.addingTimeInterval(-7 * 86_400)
        let limit = max(1, min(params["limit"]?.intValue ?? 100, 500))
        guard let (id, unit, unitName) = metricDescriptor(metric),
            let qType = HKObjectType.quantityType(forIdentifier: id)
        else {
            return .failure("Unsupported health metric '\(metric)'.")
        }
        let pred = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let rows = try await fetch(qType, pred, limit: limit).compactMap { $0 as? HKQuantitySample }
        let items: [BridgeJSON] = rows.map { s in
            .object([
                "start": .string(BridgeDates.format(s.startDate)),
                "end": .string(BridgeDates.format(s.endDate)),
                "value": .double(s.quantity.doubleValue(for: unit)),
                "unit": .string(unitName),
            ])
        }
        return .success(.object(["metric": .string(metric), "unit": .string(unitName), "samples": .array(items), "count": .int(items.count)]))
    }

    private func writeSample(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard let metric = params["metric"]?.stringValue?.lowercased(),
            let value = params["value"]?.doubleValue
        else {
            return .failure("metric (water_ml, caffeine_mg, weight_kg, mindfulness_min) and numeric value are required.")
        }
        let start = BridgeDates.parse(params["start"]?.stringValue) ?? Date()
        let end = max(BridgeDates.parse(params["end"]?.stringValue) ?? start, start)
        let sample: HKSample
        switch metric {
        case "water_ml":
            guard let t = HKObjectType.quantityType(forIdentifier: .dietaryWater) else { return .failure("Unsupported metric.") }
            sample = HKQuantitySample(type: t, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: value), start: start, end: end)
        case "caffeine_mg":
            guard let t = HKObjectType.quantityType(forIdentifier: .dietaryCaffeine) else { return .failure("Unsupported metric.") }
            sample = HKQuantitySample(type: t, quantity: HKQuantity(unit: .gramUnit(with: .milli), doubleValue: value), start: start, end: end)
        case "weight_kg":
            guard let t = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return .failure("Unsupported metric.") }
            sample = HKQuantitySample(type: t, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: value), start: start, end: end)
        case "mindfulness_min":
            guard let t = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return .failure("Unsupported metric.") }
            let sessionEnd = max(end, start.addingTimeInterval(value * 60))
            sample = HKCategorySample(type: t, value: HKCategoryValue.notApplicable.rawValue, start: start, end: sessionEnd)
        default:
            return .failure("Unsupported writable metric '\(metric)'. Use water_ml, caffeine_mg, weight_kg, or mindfulness_min.")
        }
        do {
            try await box.store.save(sample)
            return .success(.object(["saved": .bool(true), "metric": .string(metric), "value": .double(value)]))
        } catch {
            return .failure("Failed to write health sample: \(error.localizedDescription)")
        }
    }

    private func metricDescriptor(_ metric: String) -> (HKQuantityTypeIdentifier, HKUnit, String)? {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        switch metric {
        case "steps": return (.stepCount, .count(), "count")
        case "heart_rate": return (.heartRate, bpm, "bpm")
        case "resting_hr": return (.restingHeartRate, bpm, "bpm")
        case "hrv": return (.heartRateVariabilitySDNN, .secondUnit(with: .milli), "ms")
        case "spo2": return (.oxygenSaturation, .percent(), "fraction")
        case "respiratory_rate": return (.respiratoryRate, bpm, "breaths/min")
        case "active_energy": return (.activeEnergyBurned, .kilocalorie(), "kcal")
        case "distance": return (.distanceWalkingRunning, .meter(), "m")
        case "weight": return (.bodyMass, .gramUnit(with: .kilo), "kg")
        case "water": return (.dietaryWater, .literUnit(with: .milli), "mL")
        case "caffeine": return (.dietaryCaffeine, .gramUnit(with: .milli), "mg")
        default: return nil
        }
    }

    /// One HKSampleQuery, newest first. A query error is thrown: it is not "no data".
    private func fetch(_ type: HKSampleType, _ pred: NSPredicate, limit: Int) async throws -> [HKSample] {
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: pred, limit: limit, sortDescriptors: [sort]) { _, results, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: results ?? []) }
            }
            box.store.execute(query)
        }
    }

    /// One HKStatisticsQuery. HealthKit reports "no samples in range" as an error: that is nil here.
    private func statistic(_ id: HKQuantityTypeIdentifier, _ options: HKStatisticsOptions, unit: HKUnit, from: Date, to: Date) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return nil }
        let pred = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: pred, options: options) { _, stats, error in
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(throwing: error)
                } else {
                    let quantity = options == .cumulativeSum ? stats?.sumQuantity() : stats?.averageQuantity()
                    continuation.resume(returning: quantity?.doubleValue(for: unit))
                }
            }
            box.store.execute(query)
        }
    }

    private func sumQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date) async throws -> Double? {
        try await statistic(id, .cumulativeSum, unit: unit, from: from, to: to)
    }

    private func avgQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date) async throws -> Double? {
        try await statistic(id, .discreteAverage, unit: unit, from: from, to: to)
    }

    private func latestQuantity(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return nil }
        let pred = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        let sample = try await fetch(type, pred, limit: 1).first as? HKQuantitySample
        return sample?.quantity.doubleValue(for: unit)
    }

    private func totalSleepHours(from: Date, to: Date) async throws -> Double {
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return 0 }
        let pred = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        // No limit: a capped query sums an arbitrary part of a long range.
        let samples = try await fetch(sleepType, pred, limit: HKObjectQueryNoLimit).compactMap { $0 as? HKCategorySample }
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
        ]
        let totalSeconds = samples
            .filter { asleepValues.contains($0.value) }
            .reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
        return totalSeconds / 3600.0
    }

    private func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "running"
        case .walking: "walking"
        case .cycling: "cycling"
        case .swimming: "swimming"
        case .hiking: "hiking"
        case .yoga: "yoga"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "strength"
        case .highIntensityIntervalTraining: "hiit"
        case .rowing: "rowing"
        case .tennis: "tennis"
        default: "workout_\(type.rawValue)"
        }
    }
    #endif
}

#if os(iOS)
private final class HealthStoreBox: @unchecked Sendable {
    let store = HKHealthStore()
}
#endif
