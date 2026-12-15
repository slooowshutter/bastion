import XCTest

@MainActor
final class A4210UsageSummaryTests: XCTestCase {
    func test_a4210_theCurrentWeeklyBalancePrecedesWaitingChatsOnce() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-wait"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()

        let summary = Sim.wait(app, "usage.accounts.summary")
        let week = Sim.wait(app, "usage.accounts.week")
        let waits = Sim.wait(app, "usage.wait.summary")
        XCTAssertTrue(week.label.contains("62% left") && week.label.contains("Resets"), week.label)
        XCTAssertTrue(waits.label.contains("2 chats"), waits.label)
        XCTAssertEqual(app.staticTexts.matching(identifier: "usage.accounts.summary").count, 1)
        XCTAssertEqual(app.staticTexts.matching(identifier: "usage.accounts.week").count, 1)
        XCTAssertLessThanOrEqual(summary.frame.maxY, week.frame.minY)
        XCTAssertLessThanOrEqual(week.frame.maxY, waits.frame.minY)
        XCTAssertTrue(week.isHittable)
        Sim.shot("usage-summary-above-waits")
    }
}
