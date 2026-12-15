import XCTest

@MainActor
final class A4064HabitTests: XCTestCase {
    func test_a4064_createPauseAndReadAManualReportOnTheSelectedMac() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-habits"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.habits").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.habits").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.habits").tap()
        XCTAssertTrue(Sim.wait(app, "habits.machine").label.contains("Home Mac"))
        Sim.wait(app, "habits.new").tap()
        Sim.wait(app, "habits.next").tap()
        XCTAssertFalse(Sim.wait(app, "habits.next").isEnabled)
        XCTAssertTrue(Sim.wait(app, "habits.project").label.contains("bastion"))
        let name = Sim.wait(app, "habits.name")
        name.tap()
        name.typeText("Fixture activity")
        let note = Sim.wait(app, "habits.note")
        note.tap()
        note.typeText("Check the counts")
        Sim.wait(app, "habits.next").tap()
        Sim.until(10, "The rules replace the fields") { !Sim.element(app, "habits.name").exists }
        Sim.wait(app, "habits.next").tap()
        let create = Sim.wait(app, "habits.create")
        XCTAssertTrue(app.staticTexts["Fixture activity"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Check the counts"].firstMatch.exists)
        create.tap()
        let pause = Sim.wait(app, "habits.pause")
        pause.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        Sim.wait(app, "habits.resume")
        Sim.wait(app, "habits.run").tap()
        Sim.wait(app, "habits.report")
        XCTAssertTrue(app.staticTexts["Manual report"].firstMatch.exists)
        XCTAssertTrue(Sim.element(app, "habits.resume").exists)
        Sim.shot("a4064-paused-manual-report")
        Sim.wait(app, "habits.done").tap()
        Sim.wait(app, "home.habits").tap()
        Sim.wait(app, "habits.report")
        XCTAssertTrue(app.staticTexts["Manual report"].firstMatch.exists)
        XCTAssertTrue(Sim.element(app, "habits.resume").exists)
    }
}
