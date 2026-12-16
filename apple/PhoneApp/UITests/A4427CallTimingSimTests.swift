import XCTest

@MainActor final class A4427CallTimingSimTests: XCTestCase {
    func test_a4427_onlyTheExpandedMeasuredCallShowsTiming() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-before-request", "-phone.opensOnHome", "YES"])
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        let strip = Sim.wait(app, "agent.steps.timeline")
        let timing = Sim.element(app, "calls.timing")
        XCTAssertFalse(timing.exists)
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3)).tap()
        Sim.until(10, "Selected terminal call timing") { timing.exists && timing.label == "Measured step 1 of 1" }
        let details = timing.value as? String ?? ""
        XCTAssertTrue(details.contains("+0 ms from the first measured step"))
        XCTAssertTrue(details.contains("Took 3s"))
        XCTAssertTrue(details.contains("\(1.0.formatted(.percent)) of measured tool time in this list"))
        XCTAssertTrue(Sim.wait(app, "calls.input").label.contains("npm test"))
        Sim.shot("expanded-call-timing")
        Sim.wait(app, "calls.filter.Read").tap()
        Sim.until(10, "Read filter drops the previous timing") { !strip.exists && !timing.exists }
        Sim.wait(app, "calls.row.0").tap()
        XCTAssertTrue(Sim.wait(app, "calls.output").label.contains("First fixture line"))
        XCTAssertFalse(timing.exists)
        Sim.wait(app, "calls.done").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.until(10, "Viewing measured calls leaves the approval unanswered") { approval.isHittable }
    }
}
