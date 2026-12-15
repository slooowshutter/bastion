import XCTest

@MainActor
final class A4165ProjectToolsTests: XCTestCase {
    func test_a4165_projectToolsRemainReadOnlyAndClosingKeepsTheOriginalDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-hub-retry"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the tools draft"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.projects").tap()
        let button = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'project.tools.fixture/'")).firstMatch
        Sim.until(20, "Project available") { button.exists }
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.label.contains("Tools on Home Mac"))
        button.tap()
        let scope = Sim.wait(app, "project.tools.scope")
        XCTAssertTrue(scope.label.contains("bastion") && scope.label.contains("Home Mac"))
        XCTAssertTrue(app.staticTexts["docs"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Failed"].exists)
        XCTAssertFalse(Sim.element(app, "tools.machine").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.retry.'")).firstMatch.exists)
        Sim.wait(app, "tools.done").tap()
        Sim.until(10, "Projects still in front") { button.isHittable && !scope.exists }
        app.navigationBars.buttons["Done"].firstMatch.tap()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.until(15, "The original draft remains unsent") { composer.value as? String == draft }
    }
}
