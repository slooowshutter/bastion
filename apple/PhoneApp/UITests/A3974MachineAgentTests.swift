import XCTest

@MainActor
final class A3974MachineAgentTests: XCTestCase {
    func test_a3974_inspectAnApprovalGoBackThenOpenTheRunningChatOnThatMac() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-facts", "--fixture-tool-comparison", "--fixture-running-review"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Review before answering"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.machines").tap()
        let mac = Sim.wait(app, "machines.row.fixture")
        Sim.until(15, "The selected Mac is available") { mac.value as? String == "Collapsed" }
        mac.tap()
        let waiting = Sim.wait(app, "machines.details.fixture.chat.tab-rule")
        XCTAssertTrue(waiting.label.contains("Needs you"))
        waiting.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        XCTAssertEqual(Sim.wait(app, "inspect.pending").label, "1 pending approval · 0 queued messages")
        Sim.wait(app, "inspect.done").tap()
        Sim.until(15, "The same Mac is expanded") { mac.isSelected && waiting.isHittable }
        let running = Sim.wait(app, "machines.details.fixture.chat.tab-review")
        running.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Review before merge")
        Sim.wait(app, "agent.stop.fixture/ws-tie.tab-review")
        Sim.shot("machines-inspect-running-agent")
        Sim.wait(app, "inspect.chat").tap()
        let title = Sim.wait(app, "chat.title")
        Sim.until(15, "The selected Mac’s running chat opens") {
            title.isHittable && title.label.contains("Review before merge") && !Sim.element(app, "sheet.machines").exists
        }
        title.tap()
        let original = Sim.wait(app, "chat.tab.tab-rule")
        if !original.isHittable { Sim.wait(app, "sheet.chats").swipeUp() }
        original.tap()
        Sim.until(15, "The original draft and approval are untouched") {
            title.isHittable && title.label.contains("Tie-break rule") && composer.value as? String == draft && approval.isHittable
        }
    }
}
