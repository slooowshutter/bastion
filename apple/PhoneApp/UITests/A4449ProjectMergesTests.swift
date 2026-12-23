import XCTest

@MainActor
final class A4449ProjectMergesTests: XCTestCase {
    func test_a4449_explicitCheckAndRecheckOnlyOnTheChosenRepository() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-project-merges", "-phone.opensOnHome", "YES"])
        let menu = Sim.wait(app, "home.merges.menu")
        let result = Sim.element(app, "home.merges.result")
        let source = Sim.element(app, "home.merges.source")
        func reveal(_ item: XCUIElement) {
            for _ in 0..<12 where !item.isHittable || item.frame.maxY > app.frame.height * 0.79 {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.46))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
            }
            XCTAssertTrue(item.isHittable)
        }
        reveal(menu)
        XCTAssertFalse(result.exists)
        let first = "bastion-sample/bastion on Home Mac"
        let other = "studio/bastion on Home Mac"
        menu.tap()
        XCTAssertTrue(app.buttons[first].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons[other].exists)
        XCTAssertFalse(result.exists)
        app.buttons[first].tap()
        Sim.until(10, "first explicit GitHub check") {
            result.exists && result.label.hasPrefix("1 pull request · GitHub through ")
        }
        XCTAssertEqual(source.label, first)
        let recheck = Sim.wait(app, "home.merges.recheck")
        reveal(recheck)
        recheck.tap()
        Sim.until(10, "recheck the same repository") { result.label.hasPrefix("2 pull requests · GitHub through ") }
        XCTAssertEqual(source.label, first)
        menu.tap()
        XCTAssertTrue(app.buttons[other].waitForExistence(timeout: 10))
        app.buttons[other].tap()
        Sim.until(10, "a verified empty result for the other project") {
            source.label == other && result.label.hasPrefix("0 pull requests · GitHub through ")
        }
        Sim.shot("home-project-merges")
    }
}
