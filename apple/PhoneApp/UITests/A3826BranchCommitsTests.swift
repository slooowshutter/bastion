import XCTest

@MainActor
final class A3826BranchCommitsTests: XCTestCase {
    func test_a3826_checkCommitsReturnsToTheSameScrolledDiff() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-branch-history"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.acc448d2-8d37-45ee-a147-a9b4e6493826").tap()
        Sim.wait(app, "chat.changes").tap()
        let files = Sim.wait(app, "changes.file.1")
        files.tap()
        let diff = Sim.wait(app, "changes.diff")
        let heading = Sim.wait(app, "changes.hunk.0")
        diff.swipeUp()
        Sim.until(10, "Diff scrolled") { !heading.isHittable && files.isHittable }
        let check = Sim.wait(app, "changes.commits")
        XCTAssertFalse(Sim.element(app, "commits.summary").exists)
        check.tap()
        let summary = Sim.wait(app, "commits.summary")
        for text in ["2 commits", "bern/admin-charts", "bbbbbbb", "Origin tracking base main", "aaaaaaa"] {
            XCTAssertTrue(summary.label.contains(text), summary.label)
        }
        let first = Sim.wait(app, "commits.row." + String(repeating: "b", count: 40))
        let second = Sim.wait(app, "commits.row." + String(repeating: "c", count: 40))
        XCTAssertTrue(first.label.contains("Add daily traffic totals") && first.label.contains("394 added"), first.label)
        XCTAssertTrue(second.label.contains("Correct the overview series") && second.label.contains("18 removed"), second.label)
        Sim.shot("iphone-branch-commits")
        Sim.wait(app, "commits.done").tap()
        Sim.until(10, "The same diff is visible") { check.isHittable && diff.exists && files.isHittable }
        XCTAssertFalse(heading.isHittable)
        XCTAssertEqual(files.value as? String, "Expanded")
        check.tap()
        Sim.wait(app, "commits.summary")
        Sim.wait(app, "commits.done").tap()
        Sim.wait(app, "changes.done").tap()
        Sim.until(10, "Back in the chat") { Sim.element(app, "chat.changes").isHittable }
    }
}
