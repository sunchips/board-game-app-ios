import XCTest

/// Walks through the app with sample data and attaches a screenshot of each
/// screen. Fails when a screen doesn't open or its sample data doesn't show.
@MainActor
final class ScreenshotTests: XCTestCase {
    private static let server = "http://localhost:18080"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        XCUIDevice.shared.appearance = .light
    }

    func testLogin() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 20), "The login screen has no button")
        capture("01-login")
    }

    func testScreensInLightMode() { walkThrough(appearance: .light, suffix: "light") }

    func testScreensInDarkMode() { walkThrough(appearance: .dark, suffix: "dark") }

    private func walkThrough(appearance: XCUIDevice.Appearance, suffix: String) {
        XCUIDevice.shared.appearance = appearance
        let app = XCUIApplication()
        app.launchEnvironment["BOARD_GAME_DEMO_SERVER"] = Self.server
        app.launch()

        XCTAssertTrue(app.navigationBars["Pick a Game"].waitForExistence(timeout: 20), "Create tab didn't open")
        capture("02-create-\(suffix)")

        open(button(containing: "Calico", in: app))
        XCTAssertTrue(app.buttons["Add Me"].waitForExistence(timeout: 10), "The roster didn't load")
        app.buttons["Add Me"].tap()
        capture("03-new-game-\(suffix)")

        app.tabBars.buttons["Records"].tap()
        let record = button(containing: "Winner: Dana", in: app)
        XCTAssertTrue(record.waitForExistence(timeout: 10), "The sample records didn't load")
        capture("04-records-\(suffix)")
        record.tap()
        XCTAssertTrue(app.navigationBars["Catan"].waitForExistence(timeout: 10), "The record didn't open")
        capture("05-record-\(suffix)")

        app.tabBars.buttons["Players"].tap()
        XCTAssertTrue(app.staticTexts["Dana"].waitForExistence(timeout: 10), "The sample players didn't load")
        capture("06-players-\(suffix)")

        app.tabBars.buttons["Stats"].tap()
        let player = button(containing: "Alex (you)", in: app)
        XCTAssertTrue(player.waitForExistence(timeout: 10), "The sample stats didn't load")
        capture("07-stats-\(suffix)")
        player.tap()
        XCTAssertTrue(app.navigationBars["Alex"].waitForExistence(timeout: 10), "Head-to-head didn't open")
        capture("08-head-to-head-\(suffix)")
    }

    private func button(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func open(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) isn't on screen")
        element.tap()
    }

    private func capture(_ name: String) {
        // Let push and tab animations finish.
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
