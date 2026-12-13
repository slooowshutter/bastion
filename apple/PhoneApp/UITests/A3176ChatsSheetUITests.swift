import XCTest

@MainActor
final class A3176ChatsSheetUITests: XCTestCase {
    func test_a3176_openSwitchAndReturn() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        Sim.wait(app, "chat.title").tap()
        let current = Sim.wait(app, "chat.tab.tab-rule")
        let older = Sim.wait(app, "chat.tab.tab-review")
        Sim.until(15, "The selected chat has the latest visible message") {
            current.isSelected && current.label.contains("I want to start the web app")
        }
        XCTAssertTrue(current.label.contains("Tie-break rule"))
        XCTAssertFalse(current.label.contains("npm run"))
        XCTAssertFalse(older.label.contains("start the web app"))
        XCTAssertTrue(older.label.contains("Working"))
        XCTAssertTrue(Sim.wait(app, "chat.tab.tab-badge").label.contains("Idle"))
        for id in ["chats.ship", "open-terminal", "chats.changes", "chat.new"] { Sim.wait(app, id) }
        Sim.shot("chats-sheet")
        older.tap()
        let title = Sim.wait(app, "chat.title")
        Sim.until(15, "The older chat is on screen") { title.isHittable && title.label.contains("Review before merge") }
        title.tap()
        Sim.until(15, "The new selection has no borrowed preview") { older.isSelected && !older.label.contains("start the web app") }
        XCTAssertFalse(current.label.contains("start the web app"))
        current.tap()
        Sim.wait(app, "approval.dock")
    }
}
