import XCTest

@MainActor
final class A3689PhoneToolsComparisonTests: XCTestCase {
    func test_a3689_compareSwapFilterAndRefreshWithoutChangingToolsMac() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-tool-comparison"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.settings").tap()
        let tools = Sim.wait(app, "settings.tools")
        if !tools.isHittable { app.swipeUp() }
        tools.tap()
        let original = Sim.wait(app, "tools.machine").label
        Sim.wait(app, "tools.compare").tap()
        let left = Sim.wait(app, "tools.compare.first")
        let right = Sim.wait(app, "tools.compare.second")
        let first = left.value as? String
        let second = right.value as? String
        XCTAssertEqual(Set([first, second].compactMap { $0 }), Set(["Home Mac", "Work Mac"]))
        left.tap()
        app.buttons[second ?? ""].firstMatch.tap()
        Sim.until(10, "Picking the other Mac swaps the sides") {
            left.value as? String == second && right.value as? String == first
        }
        let summary = Sim.wait(app, "tools.compare.summary")
        XCTAssertTrue(summary.label.contains("2 incomplete"))
        let check = Sim.wait(app, "tools.compare.check")
        check.tap()
        Sim.until(15, "The default accounts differ for Codex") {
            summary.label.contains("1 of 2 differ") && summary.label.contains("0 incomplete")
        }
        let same = Sim.wait(app, "tools.compare.row.claude")
        XCTAssertTrue(same.label.contains("Same"))
        let toggle = Sim.wait(app, "tools.compare.differences")
        if !toggle.isHittable { app.swipeUp() }
        toggle.tap()
        let codex = Sim.wait(app, "tools.compare.row.codex")
        Sim.until(10, "Hide matching agents") { !same.exists && codex.label.contains("Different") }
        XCTAssertTrue(codex.label.contains("Not logged in"))
        XCTAssertTrue(codex.label.contains("Logged in"))
        Sim.shot("tools-comparison")
        if !check.isHittable { app.swipeDown() }
        XCTAssertEqual(check.label, "Refresh")
        check.tap()
        Sim.until(15, "Refresh confirmed") { summary.label.contains("1 of 2 differ") && !same.exists }
        Sim.wait(app, "tools.compare").tap()
        XCTAssertEqual(Sim.wait(app, "tools.machine").label, original)
    }
}
