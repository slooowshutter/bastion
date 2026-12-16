import XCTest

@MainActor
final class A4481WorkspaceFilterTests: XCTestCase {
    func test_a4481_switchMacFiltersAndReturnToTheOriginalDraftBeforeCreating() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-tool-comparison"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.newWorkspace").tap()
        Sim.wait(app, "newWorkspace.withMessage").tap()
        let filter = Sim.wait(app, "newWorkspace.runsOn")
        let projects = Sim.wait(app, "newWorkspace.target")
        let create = Sim.wait(app, "newWorkspace.create")
        func pick(_ name: String) {
            let item = app.buttons[name]
            Sim.until(10, "Menu offers \(name)") { item.isHittable }
            item.tap()
        }
        filter.tap()
        pick("Home Mac")
        projects.tap()
        pick("bastion · Home Mac")
        let prompt = Sim.wait(app, "newWorkspace.prompt")
        let message = "Keep this message on Home"
        prompt.tap()
        app.typeText(message)
        Sim.until(15, "First draft is ready") { create.isEnabled && filter.isHittable }

        filter.tap()
        pick("Work Mac")
        Sim.until(10, "A different filter keeps the original destination but disables Create") {
            !create.isEnabled && projects.label.contains("Home Mac") && prompt.value as? String == message
        }
        projects.tap()
        pick("bastion · Work Mac")
        Sim.until(10, "Work starts with an empty prompt") {
            projects.label.contains("Work Mac") && !create.isEnabled && prompt.value as? String != message
        }
        filter.tap()
        pick("All Macs")
        projects.tap()
        pick("bastion · Home Mac · Draft")
        Sim.until(15, "Home restores only its draft before explicit creation") {
            projects.label.contains("Home Mac") && prompt.value as? String == message && create.isEnabled
        }
        XCTAssertTrue(Sim.element(app, "sheet.newWorkspace").exists)
    }
}
