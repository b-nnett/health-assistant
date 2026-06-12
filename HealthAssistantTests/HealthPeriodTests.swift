import XCTest
@testable import HealthAssistant

final class HealthPeriodTests: XCTestCase {
    func testPeriodParsing() {
        XCTAssertEqual(HealthPeriod.parse("today"), .today)
        XCTAssertEqual(HealthPeriod.parse("yesterday"), .yesterday)
        XCTAssertEqual(HealthPeriod.parse("last 72 hours"), .last72Hours)
        XCTAssertEqual(HealthPeriod.parse("7d"), .sevenDays)
        XCTAssertEqual(HealthPeriod.parse("last month"), .thirtyDays)
        XCTAssertEqual(HealthPeriod.parse("6 months"), .sixMonths)
        XCTAssertEqual(HealthPeriod.parse("year"), .oneYear)
        XCTAssertEqual(HealthPeriod.parse("unknown"), HealthPeriod.dashboardDefault())
    }

    func testStartDateMovesBackwards() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertLessThan(HealthPeriod.sevenDays.startDate(now: now, calendar: calendar), now)
    }

    func testDashboardDefaultUsesYesterdayBeforeTwoAM() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let earlyMorning = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: 2026, month: 6, day: 12, hour: 1, minute: 30).date!
        let morning = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: 2026, month: 6, day: 12, hour: 8).date!

        XCTAssertEqual(HealthPeriod.dashboardDefault(now: earlyMorning, calendar: calendar), .yesterday)
        XCTAssertEqual(HealthPeriod.dashboardDefault(now: morning, calendar: calendar), .today)
    }

    func testYesterdayEndsAtStartOfToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: 2026, month: 6, day: 12, hour: 1, minute: 30).date!
        let expectedEnd = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: 2026, month: 6, day: 12).date!

        XCTAssertEqual(HealthPeriod.yesterday.endDate(now: now, calendar: calendar), expectedEnd)
    }

    func testLargeNumbersUseGroupingSeparators() {
        XCTAssertEqual(format(12345, unit: .count), "12,345")
        XCTAssertEqual(format(12345, unit: .kilocalorie), "12,345 kcal")
    }

    func testDetailPeriodsExcludeSeventyTwoHoursAndOneYear() {
        XCTAssertEqual(HealthPeriod.detailCases, [.today, .sevenDays, .thirtyDays, .sixMonths])
        XCTAssertFalse(HealthPeriod.detailCases.contains(.last72Hours))
        XCTAssertFalse(HealthPeriod.detailCases.contains(.oneYear))
    }

    func testHourFormattingUsesHoursAndMinutes() {
        XCTAssertEqual(format(9.75, unit: .hour), "9 hr 45 min")
        XCTAssertEqual(format(0.5, unit: .hour), "30 min")
    }
}
