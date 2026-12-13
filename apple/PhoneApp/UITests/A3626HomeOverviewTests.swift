import XCTest

@MainActor
final class A3626HomeOverviewTests: XCTestCase {
    func test_a3626_expandAndCollapsePreserveTheApprovalAndOpenTheFullQueue() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        XCTAssertFalse(Sim.wait(app, "home.date").label.isEmpty)
        XCTAssertTrue(Sim.wait(app, "home.working").label.contains("at work"))
        for kind in ["decide", "test", "do"] { Sim.wait(app, "home.needsYou.kind." + kind) }
        let command = Sim.wait(app, "needsYou.command").label
        XCTAssertTrue(command.contains("npm run dev"))
        let setup = Sim.element(app, "home.needsYou.Setup failed/fixture/ws-checkout")
        XCTAssertFalse(setup.exists)
        let more = Sim.wait(app, "home.needsYou.more")
        let label = more.label
        for _ in 0..<3 where !more.isHittable { app.swipeUp() }
        more.tap()
        Sim.until(10, "Expanded on Dashboard") { setup.exists && more.label == "Show fewer" }
        XCTAssertTrue(setup.label.contains("Stripe checkout"))
        XCTAssertEqual(Sim.wait(app, "needsYou.command").label, command)
        Sim.shot("home-overview-expanded")
        if !more.isHittable { app.swipeUp() }
        more.tap()
        Sim.until(10, "Collapsed on Dashboard") { !setup.exists && more.label == label }
        XCTAssertEqual(Sim.wait(app, "needsYou.command").label, command)
        let all = Sim.wait(app, "home.needsYou")
        for _ in 0..<3 where !all.isHittable { app.swipeDown() }
        all.tap()
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.ask.fixture.tab-rule")
    }
}
