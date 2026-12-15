import XCTest

@MainActor
final class A3946UsageBarTests: XCTestCase {
    func test_a3946_tappingProportionalSharesAndTheLegendLeavesTheQuotaUntouched() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-split"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let quota = Sim.wait(app, "usage.accounts.window")
        XCTAssertTrue(quota.label.contains("21% used"))
        XCTAssertFalse(Sim.element(app, "usage.split.bar").exists)
        Sim.wait(app, "usage.split").tap()
        let bar = Sim.wait(app, "usage.split.bar")
        let first = Sim.wait(app, "usage.split.part.0")
        let last = Sim.wait(app, "usage.split.part.1")
        let readout = Sim.element(app, "usage.split.readout")
        XCTAssertFalse(readout.exists)
        if !bar.isHittable { app.swipeUp() }
        XCTAssertTrue(bar.isHittable)
        func tap(_ position: CGFloat) {
            bar.coordinate(withNormalizedOffset: CGVector(dx: position, dy: 0.5)).tap()
        }
        // The first share covers three quarters of this fixture's bar.
        tap(0.65)
        Sim.until(10, "The first share matches its legend") {
            first.isSelected && !last.isSelected && readout.exists && readout.label == first.label
        }
        XCTAssertTrue(first.label.contains("$3.00") && first.label.contains("75%"))
        tap(0.9)
        Sim.until(10, "The smaller share matches its legend") {
            !first.isSelected && last.isSelected && readout.exists && readout.label == last.label
        }
        XCTAssertTrue(last.label.contains("$1.00") && last.label.contains("25%"))
        XCTAssertTrue(quota.label.contains("21% used"))
        Sim.shot("usage-bar-share")
        tap(0.9)
        Sim.until(10, "Tapping the same share clears the choice") {
            !readout.exists && !first.isSelected && !last.isSelected
        }
        first.tap()
        Sim.until(10, "The legend selects a share") { first.isSelected && readout.exists && readout.label == first.label }
        tap(0.15)
        Sim.until(10, "Tapping the same share clears the legend") { !readout.exists && !first.isSelected }
        XCTAssertTrue(quota.label.contains("21% used"))
        XCTAssertTrue(Sim.wait(app, "usage.split.note").label.contains("unpriced"))
    }
}
