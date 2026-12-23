import XCTest

@MainActor final class A4560SetupChecklistUITests: XCTestCase {
    func test_a4560_theSecondMacHasItsOwnSetupAndDefaultLogin() throws {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-tool-comparison"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        let tools = Sim.wait(app, "settings.tools")
        if !tools.isHittable { app.swipeUp() }
        tools.tap()
        Sim.wait(app, "tools.compare").tap()
        let second = Sim.wait(app, "tools.compare.second")
        if second.value as? String != "Home Mac" {
            second.tap()
            app.buttons["Home Mac"].firstMatch.tap()
        }
        let title = Sim.element(app, "tools.plan.title")
        XCTAssertFalse(title.exists)
        let check = Sim.wait(app, "tools.compare.check")
        if !check.isHittable { app.swipeUp() }
        check.tap()
        Sim.until(15, "Show the second Mac after checking") {
            title.exists && title.label.contains("Home Mac")
        }
        let login = Sim.wait(app, "tools.plan.login")
        XCTAssertTrue(login.label.contains("Codex") && login.label.contains("Home Mac"))
        XCTAssertFalse(Sim.element(app, "tools.plan.copy.codex").exists)
        if !second.isHittable { app.swipeDown() }
        second.tap()
        app.buttons["Work Mac"].firstMatch.tap()
        Sim.until(10, "Swap discarded the previous checklist") { !title.exists && !login.exists }
    }
}
