import XCTest

@MainActor
final class A3908ChiefAgentsTests: XCTestCase {
    func test_a3908_openSecondChiefThreadAboveProjectAgents() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--chief"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        (home.exists ? home : menu).tap()
        Sim.wait(app, "drawer.chief").tap()
        Sim.wait(app, "chief.thread.fixture.chat-chief-walk")
        Sim.wait(app, "chief.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.projects").tap()
        Sim.wait(app, "project.agents.fixture/proj-fixture").tap()

        let chief = Sim.wait(app, "agents.chief")
        let target = Sim.element(app, "agents.chief.open.fixture.chat-chief-walk")
        XCTAssertFalse(target.exists)
        chief.tap()
        Sim.until(10, "Chief lists the existing threads") { target.exists }
        XCTAssertTrue(target.label.contains("Ten things from the walk"), target.label)
        Sim.shot("agents-chief")
        target.tap()
        Sim.wait(app, "screen.chief-thread")
        let title = Sim.wait(app, "chat.title")
        XCTAssertTrue(title.label.contains("Chief, Ten things from the walk"), title.label)
        Sim.wait(app, "chief.strip.plan-walk.open")
        XCTAssertFalse(Sim.element(app, "chief.strip.plan-talks.open").exists)
    }
}
