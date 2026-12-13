import XCTest

@MainActor
final class A3180NeedsYouApprovalTests: XCTestCase {
    private func answer(_ action: String, result: String) {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.menu").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.needsYou").tap()
        Sim.wait(app, "screen.needsYou")
        let command = Sim.wait(app, "needsYou.command")
        XCTAssertTrue(command.label.contains("npm run dev -- --port 3000"))
        let allow = Sim.wait(app, "needsYou.allow")
        let deny = Sim.wait(app, "needsYou.deny")
        XCTAssertTrue(allow.isHittable && deny.isHittable)
        Sim.shot("needs-you-command")
        Sim.wait(app, "needsYou." + action).tap()
        let message = Sim.wait(app, "needsYou.response")
        Sim.until(15, "fixture acknowledges the answer from Needs you") {
            message.label.contains(result) && !command.exists && !allow.exists && !deny.exists
        }
        XCTAssertFalse(Sim.element(app, "screen.chat").exists)
        message.tap()
        Sim.until(10, "dismiss answer message") { !message.exists }
    }

    func test_a3180_allowOnceFromTheVisibleCommand() {
        answer("allow", result: "Allowed once in Standings tie-break")
    }

    func test_a3180_denyFromTheVisibleCommand() {
        answer("deny", result: "Denied in Standings tie-break")
    }
}
