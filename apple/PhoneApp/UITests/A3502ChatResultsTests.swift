import XCTest

@MainActor
final class A3502ChatResultsTests: XCTestCase {
    func test_a3502_opensTheMatchingChildWithoutExpandingTheWorkspace() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu").tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("badge copy")
        let result = Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        XCTAssertTrue(result.label.contains("Tie badge copy"))
        XCTAssertFalse(Sim.element(app, "drawer.result.fixture.ws-tie.tab-review").exists)
        Sim.shot("chat-result")
        result.tap()
        Sim.wait(app, "chat.title").tap()
        let tab = Sim.wait(app, "chat.tab.tab-badge")
        Sim.until(10, "the matching chat is selected") { tab.isSelected }
        XCTAssertFalse(Sim.wait(app, "chat.tab.tab-rule").isSelected)
    }
}
