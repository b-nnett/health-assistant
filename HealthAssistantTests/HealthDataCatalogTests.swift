import XCTest
@testable import HealthAssistant

final class HealthDataCatalogTests: XCTestCase {
    func testCatalogHasStableCoreMetrics() {
        let slugs = Set(HealthDataCatalog.metrics.map(\.slug))
        XCTAssertTrue(slugs.contains("steps"))
        XCTAssertTrue(slugs.contains("sleep"))
        XCTAssertTrue(slugs.contains("heart-rate"))
        XCTAssertTrue(slugs.contains("workouts"))
    }

    func testCatalogSlugsAreUnique() {
        let slugs = HealthDataCatalog.metrics.map(\.slug)
        XCTAssertEqual(slugs.count, Set(slugs).count)
    }

    func testRelevantMetricsUsesAliases() {
        let metrics = HealthDataCatalog.relevantMetrics(for: "How is my HRV and sleep?")
        XCTAssertTrue(metrics.contains { $0.slug == "heart-rate-variability" })
        XCTAssertTrue(metrics.contains { $0.slug == "sleep" })
    }

    func testRunHeartRatePullsWorkoutAndHeartRateMetrics() {
        let metrics = HealthDataCatalog.relevantMetrics(for: "What was my heart rate throughout that run?")
        XCTAssertTrue(metrics.contains { $0.slug == "workouts" })
        XCTAssertTrue(metrics.contains { $0.slug == "heart-rate" })
    }
}
