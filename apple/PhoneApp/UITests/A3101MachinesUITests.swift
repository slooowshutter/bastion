import XCTest

/// Card A3101 in the Simulator: the fixture with a second Mac that never
/// answers (`--fixture --away-mac`). The list says "Can't reach Work Mac",
/// the host pill opens the machines sheet with both Macs and this iPhone,
/// "Try again" in the sheet dials again, and "Done" closes it. With
/// `TEST_RUNNER_A3101_SHOTS=<folder>`, it saves a picture of each step there.
final class A3101MachinesUITests: XCTestCase {
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["A3101_SHOTS"] else { return }
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    @MainActor func test_a3101_simPillOpensTheMachines() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture", "--away-mac"]
        app.launch()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 20))
        let away = element(app, "host-row.fixture-away.text")
        XCTAssertTrue(away.waitForExistence(timeout: 20), "the list says the Work Mac cannot be reached")
        XCTAssertEqual(away.label, "Can't reach Work Mac. Check that Work Mac is awake and on Tailscale.")
        let pill = element(app, "workspaces.hostPill")
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertEqual(pill.label, "Host Home Mac, connected, and 1 more machine")
        try shot("1-workspaces")

        pill.tap()
        let sheet = element(app, "sheet.machines")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let home = element(app, "machines.row.fixture")
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        XCTAssertTrue(home.label.hasPrefix("Home Mac, Connected, 127.0.0.1"), home.label)
        let work = element(app, "machines.row.fixture-away")
        XCTAssertEqual(work.label, "Work Mac, Not connected, 100.101.102.103")
        XCTAssertTrue(element(app, "machines.thisPhone").exists)
        try shot("2-machines")

        // The sheet's own "Try again": the Mac dials again and still does not answer.
        sheet.descendants(matching: .any).matching(identifier: "host-row.fixture-away.tryAgain").firstMatch.tap()
        let back = NSPredicate(format: "label == %@", "Work Mac, Not connected, 100.101.102.103")
        expectation(for: back, evaluatedWith: work)
        waitForExpectations(timeout: 20)

        element(app, "machines.done").tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pill.isHittable)
    }

    /// One Mac, connected: the pill has no "+1" and the sheet opens at half height.
    @MainActor func test_a3101_simOneMacOpensHalfSheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture"]
        app.launch()
        let pill = element(app, "workspaces.hostPill")
        XCTAssertTrue(pill.waitForExistence(timeout: 20))
        let connected = NSPredicate(format: "label == %@", "Host Home Mac, connected")
        expectation(for: connected, evaluatedWith: pill)
        waitForExpectations(timeout: 20)
        pill.tap()
        XCTAssertTrue(element(app, "machines.row.fixture").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "machines.thisPhone").isHittable, "the whole list fits the half sheet")
        try shot("3-one-mac")
    }
}
