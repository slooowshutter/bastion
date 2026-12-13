import XCTest

@MainActor
final class A3173WorkspaceMenuTests: XCTestCase {
    private func drawer() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-phone.lastChat", "fixture\nws-tie"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.search")
        return app
    }

    private func item(_ app: XCUIApplication, _ action: String, _ label: String) -> XCUIElement {
        let match = NSPredicate(format: "identifier == %@ OR label == %@", "drawer.workspace.\(action)", label)
        let button = app.descendants(matching: .any).matching(match).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), label)
        return button
    }

    func test_a3173_markReadThenOpenShipOnTheSelectedWorkspace() {
        let app = drawer()
        let search = Sim.wait(app, "drawer.search")
        search.tap()
        search.typeText("Admin charts")
        let workspace = Sim.wait(app, "drawer.workspace.fixture.ws-admin")
        workspace.press(forDuration: 1.2)
        let read = item(app, "read", "Mark as read")
        XCTAssertTrue(read.isEnabled)
        Sim.shot("workspace-menu")
        read.tap()
        Sim.until(10, "the drawer stays open after marking the chat read") { workspace.isHittable && !read.exists }
        workspace.press(forDuration: 1.2)
        XCTAssertFalse(item(app, "read", "Mark as read").isEnabled)
        item(app, "ship", "PR #212").tap()
        Sim.until(15, "Ship opens the selected branch") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()
        Sim.until(10, "Ship closes without opening another chat") {
            Sim.element(app, "home.menu").isHittable || Sim.element(app, "chat.menu").isHittable
        }
    }

    func test_a3173_openTerminalAboveTheWorkspaceChat() {
        let app = drawer()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").press(forDuration: 1.2)
        XCTAssertFalse(item(app, "read", "Mark as read").isEnabled)
        item(app, "terminal", "Open terminal").tap()
        Sim.wait(app, "screen.terminal")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "screen.chat")
    }
}
