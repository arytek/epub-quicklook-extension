import XCTest

final class EPUBQuickLookHostUITests: XCTestCase {
    @MainActor
    func testSetupInstructionsAreVisible() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["setup-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["setup-finder-step"].exists)
        XCTAssertTrue(app.links["Installation and troubleshooting"].exists)
    }
}
