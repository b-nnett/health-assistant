import XCTest
@testable import HealthAssistant

final class ChappieHarnessTests: XCTestCase {
    func testHarnessAdvertisesHealthToolsAndTrainerRole() {
        let text = AppChappie.healthHarness.systemMessageText + "\n" + AppChappie.healthHarness.instructions
        XCTAssertTrue(text.contains("load_data"))
        XCTAssertTrue(text.contains("get_overview"))
        XCTAssertTrue(text.lowercased().contains("personal trainer"))
        XCTAssertEqual(AppChappie.configuration.model, "gpt-5.5")
    }
}
