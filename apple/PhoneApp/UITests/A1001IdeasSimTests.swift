import XCTest

/// Card A1001 (CONTRACTS-10.md 5.1 to 5.3) in fixture mode: the tab bar, the
/// ideas of the fixture host, a typed idea that Return saves, an idea with
/// its transcript (`read_idea`), and Talk on a host with no voice key. No
/// script is needed: `xcodebuild test ... -only-testing:
/// BastionPhoneUITests/A1001IdeasSimTests`. With `TEST_RUNNER_SHOTS=<folder>`
/// it leaves a picture of each step there.
@MainActor
final class A1001IdeasSimTests: XCTestCase {
    /// "Weekly leagues in FitFight" of `PhoneIdeasSample`, which has a transcript.
    private let leagues = "idea.68c33936-b836-4ec9-b221-aeeeb8238287"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func test_a1001_simIdeasTab() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Sim.wait(app, "tab.ideas").tap()
        Sim.wait(app, "screen.ideas", 10)
        Sim.wait(app, leagues, 30, "(the ideas of the fixture host)")
        Sim.shot("a1001-ideas")

        // Return saves a typed idea; it comes first in the list.
        let field = Sim.wait(app, "ideas.field")
        field.tap()
        field.typeText("Leagues for gyms of ten\n")
        let typed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Leagues for gyms of ten'"))
        Sim.until(20, "the typed idea shows in the list") { typed.count == 1 }
        Sim.until(20, "the typed idea is sent") { !typed.firstMatch.label.contains("Not sent yet") }
        Sim.shot("a1001-typed")

        // An idea opens with its transcript.
        Sim.element(app, leagues).tap()
        Sim.wait(app, "screen.idea", 10)
        Sim.wait(app, "idea.transcript", 20, "(read_idea)")
        Sim.shot("a1001-idea")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "screen.ideas", 10)

        // Talk: the fixture host has no voice key, and says so in one line.
        Sim.wait(app, "talk.start").tap()
        Sim.tapAlert(["Allow", "OK"], 5)
        let end = Sim.wait(app, "talk.end", 20, "(the end of a talk that cannot start)")
        XCTAssertEqual(end.label, "Voice is off on this host. Run: bastion voice key")
        Sim.wait(app, "talk.start", 5)
        Sim.shot("a1001-talk-refused")

        // The other tab comes back as it was.
        Sim.element(app, "tab.workspaces").tap()
        Sim.wait(app, "screen.workspaces", 10)
        Sim.wait(app, "workspace.fixture.ws-tie", 10)
    }
}
