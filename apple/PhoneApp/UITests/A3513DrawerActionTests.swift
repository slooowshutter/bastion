import XCTest

@MainActor
final class A3513DrawerActionTests: XCTestCase {
    func test_a3513_actionsReviewTheSpecificBranchOrProjectWithoutWriting() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        let menu = home.isHittable ? home : chat

        func search(_ term: String, _ id: String) -> XCUIElement {
            menu.tap()
            let field = Sim.wait(app, "drawer.search")
            field.tap()
            field.typeText(term)
            let action = Sim.wait(app, "drawer.action.\(id)")
            XCTAssertTrue(action.label.contains("Home Mac"), action.label)
            XCTAssertTrue(action.isHittable)
            return action
        }

        let review = search("view pr 212", "view.fixture.ws-admin")
        XCTAssertTrue(review.label.contains("Admin charts"))
        Sim.shot("drawer-action-review")
        review.tap()
        Sim.until(15, "Ship reviews the selected branch") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()
        Sim.until(10, "Back to the same page") { menu.isHittable }

        search("new bastion", "new.fixture.proj-fixture").tap()
        let project = Sim.wait(app, "newWorkspace.target")
        XCTAssertTrue(project.label.contains("bastion"), project.label)
        XCTAssertFalse(Sim.wait(app, "newWorkspace.create").isEnabled)
        Sim.wait(app, "newWorkspace.close").tap()
        Sim.until(10, "No workspace started") { menu.isHittable }
    }
}
