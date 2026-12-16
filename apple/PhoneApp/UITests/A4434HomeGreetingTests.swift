import XCTest

@MainActor
final class A4434HomeGreetingTests: XCTestCase {
    func test_a4434_largeGreetingAndWorkingAgentsOnHome() {
        continueAfterFailure = false
        let app = Sim.launch([
            "--fixture", "--fixture-running-review", "--fixture-agent-family", "-phone.opensOnHome", "YES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        let greeting = Sim.wait(app, "home.greeting")
        XCTAssertTrue(["Good morning", "Good afternoon", "Good evening", "Welcome back"].contains(greeting.label))
        let date = Sim.wait(app, "home.date")
        XCTAssertFalse(date.label.isEmpty)
        XCTAssertFalse(date.label.contains(greeting.label))
        let working = Sim.wait(app, "home.working")
        Sim.shot("home-greeting-large")
        working.tap()
        Sim.wait(app, "agents.summary")
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }
}
