import XCTest

@MainActor
final class A4490RecentMergesTests: XCTestCase {
    func test_a4490_recentMergesAreLocalAndCollapseOnRecheck() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-project-merges", "-phone.opensOnHome", "YES"])
        let menu = Sim.wait(app, "home.merges.menu")
        func reveal(_ item: XCUIElement) {
            for _ in 0..<12 where !item.isHittable || item.frame.maxY > app.frame.height * 0.79 {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.46))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
            }
            XCTAssertTrue(item.isHittable)
        }
        let recent = Sim.element(app, "home.merges.recent")
        let first = Sim.element(app, "home.merges.row.1")
        let second = Sim.element(app, "home.merges.row.2")
        let scope = "bastion-sample/bastion on Home Mac"
        reveal(menu)
        XCTAssertFalse(recent.exists)
        menu.tap()
        XCTAssertTrue(app.buttons[scope].waitForExistence(timeout: 10))
        app.buttons[scope].tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 10))
        reveal(recent)
        XCTAssertEqual(recent.label, "Recent merges for \(scope)")
        XCTAssertFalse(first.exists)
        recent.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.label.hasPrefix("Pull request #1 · "))
        XCTAssertFalse(second.exists)
        let result = Sim.wait(app, "home.merges.result")
        XCTAssertTrue(result.label.hasPrefix("1 pull request · GitHub through "))
        Sim.wait(app, "home.merges.recheck").tap()
        Sim.until(10, "a fresh collapsed report") {
            result.exists && result.label.hasPrefix("2 pull requests · GitHub through ") && recent.exists && !first.exists
        }
        XCTAssertFalse(second.exists)
        recent.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        XCTAssertTrue(first.exists)
        XCTAssertLessThan(second.frame.minY, first.frame.minY)
        menu.tap()
        let other = app.buttons["studio/bastion on Home Mac"]
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        other.tap()
        Sim.until(10, "the other repository has no rows") {
            result.exists && result.label.hasPrefix("0 pull requests · GitHub through ") && !recent.exists && !first.exists && !second.exists
        }
    }
}
