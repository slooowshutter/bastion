import XCTest

@MainActor final class A4381ActivityMenuTests: XCTestCase {
    func test_a4381_filterWaitingAndOpenTheSameChatWithoutAnsweringIt() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family"])
        let home = Sim.element(app, "screen.home")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Initial page") { home.exists || menu.exists }
        if !home.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.pages").tap()
        Sim.wait(app, "home.pages.activity").tap()
        let filter = Sim.wait(app, "activity.filter")
        let total = filter.value as? String
        XCTAssertTrue(total?.hasPrefix("All") == true)
        func narrow() {
            filter.tap()
            Sim.wait(app, "activity.filter.waiting").tap()
            Sim.until(10, "Only waiting chats") { (filter.value as? String)?.hasPrefix("Waiting") == true }
        }
        narrow()
        let waiting = Sim.wait(app, "activity.chat.fixture/ws-tie.tab-rule")
        XCTAssertTrue(waiting.label.contains("Waiting"))
        filter.tap()
        Sim.wait(app, "activity.filter.all").tap()
        Sim.until(10, "All chats return") { filter.value as? String == total }
        narrow()
        Sim.shot("activity-waiting")
        waiting.tap()
        Sim.wait(app, "screen.chat")
        XCTAssertTrue(Sim.wait(app, "approval.allow").isEnabled)
    }
}
