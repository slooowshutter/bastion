import XCTest

@MainActor
final class A4435FoldedResultSimTests: XCTestCase {
    func test_a4435_testCountMovesBetweenThePillAndItsStep() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-phone.opensOnHome", "YES"])
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let pill = Sim.wait(app, "chat.steps")
        Sim.until(15, "The verified count is available before opening the tools") {
            pill.label.contains("14 passed") && !pill.label.contains("lib/scoring")
        }
        pill.tap()
        let step = Sim.wait(app, "chat.step.tool-1")
        XCTAssertTrue(step.label.contains("14 passed"))
        XCTAssertFalse(pill.label.contains("14 passed"))
        XCTAssertFalse(Sim.element(app, "chat.step.tool-1.input").exists)
        pill.tap()
        Sim.until(15, "The result comes back when closed") { !step.exists && pill.label.contains("14 passed") }
    }
}
