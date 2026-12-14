import XCTest

@MainActor
final class A3923DrawerGroupLookTests: XCTestCase {
    func test_a3923_existingGroupAndNoGroupAppearInTheDrawerAndCheckedMoveMenu() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-review-mark"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let grouping = app.segmentedControls.buttons["My groups"].firstMatch
        XCTAssertTrue(grouping.waitForExistence(timeout: 10))
        grouping.tap()
        let admin = Sim.wait(app, "drawer.workspace.fixture.ws-admin")
        let heading = app.staticTexts["Dashboard · 1"].firstMatch
        let rest = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No group · '")).firstMatch
        Sim.until(10, "Group headings above the workspace rows") {
            heading.exists && rest.exists && admin.isHittable
        }
        Sim.shot("iphone-owner-group-sections")

        admin.press(forDuration: 1)
        let move = app.buttons["Move to group"].firstMatch
        Sim.until(10, "Workspace menu offers Move to group") { move.isHittable }
        move.tap()
        let none = app.buttons["No group"].firstMatch
        let dashboard = app.buttons.matching(NSPredicate(format: "label == 'Dashboard'"))
        Sim.until(10, "The current group is checked, No group is available") {
            none.isHittable && !none.isSelected && dashboard.allElementsBoundByIndex.contains { $0.isHittable && $0.isSelected }
        }
        Sim.shot("iphone-owner-group-menu")
        dashboard.allElementsBoundByIndex.first(where: { $0.isHittable && $0.isSelected })?.tap()
        Sim.until(10, "Selecting the current group leaves the row in place") { admin.isHittable && heading.exists }
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("Admin charts")
        Sim.until(10, "Search hides the empty heading") { admin.isHittable && heading.exists && !rest.exists }
    }
}
