import XCTest

@MainActor
final class A3213RecentUITests: XCTestCase {
    func test_a3213_openRecentChatDirectlyFromDashboard() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        if !home.exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let chat = Sim.element(app, "home.recent.fixture/ws-tie.tab-rule")
        for _ in 0..<8 where !chat.isHittable { app.swipeUp() }
        XCTAssertTrue(chat.isHittable)
        XCTAssertTrue(chat.label.contains("Home Mac"))
        Sim.shot("home-recent")
        chat.tap()
        Sim.wait(app, "screen.chat")
    }
}
