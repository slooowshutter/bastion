import XCTest

/// The Ship sheet in fixture mode (CONTRACTS-6.md 5.2, 5.3, 5.7): Merge of Ready to ship opens it with its checks, its
/// words and its thread, and merges after the confirmation; the Chats sheet of a chat opens it on a branch with no PR,
/// and Create pull request makes one. The mic of the chat's composer shows beside it.
/// `xcodebuild test ... -only-testing:BastionPhoneUITests/ShipSimTests`; with `TEST_RUNNER_SHOTS=<folder>` it leaves a
/// picture of each step there.
@MainActor
final class ShipSimTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// The app on the Dashboard: it opens in the last chat when an earlier run left one.
    private func dashboard(_ app: XCUIApplication) {
        let home = Sim.element(app, "screen.home")
        Sim.until(30, "the app shows the Dashboard or the last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        guard !home.exists else { return }
        Sim.element(app, "chat.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "screen.home", 10)
    }

    /// The dialog's "Squash and merge", not the sheet's button of the same words behind it.
    private func confirmation(_ app: XCUIApplication) -> XCUIElement {
        let byID = Sim.element(app, "ship.merge.confirm")
        if byID.waitForExistence(timeout: 5) { return byID }
        let inSheet = app.sheets.buttons["Squash and merge"].firstMatch
        XCTAssertTrue(inSheet.waitForExistence(timeout: 2), "the confirmation shows its button")
        return inSheet
    }

    func test_ship_simMergeFromReadyToShip() {
        let app = Sim.launch(["--fixture"])
        dashboard(app)
        let merge = Sim.wait(app, "home.ship.fixture/ws-glossary", 20, "(Merge of the glossary in Ready to ship)")
        XCTAssertEqual(merge.label, "Merge, Police Nationale glossary")
        merge.tap()

        Sim.wait(app, "sheet.ship", 10)
        Sim.until(10, "the sheet names the PR") { Sim.element(app, "ship.title").label == "Pull request #205" }
        Sim.wait(app, "ship.prTitle", 10, "(the words of read_pull_request)")
        XCTAssertTrue(Sim.element(app, "ship.prTitle").label.hasPrefix("Police Nationale glossary"))
        // Passing checks start collapsed (GitHub iOS pattern); a tap expands all 3 checks.
        let checksToggle = Sim.wait(app, "ship.checks.toggle", 10)
        XCTAssertTrue(checksToggle.label.contains("All 3 passed"))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "ship.check").count, 0, "passing checks start collapsed")
        XCTAssertTrue(Sim.element(app, "ship.review").label.contains("Approved"))
        Sim.shot("ship-ready")

        checksToggle.tap()
        Sim.until(5, "the three checks expand") { app.descendants(matching: .any).matching(identifier: "ship.check").count == 3 }
        checksToggle.tap()
        Sim.until(5, "the three checks collapse again") { app.descendants(matching: .any).matching(identifier: "ship.check").count == 0 }

        // Merge options sheet: pick Rebase, then back to Squash.
        Sim.wait(app, "ship.method.options", 10).tap()
        Sim.wait(app, "sheet.ship.methods", 10)
        Sim.shot("ship-methods")
        Sim.wait(app, "ship.method.rebase", 5).tap()
        Sim.until(5, "the button says Rebase and merge") { Sim.element(app, "ship.merge").label.contains("Rebase and merge") }
        Sim.wait(app, "ship.method.options", 5).tap()
        Sim.wait(app, "ship.method.squash", 5).tap()
        Sim.until(5, "the button says Squash and merge") { Sim.element(app, "ship.merge").label.contains("Squash and merge") }

        // A tap asks first; Cancel merges nothing.
        Sim.element(app, "ship.merge").tap()
        XCTAssertTrue(app.staticTexts["Squash and merge pull request #205 into main?"].waitForExistence(timeout: 5), "the question names the PR")
        Sim.shot("ship-confirm")
        // iOS 26 shows it as a popover with no Cancel: a tap beside it closes it, and nothing is merged.
        if app.buttons["Cancel"].firstMatch.exists {
            app.buttons["Cancel"].firstMatch.tap()
        } else {
            Sim.element(app, "ship.title").tap()
        }
        Sim.until(5, "the question goes") { !app.staticTexts["Squash and merge pull request #205 into main?"].exists }
        XCTAssertFalse(Sim.element(app, "ship.merged").exists)

        Sim.element(app, "ship.merge").tap()
        confirmation(app).tap()
        Sim.wait(app, "ship.merged", 15, "(the merge and the git: stream)")
        Sim.until(5, "the chip says Merged") { Sim.element(app, "ship.state").label.contains("Merged") }
        Sim.shot("ship-merged")
    }

    func test_ship_simCreateFromTheChatsSheet() {
        let app = Sim.launch(["--fixture"])
        dashboard(app)
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "screen.chat", 10)
        // Part 28: the mic of the composer, beside Send.
        let mic = Sim.wait(app, "composer.dictate", 10)
        XCTAssertTrue(mic.isHittable, "the mic shows in the composer")
        XCTAssertEqual(mic.label, "Dictate")

        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "sheet.chats", 10)
        let row = Sim.wait(app, "chats.ship", 10)
        Sim.until(10, "the row says the branch has commits and no PR") { row.label.contains("no pull request yet") }
        Sim.shot("ship-chats")
        row.tap()

        Sim.wait(app, "sheet.ship", 10)
        XCTAssertTrue(Sim.wait(app, "ship.uncommitted", 10).label.contains("4 files"))
        Sim.wait(app, "ship.create", 10).tap()
        Sim.wait(app, "ship.form.create", 5)
        let title = Sim.element(app, "ship.form.title")
        XCTAssertFalse((title.value as? String ?? "").isEmpty, "the title of the newest chat")
        XCTAssertTrue(Sim.element(app, "ship.form.uncommitted").label.contains("4 files are not committed"))
        Sim.shot("ship-form")
        Sim.element(app, "ship.form.create").tap()

        Sim.until(15, "the new PR shows") { Sim.element(app, "ship.title").label == "Pull request #221" }
        Sim.until(5, "the chip says Open") { Sim.element(app, "ship.state").label.contains("Open") }
        Sim.shot("ship-created")
    }
}
