import XCTest

final class EPUBQuickLookHostUITests: XCTestCase {
    @MainActor
    func testSetupInstructionsAreVisible() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["EPUB Quick Look"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Select an EPUB in Finder and press Space."].exists)
        XCTAssertTrue(app.links["Installation and troubleshooting"].exists)
    }
}
