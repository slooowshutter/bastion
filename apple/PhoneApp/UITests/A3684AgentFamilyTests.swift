import XCTest

@MainActor
final class A3684AgentFamilyTests: XCTestCase {
    func test_a3684_switchFamilyWhileViewingAccessThenExplicitlyReadTheSelectedChild() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family", "--fixture-tool-access"])
        let home = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        if !home.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "inspect.agent.fixture/ws-tie.tab-rule").tap()
        let lead = Sim.wait(app, "inspect.family.tab-rule")
        let child = Sim.wait(app, "inspect.family.tab-review")
        XCTAssertTrue(lead.isSelected)
        XCTAssertFalse(Sim.element(app, "inspect.family.tab-badge").exists)
        let check = Sim.wait(app, "inspect.access")
        let summary = Sim.element(app, "access.summary")
        XCTAssertFalse(summary.exists)
        check.tap()
        Sim.wait(app, "access.summary")
        XCTAssertTrue(summary.label.contains("1 of 2") && summary.label.contains("incomplete"), summary.label)
        XCTAssertTrue(Sim.wait(app, "access.row.0").label.contains("Off"))
        child.tap()
        Sim.until(10, "Child selected, prior report closed") {
            !summary.exists && child.isSelected && check.exists && Sim.element(app, "inspect.title").label == "Review before merge"
        }
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
        check.tap()
        Sim.wait(app, "access.summary")
        XCTAssertTrue(child.isSelected)
        Sim.shot("agent-tool-profile")
        let back = Sim.wait(app, "access.back")
        XCTAssertEqual(back.label, "Back to agent")
        back.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Review before merge")
        lead.tap()
        Sim.until(10, "Returning to the lead makes no read") { lead.isSelected && !summary.exists && check.exists }
        Sim.wait(app, "inspect.chat").tap()
        Sim.wait(app, "approval.dock")
        XCTAssertTrue(Sim.wait(app, "chat.title").label.contains("Tie-break rule"))
    }
}
