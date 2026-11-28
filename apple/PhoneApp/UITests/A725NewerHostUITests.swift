import XCTest

/// Card A725 in the Simulator: the fixture as a host newer than this app
/// (`--fixture --newer-host`, CONTRACTS-7.md 2.6). The banner shows on the
/// workspaces and at the top of the chat, the approval with an option that
/// this build does not know says so, and the close button takes the banner
/// away. With `TEST_RUNNER_A725_SHOTS=<folder>`, it saves a picture of each
/// screen there.
final class A725NewerHostUITests: XCTestCase {
    private let text = "Bastion on Home Mac is newer than this app. Update this phone to see everything."

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["A725_SHOTS"] else { return }
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    @MainActor func test_a725_simNewerHostBannerAndApprovalLine() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture", "--newer-host"]
        app.launch()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 20))

        let banner = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'newer-host.' AND identifier ENDSWITH '.text'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertEqual(banner.label, text)
        try shot("phone-workspaces")

        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workspace.'")).firstMatch
        row.tap()
        XCTAssertTrue(element(app, "screen.chat").waitForExistence(timeout: 5))
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "the banner at the top of the chat")
        let line = element(app, "approval.answerOnMac")
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.label, "This request needs a newer Bastion. Answer it on the Mac, or update this phone.")
        XCTAssertFalse(element(app, "approval.allow").exists, "no button for a request this build cannot answer")
        // The card is the last block: the picture shows it with the banner.
        app.swipeUp()
        XCTAssertTrue(line.isHittable)
        try shot("phone-chat")

        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'newer-host.' AND identifier ENDSWITH '.close'")).firstMatch.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
        element(app, "back").firstMatch.tap()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 5))
        XCTAssertFalse(banner.exists, "closed for this build and host")
        try shot("phone-closed")
    }
}
