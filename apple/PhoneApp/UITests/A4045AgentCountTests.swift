import XCTest

@MainActor final class A4045AgentCountTests: XCTestCase {
    func test_a4045_theLoadedCountFollowsTheFilterAndReturnsWithTheSelectedTool() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-tool-map", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        let count = Sim.wait(app, "calls.count")
        XCTAssertEqual(count.label, "2 loaded calls")
        Sim.wait(app, "calls.filter.Read").tap()
        Sim.until(10, "One visible Read call") { count.label == "1 loaded call" }
        Sim.wait(app, "calls.access").tap()
        Sim.wait(app, "access.summary")
        XCTAssertFalse(count.exists)
        for (index, name, amount) in [(0, "Read", "1 loaded call"), (1, "Edit", "0 loaded calls")] {
            let row = Sim.wait(app, "access.row.\(index)")
            if !row.isHittable { app.swipeUp() }
            row.tap()
            XCTAssertEqual(Sim.wait(app, "access.calls.title").label, name)
            XCTAssertEqual(Sim.wait(app, "access.calls.count").label, amount)
            Sim.wait(app, index == 0 ? "calls.row.0" : "calls.empty")
            Sim.shot("a4045-\(name)")
            Sim.wait(app, "access.calls.back").tap()
            Sim.until(15, "Return to \(name)") { row.isHittable && row.label.contains(name) }
            XCTAssertFalse(Sim.element(app, "access.calls.count").exists)
        }
        Sim.wait(app, "access.back").tap()
        XCTAssertTrue(Sim.wait(app, "calls.filter.Read").isSelected)
        XCTAssertEqual(Sim.wait(app, "calls.count").label, "1 loaded call")
        Sim.wait(app, "calls.filter.All").tap()
        Sim.until(10, "Both loaded calls are back") { count.label == "2 loaded calls" }
        Sim.wait(app, "calls.done").tap()
        XCTAssertTrue(Sim.wait(app, "chat.tab.tab-rule").isSelected)
    }
}
