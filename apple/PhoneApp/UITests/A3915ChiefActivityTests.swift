import XCTest

@MainActor
final class A3915ChiefActivityTests: XCTestCase {
    func test_a3915_onlyExplicitChecksShowTheUnsupportedActivityReport() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--chief"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        (home.exists ? home : menu).tap()
        Sim.wait(app, "drawer.chief").tap()
        Sim.wait(app, "chief.thread.fixture.chat-chief-walk")
        Sim.wait(app, "chief.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.agents").tap()
        let root = Sim.wait(app, "agents.chief")
        let report = Sim.element(app, "agents.chief.activity.fixture")
        let issue = Sim.element(app, "agents.chief.activity.error.fixture")
        XCTAssertFalse(report.exists)
        root.tap()
        Sim.until(10, "Explicit Chief activity button") { report.exists }
        XCTAssertFalse(issue.exists)
        XCTAssertTrue(report.label.contains("Check today"), report.label)
        // The floating search field can cover a button even when AX reports it as hittable.
        let search = app.searchFields.firstMatch
        if search.exists, report.frame.maxY >= search.frame.minY {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(
                forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.47)))
            Sim.until(10, "Chief activity above the search field") {
                report.isHittable && (!search.exists || report.frame.maxY < search.frame.minY)
            }
        }
        report.tap()
        Sim.until(10, "The fixture has no verified usage report") { issue.exists && report.label.contains("Refresh") }
        XCTAssertTrue(issue.label.contains("verified activity report"), issue.label)
        XCTAssertFalse(Sim.element(app, "agents.chief.activity.summary.fixture").exists)
        for _ in 0..<3 where !root.isHittable { app.swipeDown() }
        root.tap()
        Sim.until(10, "Collapsed Chief hides the report") { !report.exists && !issue.exists }
        root.tap()
        Sim.until(10, "Opening Chief again does not query") { report.exists && report.label.contains("Check today") }
        XCTAssertFalse(issue.exists)
        XCTAssertFalse(Sim.element(app, "screen.chief-thread").exists)
    }
}
