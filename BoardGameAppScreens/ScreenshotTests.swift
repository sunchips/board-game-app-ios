import XCTest

/// Walks through the app with sample data and attaches a screenshot of each
/// screen. Fails when a screen doesn't open or its sample data doesn't show.
@MainActor
final class ScreenshotTests: XCTestCase {
    private static let server = "http://localhost:18080"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// The simulator's appearance, which has to be set from outside: assigning
    /// `XCUIDevice.appearance` had no effect on the runner. `xcodebuild` passes
    /// `TEST_RUNNER_APPEARANCE` on under this name.
    private let appearance = ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light"

    func testLogin() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 20), "The login screen has no button")
        capture("01-login")
    }

    func testMainScreens() throws {
        let app = XCUIApplication()
        app.launchEnvironment["BOARD_GAME_DEMO_SERVER"] = Self.server
        app.launch()

        XCTAssertTrue(app.navigationBars["Pick a Game"].waitForExistence(timeout: 20), "Create tab didn't open")
        capture("02-create")

        open(button(containing: "Calico", in: app))
        XCTAssertTrue(app.buttons["Add Me"].waitForExistence(timeout: 10), "The roster didn't load")
        app.buttons["Add Me"].tap()
        capture("03-new-game")

        app.tabBars.buttons["Records"].tap()
        let record = button(containing: "Winner: Dana", in: app)
        XCTAssertTrue(record.waitForExistence(timeout: 10), "The sample records didn't load")
        let records = capture("04-records")
        let isDark = try brightness(of: records) < 0.5
        XCTAssertEqual(isDark, appearance == "dark", "The app isn't in \(appearance) mode")
        record.tap()
        XCTAssertTrue(app.navigationBars["Catan"].waitForExistence(timeout: 10), "The record didn't open")
        capture("05-record")

        app.tabBars.buttons["Players"].tap()
        XCTAssertTrue(app.staticTexts["Dana"].waitForExistence(timeout: 10), "The sample players didn't load")
        capture("06-players")

        app.tabBars.buttons["Stats"].tap()
        let player = button(containing: "Alex (you)", in: app)
        XCTAssertTrue(player.waitForExistence(timeout: 10), "The sample stats didn't load")
        capture("07-stats")
        player.tap()
        XCTAssertTrue(app.navigationBars["Alex"].waitForExistence(timeout: 10), "Head-to-head didn't open")
        capture("08-head-to-head")
    }

    private func button(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func open(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) isn't on screen")
        element.tap()
    }

    /// Average brightness from 0 (black) to 1 (white).
    private func brightness(of screenshot: XCUIScreenshot) throws -> Double {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        var pixel: UInt8 = 0
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue,
        ))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(context.data)
        return Double(data.load(as: UInt8.self)) / 255
    }

    @discardableResult
    private func capture(_ name: String) -> XCUIScreenshot {
        // Let push and tab animations finish.
        Thread.sleep(forTimeInterval: 1)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(name)-\(appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
        return screenshot
    }
}
