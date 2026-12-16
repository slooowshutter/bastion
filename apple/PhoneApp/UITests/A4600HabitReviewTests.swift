import XCTest

@MainActor
final class A4600HabitReviewTests: XCTestCase {
    func test_a4600_editFromReviewAndSaveOnlyAfterExplicitCreate() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-habits", "-phone.opensOnHome", "YES"])
        Sim.wait(app, "home.habits").tap()
        let newHabit = Sim.wait(app, "habits.new")
        Sim.until(15, "The project list is ready") { newHabit.isEnabled }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'habits.row.'"))

        newHabit.tap()
        Sim.wait(app, "habits.next").tap()
        Sim.wait(app, "habits.name.issue")
        XCTAssertFalse(Sim.wait(app, "habits.next").isEnabled)
        let name = Sim.wait(app, "habits.name")
        name.tap()
        name.typeText("Team report")
        let note = Sim.wait(app, "habits.note")
        note.tap()
        note.typeText("Check the counts")
        Sim.wait(app, "habits.next").tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        Sim.wait(app, "habits.next").tap()
        let edit = Sim.wait(app, "habits.review.edit.habit")
        let destination = Sim.wait(app, "habits.review.destination")
        XCTAssertTrue(destination.label.contains("Home Mac") && destination.label.contains("bastion"))
        XCTAssertTrue(app.staticTexts["Check the counts"].firstMatch.exists)

        edit.tap()
        XCTAssertEqual(Sim.wait(app, "habits.name").value as? String, "Team report")
        XCTAssertEqual(Sim.wait(app, "habits.note").value as? String, "Check the counts")
        XCTAssertTrue(Sim.wait(app, "habits.project").label.contains("bastion"))
        name.tap()
        name.typeText(" 2026")
        let edited = name.value as? String ?? ""
        XCTAssertTrue(edited.contains("2026"))
        Sim.wait(app, "habits.next").tap()
        Sim.wait(app, "habits.create")
        XCTAssertTrue(app.staticTexts[edited].firstMatch.exists)
        for section in ["produces", "clock"] {
            Sim.wait(app, "habits.review.edit." + section).tap()
            XCTAssertTrue(app.staticTexts["What it does and when"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(Sim.element(app, "habits.create").exists)
            Sim.wait(app, "habits.next").tap()
            Sim.wait(app, "habits.create")
            XCTAssertTrue(app.staticTexts[edited].firstMatch.exists)
            XCTAssertTrue(app.staticTexts["Check the counts"].firstMatch.exists)
        }
        Sim.wait(app, "habits.cancel").tap()
        Sim.until(15, "Board returns without a new report") { newHabit.isHittable }
        XCTAssertEqual(rows.count, 0)

        newHabit.tap()
        Sim.wait(app, "habits.weekly").tap()
        Sim.wait(app, "habits.name")
        Sim.wait(app, "habits.next").tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        Sim.wait(app, "habits.next").tap()
        Sim.wait(app, "habits.create").tap()
        Sim.wait(app, "habits.pause")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("Weekly activity"))
    }
}
