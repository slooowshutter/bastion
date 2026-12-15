import XCTest

@MainActor
final class A3630UsageSplitTests: XCTestCase {
    func test_a3630_workspaceCostsAreSeparateFromTheLimitAndRequireATapForEachWindow() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-split"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Check Claude costs"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        XCTAssertFalse(Sim.element(app, "usage.split").exists)
        usage.tap()
        let limit = Sim.wait(app, "usage.accounts.window")
        let disclosure = Sim.wait(app, "usage.split")
        let total = Sim.element(app, "usage.split.total")
        XCTAssertFalse(total.exists)
        XCTAssertTrue(limit.label.contains("21% used"))
        disclosure.tap()
        Sim.until(10, "The five-hour window reports dollars") {
            total.exists && total.label.contains("5-hour") && total.label.contains("$4.00")
        }
        XCTAssertTrue(Sim.wait(app, "usage.split.time").label.contains("Through"))
        XCTAssertTrue(Sim.wait(app, "usage.split.note").label.contains("unpriced"))
        let part = Sim.wait(app, "usage.split.part.0")
        XCTAssertTrue(part.label.contains("Profile updates") && part.label.contains("75%") && part.label.contains("$3.00"))
        part.tap()
        XCTAssertTrue(part.isSelected)
        XCTAssertTrue(limit.label.contains("21% used"))
        Sim.shot("usage-workspace-share")
        let week = Sim.wait(app, "usage.accounts.weekly_all")
        if !week.isHittable { app.swipeDown() }
        week.tap()
        Sim.until(10, "Changing the window dismisses the previous breakdown") {
            !total.exists && limit.label.contains("38% used")
        }
        Sim.wait(app, "usage.split").tap()
        Sim.until(10, "The weekly disclosure uses its own period") { total.exists && total.label.contains("7-day") }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The approval and draft remain intact") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
