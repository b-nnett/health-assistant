import Foundation
import HealthKit

enum HealthKitServiceError: LocalizedError {
    case unavailable
    case unsupportedMetric
    case authorizationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Health data is not available on this device."
        case .unsupportedMetric:
            "This HealthKit metric is not supported on this device."
        case .authorizationFailed(let message):
            "Health permissions are required. \(message)"
        }
    }
}

final class HealthKitService: @unchecked Sendable {
    let healthStore = HKHealthStore()
    private let enrollmentKey = "healthkitEnrollmentCompleted"

    var hasCompletedEnrollment: Bool {
        UserDefaults.standard.bool(forKey: enrollmentKey)
    }

    var authorizationReadTypes: Set<HKObjectType> {
        HealthDataCatalog.authorizationReadObjectTypes
    }

    func validateReadAuthorizationRequest() throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthKitServiceError.unavailable
        }

        guard !authorizationReadTypes.isEmpty else {
            throw HealthKitServiceError.unsupportedMetric
        }
    }

    func markEnrollmentCompleted() {
        UserDefaults.standard.set(true, forKey: enrollmentKey)
    }

    func loadDashboard(period: HealthPeriod = .dashboardDefault()) async -> [HealthMetricSnapshot] {
        let descriptors = HealthDataCatalog.supportedMetrics
        return await withTaskGroup(of: HealthMetricSnapshot?.self) { group in
            for descriptor in descriptors {
                group.addTask {
                    try? await self.loadSnapshot(for: descriptor, period: period)
                }
            }

            var snapshots: [HealthMetricSnapshot] = []
            for await snapshot in group {
                if let snapshot {
                    snapshots.append(snapshot)
                }
            }

            return snapshots.sorted { lhs, rhs in
                if lhs.descriptor.category.rawValue == rhs.descriptor.category.rawValue {
                    return lhs.descriptor.displayName < rhs.descriptor.displayName
                }
                return lhs.descriptor.category.rawValue < rhs.descriptor.category.rawValue
            }
        }
    }

    func loadSnapshot(for descriptor: HealthMetricDescriptor, period: HealthPeriod) async throws -> HealthMetricSnapshot {
        switch descriptor.kind {
        case .quantity:
            return try await loadQuantitySnapshot(for: descriptor, period: period)
        case .category, .workout, .correlation:
            return try await loadSampleBackedSnapshot(for: descriptor, period: period)
        case .characteristic:
            return loadCharacteristicSnapshot(for: descriptor, period: period)
        }
    }

    func overview(period: HealthPeriod = .last72Hours) async -> String {
        let snapshots = await loadDashboard(period: period)
            .filter(\.isAvailable)
            .prefix(12)

        guard !snapshots.isEmpty else {
            return "No HealthKit samples were available for \(period.accessibilityTitle.lowercased())."
        }

        return snapshots.map { snapshot in
            "\(snapshot.descriptor.displayName): \(snapshot.formattedValue)"
        }
        .joined(separator: "\n")
    }

    func dataSummary(type: String?, period: HealthPeriod) async -> String {
        guard let descriptor = HealthDataCatalog.descriptor(for: type) else {
            let known = HealthDataCatalog.defaultOverviewMetrics.map(\.slug).joined(separator: ", ")
            return "Unknown health data type. Common types: \(known)."
        }

        do {
            let snapshot = try await loadSnapshot(for: descriptor, period: period)
            guard snapshot.isAvailable else {
                return "\(descriptor.displayName): no samples available for \(period.accessibilityTitle.lowercased())."
            }

            var lines = [
                "\(descriptor.displayName) for \(period.accessibilityTitle.lowercased()): \(snapshot.formattedValue)"
            ]

            let recentPoints = snapshot.points.suffix(8).map {
                "\($0.date.formatted(date: .abbreviated, time: .shortened)): \(format($0.value, unit: descriptor.unit))"
            }
            if !recentPoints.isEmpty {
                lines.append("Recent buckets:")
                lines.append(contentsOf: recentPoints)
            }

            if !snapshot.samples.isEmpty {
                lines.append("Recent samples:")
                lines.append(contentsOf: snapshot.samples.prefix(5).map { "\($0.title): \($0.value) \($0.subtitle)" })
            }

            if descriptor.kind == .workout {
                let workoutHeartRate = await workoutHeartRateSummary(period: period, matching: nil, limit: 5)
                if !workoutHeartRate.isEmpty {
                    lines.append("")
                    lines.append(workoutHeartRate)
                }
            }

            return lines.joined(separator: "\n")
        } catch {
            return "\(descriptor.displayName): \(error.localizedDescription)"
        }
    }

    func workoutHeartRateSummary(period: HealthPeriod = .thirtyDays, matching text: String?, limit: Int = 5) async -> String {
        guard let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
            return ""
        }

        do {
            let workouts = try await recentWorkouts(period: period, matching: text, limit: limit)
            guard !workouts.isEmpty else { return "" }

            var lines = ["Workout-specific heart-rate detail:"]
            for workout in workouts {
                let predicate = HKQuery.predicateForSamples(
                    withStart: workout.startDate,
                    end: workout.endDate,
                    options: .strictStartDate
                )
                let samples = try await quantitySamples(
                    type: heartRateType,
                    predicate: predicate,
                    limit: HKObjectQueryNoLimit,
                    ascending: true
                )
                lines.append(workoutHeartRateLine(workout: workout, heartRateSamples: samples))
            }

            return lines.joined(separator: "\n")
        } catch {
            return "Workout-specific heart-rate detail: unavailable (\(error.localizedDescription))"
        }
    }

    private func loadQuantitySnapshot(for descriptor: HealthMetricDescriptor, period: HealthPeriod) async throws -> HealthMetricSnapshot {
        guard let quantityType = HealthDataCatalog.sampleType(for: descriptor) as? HKQuantityType else {
            throw HealthKitServiceError.unsupportedMetric
        }

        if descriptor.aggregation == .mostRecent {
            let sample = try await mostRecentQuantitySample(type: quantityType)
            let value = sample?.quantity.doubleValue(for: descriptor.unit.hkUnit)
            return HealthMetricSnapshot(
                descriptor: descriptor,
                value: value,
                formattedValue: value.map { format($0, unit: descriptor.unit) } ?? "No data",
                period: period,
                points: value.map { [HealthDataPoint(date: sample?.startDate ?? Date(), endDate: sample?.endDate ?? Date(), value: $0)] } ?? [],
                samples: [],
                sleepSegments: [],
                lastUpdated: sample?.endDate,
                isAvailable: value != nil
            )
        }

        let points: [HealthDataPoint]
        if descriptor.aggregation == .sum, quantityType.aggregationStyle == .cumulative {
            points = try await cumulativeStatisticsPoints(type: quantityType, descriptor: descriptor, period: period)
        } else {
            points = try await quantitySamplePoints(type: quantityType, descriptor: descriptor, period: period)
        }

        let aggregateValue = aggregate(points: points, descriptor: descriptor)
        return HealthMetricSnapshot(
            descriptor: descriptor,
            value: aggregateValue,
            formattedValue: aggregateValue.map { format($0, unit: descriptor.unit) } ?? "No data",
            period: period,
            points: points,
            samples: [],
            sleepSegments: [],
            lastUpdated: points.last?.endDate,
            isAvailable: aggregateValue != nil
        )
    }

    private func loadSampleBackedSnapshot(for descriptor: HealthMetricDescriptor, period: HealthPeriod) async throws -> HealthMetricSnapshot {
        guard let sampleType = HealthDataCatalog.sampleType(for: descriptor) else {
            throw HealthKitServiceError.unsupportedMetric
        }

        let now = Date()
        let window = sampleQueryWindow(for: descriptor, period: period, now: now)
        let start = window.start
        let end = window.end
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples = try await samples(type: sampleType, predicate: predicate, limit: HKObjectQueryNoLimit)
        let points = bucket(samples: samples, descriptor: descriptor, period: period, start: start, end: end)
        let sleepSegments = descriptor.slug == "sleep" ? sleepSegments(from: samples) : []
        let value = aggregate(points: points, descriptor: descriptor) ?? (samples.isEmpty ? nil : Double(samples.count))
        let rows = samples.prefix(10).map { sampleDisplay($0, descriptor: descriptor) }

        return HealthMetricSnapshot(
            descriptor: descriptor,
            value: value,
            formattedValue: value.map { format($0, unit: descriptor.unit) } ?? "No data",
            period: period,
            points: points,
            samples: rows,
            sleepSegments: sleepSegments,
            lastUpdated: samples.first?.endDate,
            isAvailable: value != nil || !sleepSegments.isEmpty
        )
    }

    private func loadCharacteristicSnapshot(for descriptor: HealthMetricDescriptor, period: HealthPeriod) -> HealthMetricSnapshot {
        let value = characteristicValue(for: descriptor)
        return HealthMetricSnapshot(
            descriptor: descriptor,
            value: nil,
            formattedValue: value ?? "No data",
            period: period,
            points: [],
            samples: value.map { [HealthSampleDisplay(title: descriptor.displayName, subtitle: "Profile", value: $0)] } ?? [],
            sleepSegments: [],
            lastUpdated: nil,
            isAvailable: value != nil
        )
    }

    private func cumulativeStatisticsPoints(type: HKQuantityType, descriptor: HealthMetricDescriptor, period: HealthPeriod) async throws -> [HealthDataPoint] {
        let now = Date()
        let start = period.startDate(now: now)
        let end = period.endDate(now: now)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let anchor = Calendar.current.startOfDay(for: start)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: anchor,
                intervalComponents: period.bucketInterval
            )

            query.initialResultsHandler = { _, results, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let results else {
                    continuation.resume(returning: [])
                    return
                }

                var points: [HealthDataPoint] = []
                results.enumerateStatistics(from: start, to: end) { statistics, _ in
                    if let value = statistics.sumQuantity()?.doubleValue(for: descriptor.unit.hkUnit), value.isFinite {
                        points.append(HealthDataPoint(date: statistics.startDate, endDate: min(statistics.endDate, end), value: value))
                    }
                }
                continuation.resume(returning: points)
            }

            healthStore.execute(query)
        }
    }

    private func quantitySamplePoints(type: HKQuantityType, descriptor: HealthMetricDescriptor, period: HealthPeriod) async throws -> [HealthDataPoint] {
        let now = Date()
        let start = period.startDate(now: now)
        let end = period.endDate(now: now)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples = try await quantitySamples(type: type, predicate: predicate, limit: HKObjectQueryNoLimit)
        return bucket(quantitySamples: samples, descriptor: descriptor, period: period, start: start, end: end)
    }

    private func mostRecentQuantitySample(type: HKQuantityType) async throws -> HKQuantitySample? {
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: samples?.first as? HKQuantitySample)
            }
            healthStore.execute(query)
        }
    }

    private func samples(type: HKSampleType, predicate: NSPredicate, limit: Int) async throws -> [HKSample] {
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: samples ?? [])
            }
            healthStore.execute(query)
        }
    }

    private func quantitySamples(type: HKQuantityType, predicate: NSPredicate, limit: Int, ascending: Bool = false) async throws -> [HKQuantitySample] {
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: ascending)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: samples?.compactMap { $0 as? HKQuantitySample } ?? [])
            }
            healthStore.execute(query)
        }
    }

    private func recentWorkouts(period: HealthPeriod, matching text: String?, limit: Int) async throws -> [HKWorkout] {
        let now = Date()
        let start = period.startDate(now: now)
        let end = period.endDate(now: now)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let workouts = try await samples(type: HKObjectType.workoutType(), predicate: predicate, limit: 50)
            .compactMap { $0 as? HKWorkout }

        let normalized = text?.lowercased() ?? ""
        let wantsRun = normalized.contains("run") || normalized.contains("running")
        let filtered = wantsRun ? workouts.filter { $0.workoutActivityType == .running } : workouts

        return Array(filtered.prefix(limit))
    }

    private func workoutHeartRateLine(workout: HKWorkout, heartRateSamples: [HKQuantitySample]) -> String {
        let durationMinutes = workout.duration / 60
        var parts = [
            "\(workout.workoutActivityType.displayName)",
            workout.startDate.formatted(date: .abbreviated, time: .shortened),
            format(durationMinutes, unit: .minute)
        ]

        if let distance = workout.totalDistance?.doubleValue(for: .meterUnit(with: .kilo)), distance.isFinite, distance > 0 {
            parts.append(format(distance, unit: .kilometer))
        }

        if let energy = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()), energy.isFinite, energy > 0 {
            parts.append(format(energy, unit: .kilocalorie))
        }

        let values = heartRateSamples
            .map { $0.quantity.doubleValue(for: HealthUnitSpec.countPerMinute.hkUnit) }
            .filter(\.isFinite)

        guard !values.isEmpty else {
            return "- \(parts.joined(separator: ", ")): no heart-rate samples found within this workout window."
        }

        let average = values.reduce(0, +) / Double(values.count)
        let minimum = values.min() ?? average
        let maximum = values.max() ?? average
        let curve = heartRateCurve(samples: heartRateSamples)

        var line = "- \(parts.joined(separator: ", ")): HR avg \(format(average, unit: .countPerMinute)), min \(format(minimum, unit: .countPerMinute)), max \(format(maximum, unit: .countPerMinute)), \(values.count) samples"
        if !curve.isEmpty {
            line += ". Throughout: \(curve)"
        }
        return line
    }

    private func heartRateCurve(samples: [HKQuantitySample]) -> String {
        let unit = HealthUnitSpec.countPerMinute.hkUnit
        let calendar = Calendar.current
        var minuteBuckets: [Date: [Double]] = [:]

        for sample in samples {
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: sample.startDate)
            guard let minute = calendar.date(from: components) else { continue }
            let value = sample.quantity.doubleValue(for: unit)
            guard value.isFinite else { continue }
            minuteBuckets[minute, default: []].append(value)
        }

        let points = minuteBuckets
            .compactMap { entry -> (Date, Double)? in
                guard !entry.value.isEmpty else { return nil }
                return (entry.key, entry.value.reduce(0, +) / Double(entry.value.count))
            }
            .sorted { $0.0 < $1.0 }

        let sampledPoints = evenlySample(points, limit: 16)
        return sampledPoints
            .map { "\($0.0.formatted(date: .omitted, time: .shortened)) \(format($0.1, unit: .countPerMinute))" }
            .joined(separator: ", ")
    }

    private func evenlySample(_ points: [(Date, Double)], limit: Int) -> [(Date, Double)] {
        guard points.count > limit, limit > 1 else { return points }

        return (0..<limit).map { index in
            let sourceIndex = Int((Double(index) * Double(points.count - 1) / Double(limit - 1)).rounded())
            return points[sourceIndex]
        }
    }

    private func sampleQueryWindow(for descriptor: HealthMetricDescriptor, period: HealthPeriod, now: Date, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let end = period.endDate(now: now, calendar: calendar)

        guard descriptor.slug == "sleep", period == .today || period == .yesterday else {
            return (period.startDate(now: now, calendar: calendar), end)
        }

        let dayStart = period.startDate(now: now, calendar: calendar)
        let sleepStart = calendar.date(byAdding: .hour, value: -6, to: dayStart) ?? dayStart
        return (sleepStart, end)
    }

    private func sleepSegments(from samples: [HKSample]) -> [SleepStageSegment] {
        samples
            .compactMap { sample -> SleepStageSegment? in
                guard let categorySample = sample as? HKCategorySample,
                      let stage = sleepStage(for: categorySample) else {
                    return nil
                }

                return SleepStageSegment(
                    stage: stage,
                    startDate: categorySample.startDate,
                    endDate: categorySample.endDate
                )
            }
            .sorted { $0.startDate < $1.startDate }
    }

    private func isAsleepSample(_ sample: HKSample) -> Bool {
        guard let categorySample = sample as? HKCategorySample else { return true }
        return sleepStage(for: categorySample).map { $0 != .awake } ?? false
    }

    private func sleepStage(for sample: HKCategorySample) -> SleepStage? {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: sample.value) else { return nil }

        switch value {
        case .awake:
            return .awake
        case .asleepREM:
            return .rem
        case .asleepDeep:
            return .deep
        case .asleepCore, .asleep, .asleepUnspecified:
            return .core
        case .inBed:
            return nil
        @unknown default:
            return nil
        }
    }

    private func bucket(samples: [HKSample], descriptor: HealthMetricDescriptor, period: HealthPeriod, start: Date, end: Date) -> [HealthDataPoint] {
        var buckets: [Date: Double] = [:]
        let calendar = Calendar.current

        for sample in samples {
            let bucketStart: Date
            switch period {
            case .today, .yesterday:
                let components = calendar.dateComponents([.year, .month, .day, .hour], from: sample.startDate)
                bucketStart = calendar.date(from: components) ?? sample.startDate
            case .last72Hours:
                let hour = calendar.component(.hour, from: sample.startDate)
                let flooredHour = (hour / 6) * 6
                var components = calendar.dateComponents([.year, .month, .day], from: sample.startDate)
                components.hour = flooredHour
                bucketStart = calendar.date(from: components) ?? sample.startDate
            case .sevenDays, .thirtyDays:
                bucketStart = calendar.startOfDay(for: sample.startDate)
            case .sixMonths:
                bucketStart = calendar.dateInterval(of: .weekOfYear, for: sample.startDate)?.start ?? calendar.startOfDay(for: sample.startDate)
            case .oneYear:
                let components = calendar.dateComponents([.year, .month], from: sample.startDate)
                bucketStart = calendar.date(from: components) ?? sample.startDate
            }

            let increment: Double
            if descriptor.aggregation == .duration {
                if descriptor.slug == "sleep", !isAsleepSample(sample) {
                    continue
                }
                increment = sample.endDate.timeIntervalSince(sample.startDate) / descriptor.unit.secondsDivisor
            } else {
                increment = 1
            }
            buckets[bucketStart, default: 0] += increment
        }

        return buckets
            .map {
                let bucketEnd = calendar.date(byAdding: period.bucketInterval, to: $0.key) ?? end
                return HealthDataPoint(date: $0.key, endDate: min(bucketEnd, end), value: $0.value)
            }
            .filter { $0.date >= start && $0.date <= end }
            .sorted { $0.date < $1.date }
    }

    private func bucket(quantitySamples: [HKQuantitySample], descriptor: HealthMetricDescriptor, period: HealthPeriod, start: Date, end: Date) -> [HealthDataPoint] {
        var buckets: [Date: [Double]] = [:]
        let calendar = Calendar.current

        for sample in quantitySamples {
            let bucketStart = bucketStart(for: sample.startDate, period: period, calendar: calendar)
            let value = sample.quantity.doubleValue(for: descriptor.unit.hkUnit)
            guard value.isFinite else { continue }
            buckets[bucketStart, default: []].append(value)
        }

        return buckets
            .compactMap { entry -> HealthDataPoint? in
                guard let value = aggregate(values: entry.value, descriptor: descriptor) else { return nil }
                let bucketEnd = calendar.date(byAdding: period.bucketInterval, to: entry.key) ?? end
                let endDate = min(bucketEnd, end)
                return HealthDataPoint(date: entry.key, endDate: endDate, value: value)
            }
            .filter { $0.date >= start && $0.date <= end }
            .sorted { $0.date < $1.date }
    }

    private func bucketStart(for date: Date, period: HealthPeriod, calendar: Calendar) -> Date {
        switch period {
        case .today, .yesterday:
            let components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            return calendar.date(from: components) ?? date
        case .last72Hours:
            let hour = calendar.component(.hour, from: date)
            let flooredHour = (hour / 6) * 6
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.hour = flooredHour
            return calendar.date(from: components) ?? date
        case .sevenDays, .thirtyDays:
            return calendar.startOfDay(for: date)
        case .sixMonths:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .oneYear:
            let components = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: components) ?? date
        }
    }

    private func aggregate(values: [Double], descriptor: HealthMetricDescriptor) -> Double? {
        guard !values.isEmpty else { return nil }
        switch descriptor.aggregation {
        case .sum, .duration, .count:
            return values.reduce(0, +)
        case .average:
            return values.reduce(0, +) / Double(values.count)
        case .mostRecent:
            return values.first
        }
    }

    private func aggregate(points: [HealthDataPoint], descriptor: HealthMetricDescriptor) -> Double? {
        guard !points.isEmpty else { return nil }
        switch descriptor.aggregation {
        case .sum, .duration, .count:
            return points.reduce(0) { $0 + $1.value }
        case .average:
            return points.reduce(0) { $0 + $1.value } / Double(points.count)
        case .mostRecent:
            return points.last?.value
        }
    }

    private func sampleDisplay(_ sample: HKSample, descriptor: HealthMetricDescriptor) -> HealthSampleDisplay {
        let duration = sample.endDate.timeIntervalSince(sample.startDate)
        let value: String
        if let workout = sample as? HKWorkout {
            value = "\(workout.workoutActivityType.displayName) - \(format(duration / 60, unit: .minute))"
        } else if descriptor.aggregation == .duration {
            value = format(duration / descriptor.unit.secondsDivisor, unit: descriptor.unit)
        } else {
            value = "1"
        }

        return HealthSampleDisplay(
            title: descriptor.displayName,
            subtitle: sample.startDate.formatted(date: .abbreviated, time: .shortened),
            value: value
        )
    }

    private func characteristicValue(for descriptor: HealthMetricDescriptor) -> String? {
        do {
            switch descriptor.slug {
            case "biological-sex":
                return try healthStore.biologicalSex().biologicalSex.displayName
            case "blood-type":
                return try healthStore.bloodType().bloodType.displayName
            case "date-of-birth":
                let components = try healthStore.dateOfBirthComponents()
                if let date = Calendar.current.date(from: components) {
                    return date.formatted(date: .abbreviated, time: .omitted)
                }
                return nil
            case "wheelchair-use":
                return try healthStore.wheelchairUse().wheelchairUse.displayName
            default:
                return nil
            }
        } catch {
            return nil
        }
    }
}

extension HealthUnitSpec {
    var hkUnit: HKUnit {
        switch self {
        case .count:
            return .count()
        case .countPerMinute:
            return HKUnit.count().unitDivided(by: .minute())
        case .kilocalorie:
            return .kilocalorie()
        case .meter:
            return .meter()
        case .kilometer:
            return .meterUnit(with: .kilo)
        case .kilogram:
            return .gramUnit(with: .kilo)
        case .gram:
            return .gram()
        case .milligram:
            return .gramUnit(with: .milli)
        case .microgram:
            return .gramUnit(with: .micro)
        case .liter:
            return .liter()
        case .milliliter:
            return .literUnit(with: .milli)
        case .percent:
            return .percent()
        case .millimeterOfMercury:
            return .millimeterOfMercury()
        case .celsius:
            return .degreeCelsius()
        case .millisecond:
            return .secondUnit(with: .milli)
        case .hour:
            return .hour()
        case .minute:
            return .minute()
        case .second:
            return .second()
        case .milliliterPerKilogramMinute:
            return HKUnit(from: "mL/kg*min")
        case .decibelA:
            return HKUnit(from: "dBASPL")
        case .watt:
            return .watt()
        case .meterPerSecond:
            return HKUnit.meter().unitDivided(by: .second())
        case .meterPerSecondSquared:
            return HKUnit.meter().unitDivided(by: .second()).unitDivided(by: .second())
        }
    }

    var secondsDivisor: Double {
        switch self {
        case .hour:
            return 3600
        case .minute:
            return 60
        default:
            return 1
        }
    }
}

func format(_ value: Double, unit: HealthUnitSpec) -> String {
    if unit == .hour {
        let totalMinutes = Int((value * 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0, minutes > 0 {
            return "\(hours) hr \(minutes) min"
        } else if hours > 0 {
            return "\(hours) hr"
        } else {
            return "\(minutes) min"
        }
    }

    let formatter = NumberFormatter()
    formatter.maximumFractionDigits = value >= 100 ? 0 : 1
    formatter.minimumFractionDigits = 0
    formatter.usesGroupingSeparator = true

    let displayValue: Double
    if unit == .percent {
        displayValue = value <= 1 ? value * 100 : value
    } else {
        displayValue = value
    }

    let number = formatter.string(from: NSNumber(value: displayValue)) ?? "\(displayValue)"
    return unit.displaySymbol.isEmpty ? number : "\(number) \(unit.displaySymbol)"
}

private extension HKBiologicalSex {
    var displayName: String {
        switch self {
        case .female: "Female"
        case .male: "Male"
        case .other: "Other"
        case .notSet: "Not set"
        @unknown default: "Unknown"
        }
    }
}

private extension HKBloodType {
    var displayName: String {
        switch self {
        case .aPositive: "A+"
        case .aNegative: "A-"
        case .bPositive: "B+"
        case .bNegative: "B-"
        case .abPositive: "AB+"
        case .abNegative: "AB-"
        case .oPositive: "O+"
        case .oNegative: "O-"
        case .notSet: "Not set"
        @unknown default: "Unknown"
        }
    }
}

private extension HKWheelchairUse {
    var displayName: String {
        switch self {
        case .yes: "Uses wheelchair"
        case .no: "Does not use wheelchair"
        case .notSet: "Not set"
        @unknown default: "Unknown"
        }
    }
}

private extension HKWorkoutActivityType {
    var displayName: String {
        switch self {
        case .running: "Running"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .traditionalStrengthTraining: "Strength"
        case .functionalStrengthTraining: "Functional Strength"
        case .highIntensityIntervalTraining: "HIIT"
        case .yoga: "Yoga"
        case .mindAndBody: "Mind and Body"
        case .coreTraining: "Core"
        case .mixedCardio: "Cardio"
        case .other: "Workout"
        default: "Workout"
        }
    }
}
