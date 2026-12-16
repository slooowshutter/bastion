import XCTest

@MainActor
final class A4330MachineAgentMarksTests: XCTestCase {
    func test_a4330_runningAgentsAndTheWaitingChatStaySeparateOnTheMachine() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-facts", "--fixture-running-review"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.machines").tap()
        let row = Sim.wait(app, "machines.row.fixture")
        Sim.until(15, "The approval hides one busy chat in the workspace count") {
            row.label.contains("2 working") && row.label.contains("3 agents at work") && row.label.contains("1 waiting")
        }
        row.tap()
        XCTAssertTrue(Sim.wait(app, "machines.details.fixture.chat.tab-rule").label.contains("Needs you"))
        XCTAssertTrue(Sim.wait(app, "machines.details.fixture.chat.tab-review").label.contains("Working"))
        XCTAssertTrue(row.isSelected)
        Sim.shot("machines-agent-marks")
        row.tap()
        Sim.until(10, "The card stays current when collapsed") {
            !row.isSelected && row.label.contains("3 agents at work")
        }
    }
}
