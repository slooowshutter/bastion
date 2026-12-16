import XCTest

@MainActor
final class A4349HomeRunningTests: XCTestCase {
    func test_a4349_homeOpensAndClosesVerifiedListenersBelowUrgentItems() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-servers"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let button = Sim.wait(app, "home.running")
        XCTAssertLessThanOrEqual(Sim.wait(app, "needsYou.command").frame.maxY, button.frame.minY)
        let key = "fixture.7e877044-fe03-46b4-a71f-13504c593835"
        let group = Sim.element(app, "running.workspace." + key)
        XCTAssertFalse(group.exists)
        XCTAssertTrue(button.label.contains("3 listening ports on 1 Mac"), button.label)
        for _ in 0..<5 where !button.isHittable { app.swipeUp() }
        button.tap()
        XCTAssertEqual(Sim.wait(app, "home.running.mac.fixture").label, "Home Mac")
        Sim.until(10, "Visible project and workspace") { group.label == "Charts / Preview" }
        let unknown = Sim.wait(app, "running.port.\(key).8080")
        for _ in 0..<4 where !unknown.isHittable { app.swipeUp() }
        XCTAssertTrue(Sim.wait(app, "running.port.\(key).3000").label.contains("Terminal process"))
        XCTAssertTrue(Sim.wait(app, "running.port.\(key).5173").label.contains("Agent process"))
        XCTAssertTrue(unknown.label.contains("Server") && !unknown.label.contains("private") && !unknown.label.contains("process"))
        for _ in 0..<4 where !button.isHittable { app.swipeDown() }
        button.tap()
        Sim.until(10, "Dismissed on Home") { !group.exists && !unknown.exists && home.isHittable }
    }
}
