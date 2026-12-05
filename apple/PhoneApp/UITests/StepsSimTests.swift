import XCTest

/// The steps of a chat and the places of the drawer (5 Dec 2026), in fixture mode: a tool call opens to its input
/// and output, its output pushes full screen with Copy, a swipe goes back without opening the drawer; X Bookmarks
/// opens the posts of X alone; Talk of the drawer and of the Dashboard starts a talk on the Ideas place.
/// `xcodebuild test ... -only-testing:BastionPhoneUITests/StepsSimTests`; with `TEST_RUNNER_SHOTS=<folder>` it leaves
/// a picture of each step there.
@MainActor
final class StepsSimTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// How a talk on the fixture host ends: it has no voice key, or the Simulator gave no microphone.
    private let talkEnds = ["Voice is off on this host. Run: bastion voice key", "Bastion needs the microphone. Turn it on in Settings, Privacy, Microphone."]

    /// The app on the Dashboard: it opens in the last chat when an earlier run left one.
    private func dashboard(_ app: XCUIApplication) {
        let home = Sim.element(app, "screen.home")
        Sim.until(30, "the app shows the Dashboard or the last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        guard !home.exists else { return }
        Sim.element(app, "chat.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "screen.home", 10)
    }

    func test_steps_simAToolCallOpensFullScreenAndSwipesBack() {
        let app = Sim.launch(["--fixture"])
        dashboard(app)
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "screen.chat", 10)

        let pill = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'chat.steps' AND label BEGINSWITH 'Ran the scoring tests'")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 20), "the call of the first turn is a pill")
        pill.tap()
        Sim.wait(app, "chat.step.tool-1", 5).tap()
        let output = Sim.wait(app, "chat.step.tool-1.output", 5)
        XCTAssertTrue(Sim.element(app, "chat.step.tool-1.input").label.contains("npm test -- lib/scoring"))
        Sim.shot("steps-open")

        output.tap()
        Sim.wait(app, "screen.step", 5)
        Sim.shot("steps-detail")
        Sim.wait(app, "step.copy").tap()
        Sim.until(3, "Copy says it copied") { Sim.element(app, "step.copy").label == "Copied" }

        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        Sim.until(5, "the swipe goes back to the chat") { !Sim.element(app, "screen.step").exists }
        Sim.shot("steps-back")
        XCTAssertTrue(Sim.element(app, "chat.step.tool-1.output").isHittable, "the chat is back as it was")
        XCTAssertFalse(Sim.element(app, "drawer.dashboard").isHittable, "the swipe did not open the drawer")
    }

    func test_steps_simTheDrawerOpensBookmarksAndTalk() {
        let app = Sim.launch(["--fixture"])
        dashboard(app)
        Sim.wait(app, "home.menu").tap()
        XCTAssertTrue(Sim.wait(app, "drawer.bookmarks").label.hasPrefix("X Bookmarks"))
        Sim.shot("steps-drawer")
        Sim.element(app, "drawer.bookmarks").tap()
        Sim.wait(app, "screen.ideas", 10)
        Sim.until(10, "the posts of X alone show") { Sim.element(app, "ideas.filter.x").isSelected }
        Sim.shot("steps-bookmarks")

        // Ideas of the drawer shows everything again.
        Sim.wait(app, "ideas.menu").tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.until(10, "the list shows everything") { Sim.element(app, "ideas.filter.all").isSelected }

        // Talk: a talk starts on the Ideas place, and says there why it ended.
        Sim.wait(app, "ideas.menu").tap()
        Sim.wait(app, "drawer.talk").tap()
        Sim.tapAlert(["Allow", "OK"], 5)
        let end = Sim.wait(app, "talk.end", 20, "(the end of a talk that cannot start)")
        XCTAssertTrue(talkEnds.contains(end.label), end.label)
    }

    func test_steps_simTheDashboardTalks() {
        let app = Sim.launch(["--fixture"])
        dashboard(app)
        Sim.shot("steps-home")
        Sim.wait(app, "home.talk").tap()
        Sim.tapAlert(["Allow", "OK"], 5)
        Sim.wait(app, "screen.ideas", 10)
        let end = Sim.wait(app, "talk.end", 20, "(the end of a talk that cannot start)")
        XCTAssertTrue(talkEnds.contains(end.label), end.label)
    }
}
