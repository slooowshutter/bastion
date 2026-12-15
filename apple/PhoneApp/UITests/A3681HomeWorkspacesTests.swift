import XCTest

@MainActor
final class A3681HomeWorkspacesTests: XCTestCase {
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable || element.frame.maxY > app.frame.height * 0.79 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.52))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(element.isHittable)
    }

    private func home() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family"])
        let dashboard = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { dashboard.exists || chat.exists }
        if !dashboard.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let toggle = Sim.wait(app, "home.workspaces.toggle")
        reveal(toggle, in: app)
        XCTAssertTrue(toggle.label.contains("All workspaces ("))
        Sim.wait(app, "home.continue.fixture/ws-ide.chat-ws-ide")
        toggle.tap()
        Sim.until(10, "Expanded workspaces") { toggle.label == "Only recent" }
        return app
    }

    func test_a3681_foldAndReopenThenNavigateToTheWaitingWorkspace() {
        let app = home()
        let toggle = Sim.wait(app, "home.workspaces.toggle")
        let waiting = Sim.wait(app, "home.workspace.fixture/ws-tie")
        XCTAssertTrue(waiting.label.contains("Standings tie-break") && waiting.label.contains("bastion"), waiting.label)
        toggle.tap()
        Sim.until(10, "Back to recent chats") {
            !waiting.exists && Sim.element(app, "home.continue.fixture/ws-ide.chat-ws-ide").exists
        }
        toggle.tap()
        reveal(waiting, in: app)
        Sim.shot("home-all-workspaces")
        waiting.tap()
        Sim.wait(app, "approval.dock")
        XCTAssertTrue(Sim.wait(app, "chat.title").label.contains("Tie-break rule"))
    }

    func test_a3681_inspectSpecificAgentThenOpenItsChat() {
        let app = home()
        let inspect = Sim.wait(app, "inspect.home.fixture/ws-tie")
        reveal(inspect, in: app)
        inspect.tap()
        Sim.wait(app, "inspect.choice.fixture/ws-tie.tab-rule").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        Sim.wait(app, "inspect.team.tab-review").tap()
        Sim.until(10, "Child chosen") { Sim.element(app, "inspect.title").label == "Review before merge" }
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
        Sim.wait(app, "inspect.chat").tap()
        Sim.wait(app, "screen.chat")
        XCTAssertTrue(Sim.wait(app, "chat.title").label.contains("Review before merge"))
    }
}
