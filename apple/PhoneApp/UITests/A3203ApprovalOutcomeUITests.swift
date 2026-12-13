import XCTest

@MainActor
final class A3203ApprovalOutcomeUITests: XCTestCase {
    func test_a3203_denialSurvivesReopeningOnlyItsOwnChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let line = Sim.element(app, "approval.outcome.tool-2")
        XCTAssertFalse(line.exists)
        Sim.wait(app, "approval.deny").tap()
        Sim.until(15, "The Mac recorded the denial") {
            !Sim.element(app, "approval.dock").exists && line.exists && line.label.contains("You denied")
        }
        XCTAssertTrue(line.label.contains("npm run dev -- --port 3000"))
        XCTAssertFalse(line.label.contains("allowed"))
        Sim.shot("denied-command")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-review").tap()
        Sim.until(15, "The decision belongs to the first chat") {
            Sim.element(app, "chat.title").label.contains("Review before merge") && !line.exists
        }
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.until(15, "Replayed denial") {
            line.exists && line.label.contains("You denied") && !Sim.element(app, "approval.allow").exists
        }
    }
}
