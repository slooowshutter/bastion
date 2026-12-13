import XCTest

@MainActor
final class A3618ToolActivityTests: XCTestCase {
    func test_a3618_latestDurationAndSelectedFilterSurviveCheckingToolAccess() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-before-request", "--fixture-tool-access"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        XCTAssertFalse(Sim.wait(app, "calls.activity").label.contains("running"))
        let terminal = Sim.wait(app, "calls.filter.Terminal")
        XCTAssertEqual(terminal.label, "Terminal, 1 call, Last call 3s")
        XCTAssertEqual(Sim.wait(app, "calls.filter.Read").label, "Read, 1 call, Done")
        terminal.tap()
        let first = Sim.wait(app, "calls.row.0")
        Sim.until(10, "One measured terminal command") {
            terminal.isSelected && first.label.contains("3s") && !Sim.element(app, "calls.row.1").exists
        }
        Sim.shot("tools-activity")
        XCTAssertFalse(Sim.element(app, "access.summary").exists)
        Sim.wait(app, "calls.access").tap()
        Sim.wait(app, "access.summary")
        Sim.wait(app, "access.back").tap()
        Sim.until(10, "Returning keeps the terminal filter") { terminal.isSelected && first.label.contains("3s") }
        Sim.wait(app, "calls.filter.All").tap()
        Sim.wait(app, "calls.row.1")
        XCTAssertTrue(first.label.contains("Read"))
    }
}
