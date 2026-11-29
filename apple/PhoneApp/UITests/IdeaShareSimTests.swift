import XCTest

/// Share of an idea (owner, 24 Nov 2026), in fixture mode: Share on the
/// screen of an idea opens the share sheet of iOS, and a long press on a row
/// of the list offers Share. `xcodebuild test ... -only-testing:
/// BastionPhoneUITests/IdeaShareSimTests`; `TEST_RUNNER_SHOTS=<folder>` keeps
/// a picture of each step.
@MainActor
final class IdeaShareSimTests: XCTestCase {
    /// "Weekly leagues in FitFight" of `PhoneIdeasSample`.
    private let leagues = "idea.68c33936-b836-4ec9-b221-aeeeb8238287"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func test_simShareAnIdea() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Sim.wait(app, "tab.ideas").tap()
        Sim.wait(app, "screen.ideas", 10)
        Sim.wait(app, leagues, 30, "(the ideas of the fixture host)")

        // A long press on the row offers Share.
        Sim.element(app, leagues).press(forDuration: 1.2)
        let menuShare = app.buttons["Share"]
        XCTAssertTrue(menuShare.waitForExistence(timeout: 10), "the menu of the row has Share")
        Sim.shot("share-row-menu")
        menuShare.tap()
        Self.expectShareSheet(app)
        Sim.shot("share-row-sheet")
        Self.closeShareSheet(app)

        // Share on the screen of the idea.
        Sim.element(app, leagues).tap()
        Sim.wait(app, "screen.idea", 10)
        Sim.wait(app, "idea.share").tap()
        Self.expectShareSheet(app)
        Sim.shot("share-idea-sheet")
        Self.closeShareSheet(app)
        Sim.wait(app, "screen.idea", 10)
    }

    /// The share sheet of iOS is up: its Copy action shows.
    private static func expectShareSheet(_ app: XCUIApplication) {
        let copy = app.descendants(matching: .any)["Copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 15), "the share sheet opened")
    }

    private static func closeShareSheet(_ app: XCUIApplication) {
        let close = app.buttons["Close"]
        if close.waitForExistence(timeout: 3) { close.tap() } else { app.swipeDown(velocity: .fast) }
    }
}
