import XCTest

@MainActor
final class A4099HabitActivityTests: XCTestCase {
    func test_a4099_selectTheManualReportFromAnotherHabitAndDismissActivity() {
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
        createPaused("Weekly sample", in: app)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'habits.row.'"))
        let original = rows.firstMatch.identifier
        let id = String(original.dropFirst("habits.row.".count))
        XCTAssertFalse(id.isEmpty)
        Sim.wait(app, "habits.run").tap()
        Sim.wait(app, "habits.report")
        createPaused("Quiet sample", in: app)
        XCTAssertEqual(rows.count, 2)
        XCTAssertFalse(Sim.wait(app, original).isSelected)
        XCTAssertFalse(Sim.element(app, "habits.report").exists)

        Sim.wait(app, "habits.aroundNow").tap()
        let title = Sim.wait(app, "habits.activityTitle")
        let mark = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "habits.activity.mark.\(id)."
        )).firstMatch
        Sim.until(20, "Selectable manual run") { mark.isHittable }
        XCTAssertTrue(mark.label.contains("Weekly sample"))
        Sim.shot("a4099-around-now")
        mark.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        Sim.wait(app, "habits.report")
        XCTAssertTrue(Sim.wait(app, original).isSelected)
        XCTAssertTrue(app.staticTexts["Manual report"].firstMatch.exists)

        Sim.wait(app, "habits.aroundNow").tap()
        Sim.until(20, "Reopen the same report") { mark.isHittable }
        Sim.wait(app, "habits.closeActivity").tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        XCTAssertTrue(Sim.wait(app, original).isSelected)
        Sim.wait(app, "habits.report")
    }

    private func createPaused(_ title: String, in app: XCUIApplication) {
        Sim.wait(app, "habits.new").tap()
        Sim.wait(app, "habits.next").tap()
        let name = Sim.wait(app, "habits.name")
        name.tap()
        name.typeText(title)
        Sim.wait(app, "habits.next").tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        Sim.wait(app, "habits.next").tap()
        Sim.wait(app, "habits.create").tap()
        // Paused habits have no upcoming marks even when the simulator is just before Monday's slot.
        let pause = Sim.wait(app, "habits.pause")
        pause.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(pause.waitForNonExistence(timeout: 10))
        Sim.wait(app, "habits.resume")
    }
}
