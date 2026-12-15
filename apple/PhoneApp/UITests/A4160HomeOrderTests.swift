import XCTest

@MainActor
final class A4160HomeOrderTests: XCTestCase {
    func test_a4160_usageFollowsApprovalsAndPrecedesWorkspacesAndShipping() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-review-mark"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let approval = Sim.wait(app, "needsYou.command")
        let command = approval.label
        let meter = Sim.wait(app, "home.usage.window")
        let balance = Sim.wait(app, "home.usage.settings")
        let recent = Sim.wait(app, "home.continue.fixture/ws-ide.chat-ws-ide")
        let pipeline = Sim.wait(app, "home.pipeline")
        let review = Sim.wait(app, "home.review.fixture/ws-admin")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "home.usage.settings").count, 1)
        XCTAssertLessThanOrEqual(approval.frame.maxY, balance.frame.minY)
        XCTAssertLessThanOrEqual(meter.frame.maxY, recent.frame.minY)
        XCTAssertLessThanOrEqual(meter.frame.maxY, pipeline.frame.minY)
        XCTAssertLessThanOrEqual(meter.frame.maxY, review.frame.minY)
        let week = Sim.wait(app, "home.usage.weekly_all")
        for _ in 0..<4 where !week.isHittable { app.swipeUp() }
        XCTAssertTrue(week.isHittable)
        week.tap()
        Sim.until(10, "The weekly balance remains interactive") {
            meter.label.contains("38% used") && meter.label.contains("62% left")
        }
        XCTAssertEqual(approval.label, command)
    }
}
