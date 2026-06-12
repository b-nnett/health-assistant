import Foundation
import HealthKit

enum HealthDataCatalog {
    static let metrics: [HealthMetricDescriptor] = quantityMetrics + categoryMetrics + correlationMetrics + characteristicMetrics + workoutMetrics

    static var supportedMetrics: [HealthMetricDescriptor] {
        metrics.filter { sampleType(for: $0) != nil || $0.kind == .characteristic }
    }

    static var readableObjectTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()
        for descriptor in supportedMetrics {
            if let type = objectType(for: descriptor) {
                types.insert(type)
            }
        }
        return types
    }

    static var authorizationReadObjectTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()
        for descriptor in supportedMetrics where descriptor.kind != .correlation {
            guard let type = objectType(for: descriptor) else { continue }
            if type.requiresPerObjectAuthorization() {
                continue
            }
            types.insert(type)
        }
        return types
    }

    static func descriptor(for slugOrAlias: String?) -> HealthMetricDescriptor? {
        guard let slugOrAlias, !slugOrAlias.isEmpty else { return nil }
        let normalized = slugOrAlias.lowercased().replacingOccurrences(of: "_", with: "-")
        return supportedMetrics.first { descriptor in
            descriptor.slug == normalized ||
                descriptor.displayName.lowercased() == slugOrAlias.lowercased() ||
                descriptor.aliases.contains { $0.lowercased() == slugOrAlias.lowercased() }
        }
    }

    static func relevantMetrics(for text: String, limit: Int = 4) -> [HealthMetricDescriptor] {
        let matches = supportedMetrics.filter { $0.matches(text) }
        if !matches.isEmpty {
            return Array(matches.prefix(limit))
        }
        return Array(defaultOverviewMetrics.prefix(limit))
    }

    static var defaultOverviewMetrics: [HealthMetricDescriptor] {
        ["steps", "active-energy", "sleep", "heart-rate", "resting-heart-rate", "workouts"]
            .compactMap(descriptor(for:))
    }

    static func objectType(for descriptor: HealthMetricDescriptor) -> HKObjectType? {
        switch descriptor.kind {
        case .quantity:
            return HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: descriptor.identifier))
        case .category:
            return HKObjectType.categoryType(forIdentifier: HKCategoryTypeIdentifier(rawValue: descriptor.identifier))
        case .correlation:
            return HKObjectType.correlationType(forIdentifier: HKCorrelationTypeIdentifier(rawValue: descriptor.identifier))
        case .workout:
            return HKObjectType.workoutType()
        case .characteristic:
            return HKObjectType.characteristicType(forIdentifier: HKCharacteristicTypeIdentifier(rawValue: descriptor.identifier))
        }
    }

    static func sampleType(for descriptor: HealthMetricDescriptor) -> HKSampleType? {
        objectType(for: descriptor) as? HKSampleType
    }

    private static func quantity(
        _ slug: String,
        _ displayName: String,
        _ identifier: String,
        category: HealthMetricCategory,
        symbol: String,
        unit: HealthUnitSpec,
        aggregation: HealthAggregation,
        chartStyle: HealthChartStyle = .line,
        aliases: [String] = []
    ) -> HealthMetricDescriptor {
        HealthMetricDescriptor(
            slug: slug,
            displayName: displayName,
            category: category,
            symbol: symbol,
            kind: .quantity,
            identifier: identifier,
            unit: unit,
            aggregation: aggregation,
            chartStyle: chartStyle,
            aliases: aliases
        )
    }

    private static func category(
        _ slug: String,
        _ displayName: String,
        _ identifier: String,
        group: HealthMetricCategory,
        symbol: String,
        unit: HealthUnitSpec = .count,
        aggregation: HealthAggregation = .count,
        aliases: [String] = []
    ) -> HealthMetricDescriptor {
        HealthMetricDescriptor(
            slug: slug,
            displayName: displayName,
            category: group,
            symbol: symbol,
            kind: .category,
            identifier: identifier,
            unit: unit,
            aggregation: aggregation,
            chartStyle: .bar,
            aliases: aliases
        )
    }

    private static let quantityMetrics: [HealthMetricDescriptor] = [
        quantity("steps", "Steps", "HKQuantityTypeIdentifierStepCount", category: .activity, symbol: "shoeprints.fill", unit: .count, aggregation: .sum, chartStyle: .bar, aliases: ["step count"]),
        quantity("active-energy", "Active Energy", "HKQuantityTypeIdentifierActiveEnergyBurned", category: .activity, symbol: "flame.fill", unit: .kilocalorie, aggregation: .sum, chartStyle: .bar, aliases: ["calories", "active calories"]),
        quantity("basal-energy", "Resting Energy", "HKQuantityTypeIdentifierBasalEnergyBurned", category: .activity, symbol: "flame", unit: .kilocalorie, aggregation: .sum, chartStyle: .bar, aliases: ["basal energy"]),
        quantity("exercise-minutes", "Exercise Minutes", "HKQuantityTypeIdentifierAppleExerciseTime", category: .activity, symbol: "figure.run", unit: .minute, aggregation: .sum, chartStyle: .bar, aliases: ["exercise"]),
        quantity("stand-time", "Stand Time", "HKQuantityTypeIdentifierAppleStandTime", category: .activity, symbol: "figure.stand", unit: .minute, aggregation: .sum, chartStyle: .bar, aliases: ["standing"]),
        quantity("distance-walking-running", "Walking + Running Distance", "HKQuantityTypeIdentifierDistanceWalkingRunning", category: .activity, symbol: "figure.walk", unit: .kilometer, aggregation: .sum, chartStyle: .bar, aliases: ["distance"]),
        quantity("distance-cycling", "Cycling Distance", "HKQuantityTypeIdentifierDistanceCycling", category: .activity, symbol: "bicycle", unit: .kilometer, aggregation: .sum, chartStyle: .bar, aliases: ["bike distance"]),
        quantity("flights-climbed", "Flights Climbed", "HKQuantityTypeIdentifierFlightsClimbed", category: .activity, symbol: "stairs", unit: .count, aggregation: .sum, chartStyle: .bar, aliases: ["stairs"]),
        quantity("heart-rate", "Heart Rate", "HKQuantityTypeIdentifierHeartRate", category: .heart, symbol: "heart.fill", unit: .countPerMinute, aggregation: .average, aliases: ["pulse"]),
        quantity("resting-heart-rate", "Resting Heart Rate", "HKQuantityTypeIdentifierRestingHeartRate", category: .heart, symbol: "heart", unit: .countPerMinute, aggregation: .average, aliases: ["rhr"]),
        quantity("walking-heart-rate", "Walking Heart Rate", "HKQuantityTypeIdentifierWalkingHeartRateAverage", category: .heart, symbol: "heart.text.square", unit: .countPerMinute, aggregation: .average, aliases: ["walking pulse"]),
        quantity("heart-rate-variability", "Heart Rate Variability", "HKQuantityTypeIdentifierHeartRateVariabilitySDNN", category: .heart, symbol: "waveform.path.ecg", unit: .millisecond, aggregation: .average, aliases: ["hrv"]),
        quantity("oxygen-saturation", "Oxygen Saturation", "HKQuantityTypeIdentifierOxygenSaturation", category: .vitals, symbol: "lungs.fill", unit: .percent, aggregation: .average, aliases: ["spo2", "blood oxygen"]),
        quantity("respiratory-rate", "Respiratory Rate", "HKQuantityTypeIdentifierRespiratoryRate", category: .vitals, symbol: "lungs", unit: .countPerMinute, aggregation: .average, aliases: ["breathing rate"]),
        quantity("body-temperature", "Body Temperature", "HKQuantityTypeIdentifierBodyTemperature", category: .vitals, symbol: "thermometer.medium", unit: .celsius, aggregation: .average, aliases: ["temperature"]),
        quantity("blood-pressure-systolic", "Blood Pressure Systolic", "HKQuantityTypeIdentifierBloodPressureSystolic", category: .vitals, symbol: "gauge.with.dots.needle.67percent", unit: .millimeterOfMercury, aggregation: .average, aliases: ["systolic"]),
        quantity("blood-pressure-diastolic", "Blood Pressure Diastolic", "HKQuantityTypeIdentifierBloodPressureDiastolic", category: .vitals, symbol: "gauge.with.dots.needle.33percent", unit: .millimeterOfMercury, aggregation: .average, aliases: ["diastolic"]),
        quantity("blood-glucose", "Blood Glucose", "HKQuantityTypeIdentifierBloodGlucose", category: .vitals, symbol: "drop.fill", unit: .milligram, aggregation: .average, aliases: ["glucose"]),
        quantity("vo2-max", "VO2 Max", "HKQuantityTypeIdentifierVO2Max", category: .vitals, symbol: "lungs.fill", unit: .milliliterPerKilogramMinute, aggregation: .average, aliases: ["cardio fitness"]),
        quantity("body-mass", "Weight", "HKQuantityTypeIdentifierBodyMass", category: .body, symbol: "scalemass.fill", unit: .kilogram, aggregation: .mostRecent, aliases: ["body mass"]),
        quantity("body-fat", "Body Fat", "HKQuantityTypeIdentifierBodyFatPercentage", category: .body, symbol: "percent", unit: .percent, aggregation: .mostRecent, aliases: ["body fat percentage"]),
        quantity("body-mass-index", "Body Mass Index", "HKQuantityTypeIdentifierBodyMassIndex", category: .body, symbol: "number", unit: .count, aggregation: .mostRecent, aliases: ["bmi"]),
        quantity("lean-body-mass", "Lean Body Mass", "HKQuantityTypeIdentifierLeanBodyMass", category: .body, symbol: "figure.strengthtraining.traditional", unit: .kilogram, aggregation: .mostRecent, aliases: ["lean mass"]),
        quantity("height", "Height", "HKQuantityTypeIdentifierHeight", category: .body, symbol: "ruler", unit: .meter, aggregation: .mostRecent, aliases: []),
        quantity("waist-circumference", "Waist Circumference", "HKQuantityTypeIdentifierWaistCircumference", category: .body, symbol: "ruler.fill", unit: .meter, aggregation: .mostRecent, aliases: ["waist"]),
        quantity("dietary-energy", "Dietary Energy", "HKQuantityTypeIdentifierDietaryEnergyConsumed", category: .nutrition, symbol: "fork.knife", unit: .kilocalorie, aggregation: .sum, chartStyle: .bar, aliases: ["food calories"]),
        quantity("water", "Water", "HKQuantityTypeIdentifierDietaryWater", category: .nutrition, symbol: "drop.fill", unit: .liter, aggregation: .sum, chartStyle: .bar, aliases: ["hydration"]),
        quantity("protein", "Protein", "HKQuantityTypeIdentifierDietaryProtein", category: .nutrition, symbol: "takeoutbag.and.cup.and.straw.fill", unit: .gram, aggregation: .sum, chartStyle: .bar, aliases: []),
        quantity("carbohydrates", "Carbohydrates", "HKQuantityTypeIdentifierDietaryCarbohydrates", category: .nutrition, symbol: "leaf.fill", unit: .gram, aggregation: .sum, chartStyle: .bar, aliases: ["carbs"]),
        quantity("fat-total", "Total Fat", "HKQuantityTypeIdentifierDietaryFatTotal", category: .nutrition, symbol: "circle.hexagongrid.fill", unit: .gram, aggregation: .sum, chartStyle: .bar, aliases: ["fat"]),
        quantity("fiber", "Fiber", "HKQuantityTypeIdentifierDietaryFiber", category: .nutrition, symbol: "leaf", unit: .gram, aggregation: .sum, chartStyle: .bar, aliases: []),
        quantity("sugar", "Sugar", "HKQuantityTypeIdentifierDietarySugar", category: .nutrition, symbol: "cube.fill", unit: .gram, aggregation: .sum, chartStyle: .bar, aliases: []),
        quantity("sodium", "Sodium", "HKQuantityTypeIdentifierDietarySodium", category: .nutrition, symbol: "takeoutbag.and.cup.and.straw", unit: .milligram, aggregation: .sum, chartStyle: .bar, aliases: []),
        quantity("caffeine", "Caffeine", "HKQuantityTypeIdentifierDietaryCaffeine", category: .nutrition, symbol: "cup.and.saucer.fill", unit: .milligram, aggregation: .sum, chartStyle: .bar, aliases: ["coffee"]),
        quantity("walking-speed", "Walking Speed", "HKQuantityTypeIdentifierWalkingSpeed", category: .mobility, symbol: "figure.walk", unit: .meterPerSecond, aggregation: .average, aliases: []),
        quantity("walking-step-length", "Walking Step Length", "HKQuantityTypeIdentifierWalkingStepLength", category: .mobility, symbol: "arrow.left.and.right", unit: .meter, aggregation: .average, aliases: []),
        quantity("walking-asymmetry", "Walking Asymmetry", "HKQuantityTypeIdentifierWalkingAsymmetryPercentage", category: .mobility, symbol: "figure.walk.motion", unit: .percent, aggregation: .average, aliases: []),
        quantity("double-support", "Double Support", "HKQuantityTypeIdentifierWalkingDoubleSupportPercentage", category: .mobility, symbol: "figure.walk.diamond", unit: .percent, aggregation: .average, aliases: []),
        quantity("six-minute-walk", "Six-Minute Walk", "HKQuantityTypeIdentifierSixMinuteWalkTestDistance", category: .mobility, symbol: "timer", unit: .meter, aggregation: .average, aliases: ["six minute walk"]),
        quantity("stair-ascent-speed", "Stair Ascent Speed", "HKQuantityTypeIdentifierStairAscentSpeed", category: .mobility, symbol: "stairs", unit: .meterPerSecond, aggregation: .average, aliases: []),
        quantity("stair-descent-speed", "Stair Descent Speed", "HKQuantityTypeIdentifierStairDescentSpeed", category: .mobility, symbol: "stairs", unit: .meterPerSecond, aggregation: .average, aliases: []),
        quantity("environmental-audio", "Environmental Audio", "HKQuantityTypeIdentifierEnvironmentalAudioExposure", category: .other, symbol: "ear", unit: .decibelA, aggregation: .average, aliases: ["noise"]),
        quantity("headphone-audio", "Headphone Audio", "HKQuantityTypeIdentifierHeadphoneAudioExposure", category: .other, symbol: "headphones", unit: .decibelA, aggregation: .average, aliases: []),
        quantity("time-in-daylight", "Time in Daylight", "HKQuantityTypeIdentifierTimeInDaylight", category: .other, symbol: "sun.max.fill", unit: .minute, aggregation: .sum, chartStyle: .bar, aliases: ["daylight"]),
        quantity("uv-exposure", "UV Exposure", "HKQuantityTypeIdentifierUVExposure", category: .other, symbol: "sun.max", unit: .count, aggregation: .sum, chartStyle: .bar, aliases: ["uv"])
    ]

    private static let categoryMetrics: [HealthMetricDescriptor] = [
        category("sleep", "Sleep", "HKCategoryTypeIdentifierSleepAnalysis", group: .sleep, symbol: "bed.double.fill", unit: .hour, aggregation: .duration, aliases: ["sleep analysis", "asleep"]),
        category("mindful-minutes", "Mindful Minutes", "HKCategoryTypeIdentifierMindfulSession", group: .mindfulness, symbol: "brain.head.profile", unit: .minute, aggregation: .duration, aliases: ["mindfulness", "meditation"]),
        category("stand-hours", "Stand Hours", "HKCategoryTypeIdentifierAppleStandHour", group: .activity, symbol: "figure.stand", unit: .count, aggregation: .count, aliases: []),
        category("high-heart-rate-events", "High Heart Rate Events", "HKCategoryTypeIdentifierHighHeartRateEvent", group: .heart, symbol: "heart.trianglebadge.exclamationmark", aliases: ["high heart"]),
        category("low-heart-rate-events", "Low Heart Rate Events", "HKCategoryTypeIdentifierLowHeartRateEvent", group: .heart, symbol: "heart.slash", aliases: ["low heart"]),
        category("irregular-rhythm-events", "Irregular Rhythm Events", "HKCategoryTypeIdentifierIrregularHeartRhythmEvent", group: .heart, symbol: "waveform.path.ecg.rectangle", aliases: ["afib", "irregular rhythm"]),
        category("menstrual-flow", "Menstrual Flow", "HKCategoryTypeIdentifierMenstrualFlow", group: .reproductive, symbol: "drop.degreesign.fill", aliases: ["period"]),
        category("sexual-activity", "Sexual Activity", "HKCategoryTypeIdentifierSexualActivity", group: .reproductive, symbol: "heart.circle", aliases: []),
        category("toothbrushing", "Toothbrushing", "HKCategoryTypeIdentifierToothbrushingEvent", group: .other, symbol: "mouth.fill", aliases: ["brushing"])
    ]

    private static let correlationMetrics: [HealthMetricDescriptor] = [
        HealthMetricDescriptor(slug: "blood-pressure", displayName: "Blood Pressure", category: .vitals, symbol: "gauge.with.dots.needle.50percent", kind: .correlation, identifier: "HKCorrelationTypeIdentifierBloodPressure", unit: .millimeterOfMercury, aggregation: .mostRecent, chartStyle: .line, aliases: ["bp"]),
        HealthMetricDescriptor(slug: "food", displayName: "Food", category: .nutrition, symbol: "fork.knife.circle.fill", kind: .correlation, identifier: "HKCorrelationTypeIdentifierFood", unit: .count, aggregation: .count, chartStyle: .bar, aliases: ["meals"])
    ]

    private static let characteristicMetrics: [HealthMetricDescriptor] = [
        HealthMetricDescriptor(slug: "biological-sex", displayName: "Biological Sex", category: .body, symbol: "person.fill.questionmark", kind: .characteristic, identifier: "HKCharacteristicTypeIdentifierBiologicalSex", unit: .count, aggregation: .mostRecent, chartStyle: .bar, aliases: ["sex"]),
        HealthMetricDescriptor(slug: "blood-type", displayName: "Blood Type", category: .vitals, symbol: "drop.triangle.fill", kind: .characteristic, identifier: "HKCharacteristicTypeIdentifierBloodType", unit: .count, aggregation: .mostRecent, chartStyle: .bar, aliases: []),
        HealthMetricDescriptor(slug: "date-of-birth", displayName: "Date of Birth", category: .body, symbol: "birthday.cake.fill", kind: .characteristic, identifier: "HKCharacteristicTypeIdentifierDateOfBirth", unit: .count, aggregation: .mostRecent, chartStyle: .bar, aliases: ["age"]),
        HealthMetricDescriptor(slug: "wheelchair-use", displayName: "Wheelchair Use", category: .mobility, symbol: "figure.roll", kind: .characteristic, identifier: "HKCharacteristicTypeIdentifierWheelchairUse", unit: .count, aggregation: .mostRecent, chartStyle: .bar, aliases: [])
    ]

    private static let workoutMetrics: [HealthMetricDescriptor] = [
        HealthMetricDescriptor(slug: "workouts", displayName: "Workouts", category: .activity, symbol: "figure.run.circle.fill", kind: .workout, identifier: "HKWorkoutTypeIdentifier", unit: .minute, aggregation: .duration, chartStyle: .bar, aliases: ["training", "exercise", "exercise sessions", "run", "running", "workout"])
    ]
}
