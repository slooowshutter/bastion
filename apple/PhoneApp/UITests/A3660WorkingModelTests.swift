import XCTest

@MainActor
final class A3660WorkingModelTests: XCTestCase {
    func test_a3660_currentModelOnlyOnTheLiveTabAndNoChangeToPendingApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-review"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let line = Sim.element(app, "chat.working")
        XCTAssertFalse(line.exists)
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-review").tap()
        Sim.until(20, "Selected model for the running chat") {
            line.exists && line.label.contains("Working… · Selected model: Opus 5.5")
        }
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.wait(app, "approval.dock")
        XCTAssertFalse(line.exists)
    }
}
