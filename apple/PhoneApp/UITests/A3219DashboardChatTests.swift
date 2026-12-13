import XCTest

@MainActor
final class A3219DashboardChatTests: XCTestCase {
    func test_a3219_openWaitingChatWithoutAnsweringAndKeepFullList() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let card = Sim.wait(app, "home.waiting.fixture/ws-tie.tab-rule")
        let count = Sim.wait(app, "home.needsYou").label
        for word in ["Standings tie-break", "Waiting for approval", "bastion", "Home Mac"] {
            XCTAssertTrue(card.label.contains(word), card.label)
        }
        XCTAssertFalse(card.label.contains("npm"))
        Sim.shot("dashboard-waiting-chat")
        card.tap()
        Sim.wait(app, "approval.dock")
        Sim.wait(app, "approval.allow")
        Sim.wait(app, "approval.deny")
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.until(15, "Returning keeps the same unanswered chat") { card.isHittable }
        let full = Sim.wait(app, "home.needsYou")
        XCTAssertEqual(full.label, count)
        full.tap()
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.ask.fixture.tab-rule")
        Sim.wait(app, "needsYou.test.fixture.ws-admin.charts")
    }
}
