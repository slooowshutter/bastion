import XCTest

@MainActor
final class A3589UsageWarningTests: XCTestCase {
    func test_a3589_emphasisFollowsTheChosenWindowAndTheSecondAccountStaysUnknown() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-account-priority"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let summary = Sim.wait(app, "usage.accounts.summary")
        XCTAssertTrue(summary.label.contains("Some limits are unknown"), summary.label)
        let note = Sim.wait(app, "usage.accounts.note")
        XCTAssertTrue(note.label.contains("Claude account c") && note.label.contains("No limit readings"), note.label)
        let first = Sim.wait(app, "usage.accounts.window")
        XCTAssertTrue(first.label.contains("21% used") && first.label.contains("79% left"), first.label)
        Sim.wait(app, "usage.accounts.weekly_all").tap()
        Sim.until(10, "The weekly reading takes priority") {
            first.label.contains("This week") && first.label.contains("62% left")
        }
        Sim.shot("usage-window-allowance")
        let week = Sim.wait(app, "usage.week")
        if !week.isHittable { app.swipeUp() }
        week.tap()
        Sim.until(10, "The token period leaves the window selection intact") {
            week.isSelected && first.exists && first.label.contains("62% left") && note.exists
        }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "sheet.settings")
        XCTAssertTrue(Sim.wait(app, "settings.accounts.session").isSelected)
    }
}
