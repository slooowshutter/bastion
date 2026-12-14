import XCTest

@MainActor
final class A3606WorkspaceBreakdownTests: XCTestCase {
    func test_a3606_switchMeasuresAndJumpToTheCostliestWorkspaceInTokenOrder() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-workspace-breakdown"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Check workspace usage"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let explore = Sim.wait(app, "usage.workspace.explore")
        for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
        XCTAssertFalse(Sim.element(app, "usage.workspace.cost").exists)
        explore.tap()
        let tokens = Sim.wait(app, "usage.workspace.tokens")
        for _ in 0..<4 where !tokens.isHittable { app.swipeUp() }
        XCTAssertTrue(Sim.element(app, "usage.workspace.cost").isSelected)
        tokens.tap()
        let top = Sim.wait(app, "usage.workspace.top")
        for _ in 0..<4 where !top.isHittable { app.swipeUp() }
        XCTAssertTrue(top.label.contains("Admin charts") && top.label.contains("$4.25"), top.label)
        top.tap()
        let details = Sim.wait(app, "usage.workspace.details")
        let row = Sim.wait(app, "usage.workspace.row.1")
        Sim.until(10, "The costliest workspace opens in place after sorting by tokens") {
            row.isHittable && row.label.contains("Admin charts") && details.label.contains("Input 600")
                && details.label.contains("Output 250") && details.label.contains("23s")
        }
        Sim.shot("workspace-usage")
        row.tap()
        Sim.until(10, "A second tap closes the detail") { !details.exists }
        let week = Sim.wait(app, "usage.week")
        for _ in 0..<4 where !week.isHittable { app.swipeDown() }
        week.tap()
        Sim.until(15, "The same measure uses the selected week") { week.isSelected && tokens.exists && tokens.isSelected }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
