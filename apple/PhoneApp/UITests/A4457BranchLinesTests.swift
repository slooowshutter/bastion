import XCTest

@MainActor
final class A4457BranchLinesTests: XCTestCase {
    func test_a4457_checkOneLocalBranchFromToday() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-project-merges", "--fixture-branch-history", "-phone.opensOnHome", "YES"])
        let menu = Sim.wait(app, "home.lines.menu")
        let result = Sim.element(app, "home.lines.result")
        for _ in 0..<12 where !menu.isHittable || menu.frame.maxY > app.frame.height * 0.7 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.46))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(menu.isHittable)
        XCTAssertFalse(result.exists)
        let label = "bern/admin-charts · Admin charts · bastion on Home Mac"
        menu.tap()
        XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 10))
        XCTAssertFalse(result.exists)
        app.buttons[label].tap()
        Sim.until(10, "local history read completes") {
            result.exists && result.label.contains(" added · ") && result.label.hasSuffix(" removed")
        }
        XCTAssertEqual(Sim.wait(app, "home.lines.source").label, label)
        XCTAssertTrue(Sim.wait(app, "home.lines.scope").label.hasPrefix("Origin tracking base main · through "))
        XCTAssertTrue(Sim.wait(app, "home.lines.recheck").exists)
        XCTAssertTrue(Sim.wait(app, "home.merges.menu").exists)
    }
}
