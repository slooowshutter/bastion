import XCTest

@MainActor
final class A3835RunningServersTests: XCTestCase {
    func test_a3835_runningListsCurrentServersWithoutOpeningATerminalOrLeavingTheChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-load", "--fixture-running-servers"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let title = Sim.wait(app, "chat.title").label
        menu.tap()
        Sim.wait(app, "drawer.machines").tap()
        let key = "7e877044-fe03-46b4-a71f-13504c593835"
        let running = Sim.wait(app, "machines.running.fixture")
        for _ in 0..<4 where !running.isHittable { app.swipeUp() }
        XCTAssertEqual(running.value as? String, "Collapsed")
        XCTAssertTrue(running.label.contains("Home Mac") && running.label.contains("3 listening ports"), running.label)
        let group = Sim.element(app, "running.workspace." + key)
        XCTAssertFalse(group.exists)
        running.tap()
        let other = Sim.wait(app, "running.port.\(key).8080")
        for _ in 0..<4 where !other.isHittable { app.swipeUp() }
        XCTAssertEqual(group.label, "Charts / Preview")
        let first = Sim.wait(app, "running.port.\(key).3000")
        let second = Sim.wait(app, "running.port.\(key).5173")
        XCTAssertTrue(first.label.contains("node") && first.label.contains("Terminal process"), first.label)
        XCTAssertTrue(second.label.contains("vite") && second.label.contains("Agent process"), second.label)
        XCTAssertTrue(other.label.contains("Server") && !other.label.contains("private") && !other.label.contains("process"), other.label)
        XCTAssertFalse(Sim.element(app, "machines.terminal.status").exists)
        Sim.shot("iphone-running-servers")
        if !running.isHittable { app.swipeDown() }
        running.tap()
        Sim.until(15, "Running is collapsed") { !group.exists }
        Sim.wait(app, "machines.terminal.fixture")
        Sim.wait(app, "machines.done").tap()
        Sim.until(15, "Same chat with approval pending") {
            Sim.element(app, "chat.title").label == title && Sim.element(app, "approval.allow").isHittable
        }
    }
}
