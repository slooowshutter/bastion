import XCTest

@MainActor
final class A3950WorkspaceTurnsTests: XCTestCase {
    func test_a3950_openAChatAndItsRecordedAnswerInsideWorkspaceUsage() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-workspace-breakdown", "--fixture-agent-turns"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep this draft"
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
            if !node.exists || !node.isHittable { Sim.shot("workspace-turns-visibility") }
            XCTAssertTrue(node.exists && node.isHittable)
        }
        let usage = Sim.wait(app, "settings.usage")
        let keyboard = app.keyboards.firstMatch
        if !usage.isHittable { Sim.shot("workspace-turns-settings") }
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        if !usage.isHittable { Sim.shot("workspace-turns-visibility") }
        XCTAssertTrue(usage.isHittable, "Usage frame \(usage.frame), keyboard visible \(keyboard.exists)")
        usage.tap()
        let explore = Sim.wait(app, "usage.workspace.explore")
        reveal(explore)
        explore.tap()
        let top = Sim.wait(app, "usage.workspace.top")
        reveal(top)
        XCTAssertTrue(top.label.contains("Review activity") && top.label.contains("$6.50"), top.label)
        top.tap()
        let recorded = app.buttons.matching(NSPredicate(format: "label == %@", "Recorded turns for Recorded run")).firstMatch
        reveal(recorded)
        let turn = Sim.element(app, "agent.turns.detail")
        let preview = Sim.element(app, "agent.turns.preview")
        XCTAssertFalse(turn.exists || preview.exists)
        recorded.tap()
        Sim.until(10, "One recorded turn has its own cost") { turn.exists && turn.label.contains("$1.25") }
        let prompt = Sim.element(app, "agent.turns.preview.prompt")
        let response = Sim.element(app, "agent.turns.preview.response")
        reveal(preview)
        XCTAssertFalse(prompt.exists || response.exists)
        preview.tap()
        Sim.wait(app, "agent.turns.preview.response")
        reveal(response)
        XCTAssertTrue(prompt.label.contains("Check the activity chart labels."), prompt.label)
        XCTAssertTrue(response.label.contains("The chart labels match the recorded dates."), response.label)
        Sim.shot("workspace-turns-preview")
        let row = Sim.element(app, "usage.workspace.row.0")
        reveal(row)
        row.tap()
        Sim.until(10, "Closing the row retires the selected chat and its answer") {
            !recorded.exists && !turn.exists && !response.exists
        }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The original draft and approval still belong to the same chat") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
