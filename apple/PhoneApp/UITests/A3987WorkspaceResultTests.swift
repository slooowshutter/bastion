import XCTest

@MainActor
final class A3987WorkspaceResultTests: XCTestCase {
    func test_a3987_showTheLatestAnswerAndReturnToTheDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-workspace-breakdown", "--fixture-agent-turns"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep this result draft"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()

        func reveal(_ node: XCUIElement) {
            for _ in 0..<6 where !node.exists || !node.isHittable {
                if node.exists && !node.frame.isEmpty && node.frame.midY < app.frame.midY {
                    app.swipeDown(velocity: .slow)
                } else {
                    app.swipeUp(velocity: .slow)
                }
            }
            if !node.exists || !node.isHittable { Sim.shot("workspace-result-visibility") }
            XCTAssertTrue(node.exists && node.isHittable)
        }

        func taskAction(_ label: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@", label + " for Recorded run")).firstMatch
        }

        let usage = Sim.wait(app, "settings.usage")
        reveal(usage)
        usage.tap()
        let explore = Sim.wait(app, "usage.workspace.explore")
        reveal(explore)
        explore.tap()
        let top = Sim.wait(app, "usage.workspace.top")
        reveal(top)
        XCTAssertTrue(top.label.contains("Review activity"), top.label)
        top.tap()

        let latest = taskAction("Latest result")
        let turns = taskAction("Recorded turns")
        let detail = Sim.element(app, "usage.turns.result.detail")
        let prompt = Sim.element(app, "agent.turns.preview.prompt")
        let preview = Sim.element(app, "agent.turns.preview")
        reveal(latest)
        XCTAssertFalse(detail.exists || preview.exists)
        latest.tap()
        Sim.wait(app, "usage.turns.result.detail")
        reveal(detail)
        XCTAssertTrue(detail.label.contains("Result") && detail.label.contains("The chart labels match the recorded dates."), detail.label)
        XCTAssertFalse(detail.label.contains("Check the activity chart labels.") || prompt.exists || preview.exists)
        Sim.shot("workspace-latest-result")

        let hide = taskAction("Hide result")
        reveal(hide)
        hide.tap()
        Sim.until(10, "The result is removed from its task") { !detail.exists && latest.exists }
        reveal(turns)
        turns.tap()
        Sim.wait(app, "agent.turns.preview")
        XCTAssertFalse(detail.exists || prompt.exists)
        let row = Sim.element(app, "usage.workspace.row.0")
        reveal(row)
        row.tap()
        Sim.until(10, "No private detail remains after collapse") {
            !preview.exists && !detail.exists && !latest.exists
        }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The original draft and approval are untouched") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
