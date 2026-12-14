import XCTest

@MainActor
final class A3887RailWaitTests: XCTestCase {
    private let draft = "Keep the original draft"

    private func ready(later: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-move"] + (later ? ["--fixture-rail-wait"] : []))
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.wait(app, "rail.title")
        Sim.wait(app, "rail.needs").tap()
        Sim.wait(app, "rail.needs.panel")
        return app
    }

    private func confirm(_ app: XCUIApplication) {
        let option = Sim.wait(app, "needsYou.limit.continue")
        for _ in 0..<4 where !option.isHittable { app.swipeUp() }
        XCTAssertTrue(option.label.contains("Claude account b"))
        option.tap()
        let button = app.alerts.buttons["Go on with account Claude account b"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        for text in ["Review the export", "Standings review", "Home Mac", "Claude account c", "retry", "default account"] {
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists, text)
        }
        button.tap()
        let card = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "rail.waiting.", "Review the export")).firstMatch
        Sim.until(20, "Selected wait leaves the list") {
            !Sim.element(app, "usage.wait.context").exists && !card.exists && Sim.element(app, "rail.back").isHittable
        }
        Sim.wait(app, "rail.back").tap()
        Sim.wait(app, "rail.home")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        Sim.until(15, "Original draft and pending approval") {
            let field = Sim.element(app, "composer.text")
            return field.isHittable && field.value as? String == self.draft && Sim.element(app, "approval.allow").isHittable
        }
    }

    func test_a3887_laterWaitHasAnExplicitPickerAndPreservesEarlierApprovals() {
        let app = ready(later: true)
        let choose = Sim.wait(app, "rail.wait.choose")
        XCTAssertFalse(Sim.element(app, "needsYou.limit.continue").exists)
        XCTAssertTrue(choose.label.contains("Review the export"))
        for _ in 0..<4 where !choose.isHittable { app.swipeUp() }
        Sim.shot("rail-wait-choice")
        choose.tap()
        Sim.wait(app, "usage.wait.context")
        Sim.wait(app, "needsYou.limit.continue")
        Sim.wait(app, "rail.wait.back").tap()
        Sim.until(15, "The same wait remains") { choose.isHittable && !Sim.element(app, "usage.wait.context").exists }
        choose.tap()
        confirm(app)
    }

    func test_a3887_firstWaitKeepsItsInlineActionAndConsent() {
        let app = ready(later: false)
        Sim.wait(app, "needsYou.limit.open")
        XCTAssertFalse(Sim.element(app, "rail.wait.choose").exists)
        confirm(app)
    }
}
