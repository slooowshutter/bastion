import XCTest

@MainActor
final class A3755ProjectDashboardTests: XCTestCase {
    func test_a3755_drillDownToTheRealStageAndKeepTheChatDraftAndPendingApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-scope"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep this draft"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.projects").tap()
        let menu = Sim.wait(app, "projects.layout")
        XCTAssertEqual(menu.value as? String, "List")
        menu.tap()
        Sim.wait(app, "projects.layout.dashboard").tap()
        let total = Sim.wait(app, "projects.dashboard.count.all")
        XCTAssertEqual(total.value as? String, "11")
        Sim.shot("projects-dashboard")
        let gallery = Sim.wait(app, "projects.dashboard.gallery")
        for _ in 0..<4 where !gallery.isHittable { app.swipeUp() }
        gallery.tap()
        Sim.until(10, "Full gallery") { menu.value as? String == "Gallery" }
        Sim.wait(app, "projects.dashboard.back").tap()
        Sim.until(10, "Back to Dashboard") { menu.value as? String == "Dashboard" && total.exists }
        let studio = Sim.wait(app, "projects.organization.1")
        for _ in 0..<4 where !studio.isHittable { app.swipeDown() }
        studio.tap()
        Sim.until(10, "Empty active project") { studio.isSelected && total.value as? String == "0" }
        Sim.wait(app, "projects.dashboard.empty")
        Sim.wait(app, "projects.organization.0").tap()
        Sim.until(10, "Original organization") { total.value as? String == "11" }
        let building = Sim.wait(app, "projects.dashboard.count.2")
        if !building.isHittable { total.swipeLeft() }
        XCTAssertEqual(building.label, "Building")
        XCTAssertEqual(building.value as? String, "4")
        building.tap()
        XCTAssertEqual(Sim.wait(app, "project.agents.fixture/proj-fixture").label, "All project agents")
        let row = Sim.wait(app, "project.workspace.fixture/ws-tie")
        XCTAssertFalse(Sim.element(app, "project.workspace.fixture/ws-admin").exists)
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        Sim.until(15, "Same workspace and answer still pending") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
