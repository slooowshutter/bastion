import XCTest

@MainActor final class A4030ToolReturnTests: XCTestCase {
    func test_a4030_backRestoresTheSelectedToolAfterEmptyAndRecordedCalls() {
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
        Sim.wait(app, "calls.access").tap()
        for (index, name) in [(1, "Edit"), (0, "Read")] {
            let row = Sim.wait(app, "access.row.\(index)")
            if !row.isHittable { app.swipeUp() }
            row.tap()
            XCTAssertEqual(Sim.wait(app, "access.calls.title").label, name)
            Sim.wait(app, index == 1 ? "calls.empty" : "calls.row.0")
            Sim.wait(app, "access.calls.back").tap()
            Sim.until(15, "Selected tool visible on return") { row.isHittable && row.label.contains(name) }
            XCTAssertFalse(Sim.element(app, "access.calls.title").exists)
            Sim.wait(app, "access.refresh")
        }
        Sim.wait(app, "access.back").tap()
        Sim.wait(app, "calls.done").tap()
        XCTAssertTrue(Sim.wait(app, "chat.tab.tab-rule").isSelected)
    }
}
