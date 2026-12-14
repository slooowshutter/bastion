import XCTest

@MainActor
final class A3583ChangesTests: XCTestCase {
    func test_a3583_fileListStaysVisibleWhileScrollingSwitchingAndCollapsingTheDiff() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.row.fixture/ws-admin").tap()
        let card = Sim.wait(app, "chat.changes")
        card.tap()
        let first = Sim.wait(app, "changes.file.0")
        let second = Sim.wait(app, "changes.file.1")
        second.tap()
        let diff = Sim.wait(app, "changes.diff")
        let files = Sim.wait(app, "changes.files")
        let heading = Sim.wait(app, "changes.hunk.0")
        XCTAssertTrue(heading.label.contains("From line 1"), heading.label)
        let line = Sim.wait(app, "changes.line.0.0")
        XCTAssertTrue(line.label.contains("New line 1") && line.label.contains("added"), line.label)
        XCTAssertLessThanOrEqual(files.frame.height, Sim.wait(app, "sheet.changes").frame.height * 0.4)
        XCTAssertLessThanOrEqual(files.frame.maxY, diff.frame.minY)
        Sim.shot("changes-split-diff")
        let top = files.frame.minY
        diff.swipeUp()
        Sim.until(10, "Diff scrolled independently") { !heading.isHittable && first.isHittable }
        XCTAssertEqual(files.frame.minY, top)
        first.tap()
        Sim.until(10, "The replacement diff starts with the removed line") {
            line.exists && line.label.contains("Old line 1") && line.label.contains("removed")
        }
        XCTAssertEqual(first.value as? String, "Expanded")
        XCTAssertEqual(second.value as? String, "Collapsed")
        first.tap()
        Sim.until(10, "The file list returns to its full height") {
            !diff.exists && files.frame.height > Sim.element(app, "sheet.changes").frame.height * 0.4
        }
        Sim.wait(app, "changes.done").tap()
        Sim.until(10, "Same workspace") { card.isHittable }
    }
}
