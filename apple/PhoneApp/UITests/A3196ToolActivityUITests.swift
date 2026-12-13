import XCTest

@MainActor
final class A3196ToolActivityUITests: XCTestCase {
    func test_a3196_oneFixtureCallAndTheSeparateChatHistory() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        Sim.until(30, "Dashboard or last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        if !home.exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let refresh = Sim.wait(app, "home.tools.refresh")
        for _ in 0..<6 where !refresh.isHittable { app.swipeUp() }
        let mac = Sim.wait(app, "home.tools.mac.fixture")
        Sim.until(10, "The fixture Mac contributes exactly one tool call") {
            mac.label.contains("Home Mac") && mac.label.contains("1 tool call")
        }
        let hours = Sim.wait(app, "home.tools.hours")
        XCTAssertTrue(hours.label.contains("Home Mac"))
        refresh.tap()
        Sim.until(10, "Refreshing does not add the same call twice") { hours.exists && mac.label.contains("1 tool call") }
        Sim.shot("dashboard-tool-calls")
        let chats = Sim.wait(app, "home.activity.chats")
        if !chats.isHittable { app.swipeUp() }
        chats.tap()
        Sim.wait(app, "activity.chat.fixture/ws-tie.tab-rule").tap()
        Sim.wait(app, "screen.chat")
    }
}
