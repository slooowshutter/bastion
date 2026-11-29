import XCTest

/// Card A1713 (CONTRACTS-17.md 11) in the Simulator, on the fixture with the
/// progress of its workspaces and a workspace whose setup failed
/// (`--fixture --setup-failed`):
///
/// - the list shows the stage chip of each row, and the `next` line of a
///   workspace whose agent does not work, while a working one keeps "Working";
/// - the tab "Needs you" has a red count of the agents stopped on the owner;
/// - the tab lists the chat that asks, the OPEN test items and the failed
///   setup; a test link opens in Safari; "Works", "Does not work" with a note
///   and "Later" each take their item away;
/// - the failed setup opens its workspace, the chat that asks opens over the
///   tab, and once its approval is answered the count goes.
///
/// With `TEST_RUNNER_A1713_SHOTS=<folder>`, it saves a picture of each step there.
final class A1713NeedsYouUITests: XCTestCase {
    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func shot(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["A1713_SHOTS"] else { return }
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    /// Waits until the label of `element` satisfies `holds`.
    @MainActor private func waitLabel(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 20, _ holds: @escaping (String) -> Bool) {
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { element.exists && holds(element.label) } }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        if XCTWaiter().wait(for: [expectation], timeout: timeout) != .completed {
            XCTFail("\(what) (label: \"\(element.exists ? element.label : "none")\")")
        }
    }

    /// Swipes the list up until `element` can be tapped.
    @MainActor private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
    }

    private let tie = "needsYou.ask.fixture.tab-rule"
    private let charts = "needsYou.test.fixture.ws-admin.charts"
    private let light = "needsYou.test.fixture.ws-admin.light"
    private let laps = "needsYou.test.fixture.ws-f1.laps"
    private let setup = "needsYou.setup.fixture.ws-checkout"

    @MainActor func test_a1713_simStageAndNeedsYou() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture", "--setup-failed"]
        app.launch()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 30))

        // The list: the chip after the name, and the next line when the agent does not work.
        let admin = element(app, "workspace.fixture.ws-admin")
        waitLabel(admin, "the row of Admin charts has no stage or no next line") {
            $0.contains("In review") && $0.contains("next: you test the three admin charts")
        }
        let images = element(app, "workspace.fixture.ws-images")
        waitLabel(images, "the row of Group image sizes is not Ready for PR, idle") {
            $0.contains("Ready for PR, idle") && $0.contains("next: open the PR")
        }
        let ide = element(app, "workspace.fixture.ws-ide")
        waitLabel(ide, "a working agent lost its line") { $0.contains("Building") && $0.contains("Working") && !$0.contains("next:") }
        waitLabel(element(app, "workspace.fixture.ws-glossary"), "Ready to merge is missing") { $0.contains("Ready to merge") }
        waitLabel(element(app, "workspace.fixture.ws-checkout"), "the failed setup is not in the list") { $0.contains("pnpm install exited with code 1") }

        // The tab and its red count: the one chat that asks.
        let tab = element(app, "tab.needsYou")
        waitLabel(tab, "the tab has no count of 1") { $0 == "Needs you, 1 agent stopped" }
        try shot("1-workspaces")

        tab.tap()
        XCTAssertTrue(element(app, "screen.needsYou").waitForExistence(timeout: 10))
        waitLabel(element(app, "needsYou.summary"), "the summary is wrong") { $0 == "1 agent is stopped on you · 4 more things can wait" }
        // "1 approval waits", or "Approve or deny: <tool>" once the phone read the approval.
        waitLabel(element(app, tie), "the chat that asks is not listed") { $0.hasPrefix("Standings tie-break, ") && $0.contains(", Tie-break rule, ") }
        for id in [laps, charts, light] {
            XCTAssertTrue(element(app, id).waitForExistence(timeout: 5), "no test item \(id)")
        }
        XCTAssertFalse(element(app, "needsYou.test.fixture.ws-f1.pit").exists, "an item set aside for later shows")
        XCTAssertFalse(element(app, "needsYou.test.fixture.ws-glossary.search").exists, "an item that works shows")
        waitLabel(element(app, setup), "the failed setup is not listed") { $0.hasPrefix("The setup of Stripe checkout failed, Starting setup: pnpm install") }
        try shot("2-needs-you")
        scrollTo(element(app, setup), in: app)
        try shot("3-needs-you-end")
        app.swipeDown()
        app.swipeDown()

        // "Works": the item leaves.
        let works = element(app, charts + ".works")
        scrollTo(works, in: app)
        works.tap()
        XCTAssertTrue(element(app, charts).waitForNonExistence(timeout: 20), "the item stayed after Works")

        // "Does not work": a note, then Send; the item leaves.
        let doesNot = element(app, light + ".doesNotWork")
        scrollTo(doesNot, in: app)
        doesNot.tap()
        let sheet = element(app, "sheet.needsYouNote")
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let send = element(app, "needsYou.note.send")
        XCTAssertFalse(send.isEnabled, "Send takes an empty note")
        let field = element(app, "needsYou.note.field")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("The labels of the second chart are white on white.")
        try shot("4-does-not-work")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, light).waitForNonExistence(timeout: 20), "the item stayed after Does not work")

        // "Later": the item leaves.
        let later = element(app, laps + ".later")
        scrollTo(later, in: app)
        later.tap()
        XCTAssertTrue(element(app, laps).waitForNonExistence(timeout: 20), "the item stayed after Later")
        waitLabel(element(app, "needsYou.summary"), "the summary did not count the answers") { $0 == "1 agent is stopped on you · 1 more thing can wait" }
        try shot("5-answered")

        // The failed setup opens its workspace, and back comes to the tab.
        element(app, setup).tap()
        XCTAssertTrue(element(app, "screen.start").waitForExistence(timeout: 10), "the failed setup did not open its workspace")
        element(app, "back").tap()
        XCTAssertTrue(element(app, "screen.needsYou").waitForExistence(timeout: 10))

        // The chat that asks opens over the tab; its answer takes the count away.
        element(app, tie).tap()
        XCTAssertTrue(element(app, "screen.chat").waitForExistence(timeout: 10))
        let allow = element(app, "approval.allow")
        XCTAssertTrue(allow.waitForExistence(timeout: 20), "the chat that asks shows no approval")
        if !allow.isHittable { app.swipeUp() }
        allow.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 20), "the approval stayed after Allow once")
        element(app, "back").tap()
        XCTAssertTrue(element(app, "screen.needsYou").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, tie).waitForNonExistence(timeout: 20), "the chat stays listed once answered")
        waitLabel(tab, "the count stayed after the answer") { $0 == "Needs you" }
        waitLabel(element(app, "needsYou.summary"), "the summary still counts the chat") { $0 == "No agent is stopped on you · 1 thing can wait" }
        try shot("6-nothing-stopped")

        // The other tabs are as they were.
        element(app, "tab.workspaces").tap()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "workspace.fixture.ws-admin").exists)
    }

    /// A link of the Mac's own dev server opens in Safari, over the Mac's
    /// address; a bare path of the dev server has no button, and says to
    /// open it on the Mac.
    @MainActor func test_a1713_simLinkOpensInSafari() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture"]
        app.launch()
        XCTAssertTrue(element(app, "screen.workspaces").waitForExistence(timeout: 30))
        element(app, "tab.needsYou").tap()
        XCTAssertTrue(element(app, "screen.needsYou").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, charts).waitForExistence(timeout: 20))
        XCTAssertFalse(element(app, charts + ".open").exists, "a path of the dev server opens")
        let open = element(app, light + ".open")
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(open.label.contains("/admin/charts?theme=light, localhost:3000 on Home Mac"), open.label)
        scrollTo(open, in: app)
        open.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 60), "Safari did not open the link")
        try shot("7-safari")
        app.activate()
        XCTAssertTrue(element(app, "screen.needsYou").waitForExistence(timeout: 20))
        XCTAssertTrue(element(app, light).exists, "opening the link answered the item")
    }
}
