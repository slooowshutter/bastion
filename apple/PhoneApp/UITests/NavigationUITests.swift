import XCTest

/// The app in the Simulator, on its sample data: taps move between the three
/// screens. Run by `xcodebuild test` on a Simulator device; nothing is signed.
final class NavigationUITests: XCTestCase {
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor func testTapsOpenTheChatThenTheTerminalAndBackReturns() {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture"]
        app.launch()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 20))

        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workspace.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(element(app, "screen.chat").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "approval.allow").exists)
        XCTAssertTrue(element(app, "approval.deny").exists)

        element(app, "open-terminal").tap()
        XCTAssertTrue(element(app, "screen.terminal").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "key.esc").exists)

        element(app, "back").firstMatch.tap()
        XCTAssertTrue(element(app, "screen.chat").waitForExistence(timeout: 5))
        element(app, "back").firstMatch.tap()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 5))
    }

    /// A swipe from the left edge goes back, though the app hides the system bar.
    @MainActor func testASwipeFromTheLeftEdgeGoesBack() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "terminal"]
        app.launch()
        XCTAssertTrue(element(app, "screen.terminal").waitForExistence(timeout: 20))
        for expected in ["screen.chat", "screen.workspaces"] {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: to)
            XCTAssertTrue(element(app, expected).waitForExistence(timeout: 5), "no \(expected) after the swipe")
        }
        XCTAssertFalse(element(app, "screen.chat").exists)
    }

    /// `--screen` opens a screen at once, for the screenshots.
    @MainActor func testTheScreenArgumentOpensTheTerminal() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "terminal"]
        app.launch()
        XCTAssertTrue(element(app, "screen.terminal").waitForExistence(timeout: 20))
    }
}
