import Foundation

enum HealthMetricCategory: String, CaseIterable, Codable, Sendable {
    case activity = "Activity"
    case body = "Body"
    case heart = "Heart"
    case vitals = "Vitals"
    case sleep = "Sleep"
    case nutrition = "Nutrition"
    case mobility = "Mobility"
    case mindfulness = "Mindfulness"
    case reproductive = "Reproductive Health"
    case clinical = "Health Records"
    case other = "Other"

    var symbol: String {
        switch self {
        case .activity: "figure.run"
        case .body: "figure"
        case .heart: "heart.fill"
        case .vitals: "waveform.path.ecg"
        case .sleep: "bed.double.fill"
        case .nutrition: "fork.knife"
        case .mobility: "figure.walk.motion"
        case .mindfulness: "brain.head.profile"
        case .reproductive: "calendar.badge.clock"
        case .clinical: "cross.case.fill"
        case .other: "staroflife.fill"
        }
    }
}

enum HealthMetricKind: String, Codable, Sendable {
    case quantity
    case category
    case workout
    case correlation
    case characteristic
}

enum HealthAggregation: String, Codable, Sendable {
    case sum
    case average
    case mostRecent
    case duration
    case count
}

enum HealthChartStyle: String, Codable, Sendable {
    case bar
    case line
}

enum HealthUnitSpec: String, Codable, Sendable {
    case count
    case countPerMinute
    case kilocalorie
    case meter
    case kilometer
    case kilogram
    case gram
    case milligram
    case microgram
    case liter
    case milliliter
    case percent
    case millimeterOfMercury
    case celsius
    case millisecond
    case hour
    case minute
    case second
    case milliliterPerKilogramMinute
    case decibelA
    case watt
    case meterPerSecond
    case meterPerSecondSquared

    var displaySymbol: String {
        switch self {
        case .count: ""
        case .countPerMinute: "bpm"
        case .kilocalorie: "kcal"
        case .meter: "m"
        case .kilometer: "km"
        case .kilogram: "kg"
        case .gram: "g"
        case .milligram: "mg"
        case .microgram: "mcg"
        case .liter: "L"
        case .milliliter: "mL"
        case .percent: "%"
        case .millimeterOfMercury: "mmHg"
        case .celsius: "C"
        case .millisecond: "ms"
        case .hour: "hr"
        case .minute: "min"
        case .second: "sec"
        case .milliliterPerKilogramMinute: "mL/kg/min"
        case .decibelA: "dB"
        case .watt: "W"
        case .meterPerSecond: "m/s"
        case .meterPerSecondSquared: "m/s2"
        }
    }
}

struct HealthMetricDescriptor: Identifiable, Hashable, Sendable {
    let slug: String
    let displayName: String
    let category: HealthMetricCategory
    let symbol: String
    let kind: HealthMetricKind
    let identifier: String
    let unit: HealthUnitSpec
    let aggregation: HealthAggregation
    let chartStyle: HealthChartStyle
    let aliases: [String]

    var id: String { slug }

    func matches(_ text: String) -> Bool {
        let normalized = text.lowercased()
        if normalized.contains(displayName.lowercased()) || normalized.contains(slug.replacingOccurrences(of: "-", with: " ")) {
            return true
        }
        return aliases.contains { normalized.contains($0.lowercased()) }
    }
}

enum HealthPeriod: String, CaseIterable, Identifiable, Codable, Sendable {
    case today
    case yesterday
    case last72Hours = "72h"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case sixMonths = "6m"
    case oneYear = "1y"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .last72Hours: "72H"
        case .sevenDays: "7D"
        case .thirtyDays: "30D"
        case .sixMonths: "6M"
        case .oneYear: "1Y"
        }
    }

    var detailControlTitle: String {
        switch self {
        case .today: "D"
        case .sevenDays: "W"
        case .thirtyDays: "M"
        case .sixMonths: "6M"
        default: title
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .last72Hours: "Last 72 hours"
        case .sevenDays: "Last 7 days"
        case .thirtyDays: "Last 30 days"
        case .sixMonths: "Last 6 months"
        case .oneYear: "Last year"
        }
    }

    func startDate(now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .today:
            return calendar.startOfDay(for: now)
        case .yesterday:
            let startOfToday = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        case .last72Hours:
            return calendar.date(byAdding: .hour, value: -72, to: now) ?? now
        case .sevenDays:
            return calendar.date(byAdding: .day, value: -7, to: now) ?? now
        case .thirtyDays:
            return calendar.date(byAdding: .day, value: -30, to: now) ?? now
        case .sixMonths:
            return calendar.date(byAdding: .month, value: -6, to: now) ?? now
        case .oneYear:
            return calendar.date(byAdding: .year, value: -1, to: now) ?? now
        }
    }

    func endDate(now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .yesterday:
            return calendar.startOfDay(for: now)
        default:
            return now
        }
    }

    var bucketInterval: DateComponents {
        switch self {
        case .today, .yesterday:
            DateComponents(hour: 1)
        case .last72Hours:
            DateComponents(hour: 6)
        case .sevenDays, .thirtyDays:
            DateComponents(day: 1)
        case .sixMonths:
            DateComponents(weekOfYear: 1)
        case .oneYear:
            DateComponents(month: 1)
        }
    }

    static func dashboardDefault(now: Date = Date(), calendar: Calendar = .current) -> HealthPeriod {
        calendar.component(.hour, from: now) < 2 ? .yesterday : .today
    }

    static var detailCases: [HealthPeriod] {
        [.today, .sevenDays, .thirtyDays, .sixMonths]
    }

    static func parse(_ rawValue: String?) -> HealthPeriod {
        let value = rawValue?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if ["today", "today only"].contains(value) { return .today }
        if ["yesterday", "yday"].contains(value) { return .yesterday }
        if ["72h", "72 hours", "last 72 hours", "3d", "last 3 days"].contains(value) { return .last72Hours }
        if ["7d", "7 days", "last 7 days", "week", "last week"].contains(value) { return .sevenDays }
        if ["30d", "30 days", "last 30 days", "month", "last month"].contains(value) { return .thirtyDays }
        if ["6m", "six months", "6 months", "last 6 months"].contains(value) { return .sixMonths }
        if ["1y", "year", "last year", "12 months"].contains(value) { return .oneYear }
        return .dashboardDefault()
    }
}

struct HealthDataPoint: Identifiable, Equatable, Sendable {
    let id = UUID()
    let date: Date
    let endDate: Date
    let value: Double
}

struct HealthSampleDisplay: Identifiable, Equatable, Sendable {
    let id = UUID()
    let title: String
    let subtitle: String
    let value: String
}

enum SleepStage: String, CaseIterable, Equatable, Sendable {
    case awake = "Awake"
    case rem = "REM"
    case core = "Core"
    case deep = "Deep"

    var order: Int {
        switch self {
        case .awake: 0
        case .rem: 1
        case .core: 2
        case .deep: 3
        }
    }
}

struct SleepStageSegment: Identifiable, Equatable, Sendable {
    let id = UUID()
    let stage: SleepStage
    let startDate: Date
    let endDate: Date
}

struct HealthMetricSnapshot: Identifiable, Equatable, Sendable {
    var id: String { descriptor.id }
    let descriptor: HealthMetricDescriptor
    let value: Double?
    let formattedValue: String
    let period: HealthPeriod
    let points: [HealthDataPoint]
    let samples: [HealthSampleDisplay]
    let sleepSegments: [SleepStageSegment]
    let lastUpdated: Date?
    let isAvailable: Bool

    var headline: String {
        isAvailable ? formattedValue : "No data"
    }
}
