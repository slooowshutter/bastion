import XCTest

@MainActor
final class A4432HabitStarterTests: XCTestCase {
    func test_a4432_weeklyStarterEditsTheDraftOnlyAndWaitsForReview() throws {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-habits", "-phone.opensOnHome", "YES"])
        Sim.wait(app, "home.habits").tap()
        let newHabit = Sim.wait(app, "habits.new")
        Sim.until(15, "The project list is ready") { newHabit.isEnabled }
        newHabit.tap()
        Sim.wait(app, "habits.next").tap()
        Sim.wait(app, "habits.name")
        XCTAssertFalse(Sim.wait(app, "habits.next").isEnabled)
        Sim.wait(app, "habits.back").tap()

        let starter = Sim.wait(app, "habits.weekly")
        XCTAssertTrue(starter.label.contains("Weekly activity"))
        starter.tap()
        let name = Sim.wait(app, "habits.name")
        XCTAssertEqual(name.value as? String, "Weekly activity")
        XCTAssertTrue(Sim.wait(app, "habits.next").isEnabled)
        Sim.until(15, "Name takes the keyboard after selecting a starter") { app.keyboards.firstMatch.exists }
        app.typeText(" 2026")
        let edited = try XCTUnwrap(name.value as? String)
        XCTAssertTrue(edited.contains("2026"))
        Sim.wait(app, "habits.back").tap()
        Sim.wait(app, "habits.weekly").tap()
        XCTAssertEqual(Sim.wait(app, "habits.name").value as? String, edited)
        XCTAssertTrue(Sim.wait(app, "habits.project").label.contains("bastion"))
        Sim.wait(app, "habits.next").tap()
        Sim.until(10, "Rules are visible") { !name.exists }
        Sim.wait(app, "habits.next").tap()
        XCTAssertTrue(Sim.wait(app, "habits.create").isEnabled)
        XCTAssertTrue(app.staticTexts[edited].firstMatch.exists)
        Sim.shot("weekly-activity-review")
        Sim.wait(app, "habits.cancel").tap()
        Sim.until(15, "The board returns without saving the draft") { newHabit.isHittable }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'habits.row.'")).firstMatch.exists)
    }
}
