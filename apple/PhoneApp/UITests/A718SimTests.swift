import XCTest

/// The app in the Simulator against the real engine on the loopback
/// (`p7_host`, CONTRACTS-7.md 16.1) and against its fixture. The scripts of
/// `tests/p7/` start the host, hand values over (`TEST_RUNNER_<NAME>`) and
/// check the host's side; each test does the phone's side. XCTest runs only
/// methods whose name starts with `test`, so the names of 16.1 carry that
/// prefix: `test_a718_simAsksWithLink` is `a718_simAsksWithLink`.
@MainActor
final class A718SimTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    // MARK: Pairing (16.1 rows 2 to 5)

    /// Row 2: the link opens the app on the screen of 5.2 step 4, which asks
    /// first; "Pair" reaches "Click Allow on your Mac.". The script opens the
    /// link (`simctl openurl`) after the mark `launched`, checks `pair list`
    /// and runs `pair allow` while the phone waits, then gives `allowed`; the
    /// phone then shows the workspaces.
    func test_a718_simAsksWithLink() {
        let name = Sim.required("HOST_NAME")
        let code = Sim.required("PAIR_CODE")
        let app = Sim.launch()
        Sim.wait(app, "screen.pairing", 30, "(a fresh install shows the first screen)")
        Sim.never(4, "a dialog of iOS showed before any pairing") { Sim.springboard.alerts.firstMatch.exists }
        Sim.shot("first-screen")
        Sim.mark("launched")
        // The link comes from the script; iOS may ask "Open in Pitwall?".
        Sim.tapAlert(["Open"], 15)
        Sim.label(app, "pairing.text", holds: "Pair with \(name) at", 30)
        Sim.label(app, "pairing.text", holds: code, 5)
        Sim.shot("link-asks")
        Sim.wait(app, "pairing.pair").tap()
        Sim.label(app, "pairing.text", holds: "Click Allow on your Mac.", 30)
        Sim.shot("click-allow")
        Sim.mark("waiting")
        Sim.waitMark("allowed")
        Sim.wait(app, "screen.workspaces", 30, "after pair allow")
        // Round two: the first pairing of this install asks for the
        // permission of notifications when the workspaces show.
        let allow = Sim.springboard.alerts.buttons["Allow"]
        if !allow.waitForExistence(timeout: 20) {
            Sim.failed(app, "permission-after-pairing")
            XCTFail("no permission dialog of notifications after the pairing")
            return
        }
        Sim.shot("permission")
        allow.tap()
        Sim.until(10, "the permission dialog stayed") { !Sim.springboard.alerts.firstMatch.exists }
        Sim.shot("workspaces-paired")
    }

    /// Row 2, last step: a new start of the paired app shows the workspaces
    /// and the workspace of the host's chat.
    func test_a718_simShowsWorkspaces() {
        let workspace = Sim.required("WORKSPACE_ID")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30, "(the phone is paired)")
        XCTAssertFalse(Sim.element(app, "screen.pairing").exists, "the pairing screen shows on a paired phone")
        Sim.wait(app, "workspace.\(Self.recordID(app, workspace)).\(workspace)", 30, "(the workspace of p7_host)")
        Sim.shot("workspaces")
    }

    /// Row 5: the app ends and starts again: the workspaces, with no pairing
    /// screen at any moment of the start. The script counts the keyed
    /// connections of the device in the log of `p7_host`.
    func test_a718_simKeyKeptAcrossLaunch() {
        let workspace = Sim.required("WORKSPACE_ID")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        Sim.mark("first-start")
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "the app did not end")
        app.launch()
        Sim.until(30, "the workspaces did not show after the start") {
            XCTAssertFalse(Sim.element(app, "screen.pairing").exists, "the pairing screen showed after a start with a key")
            return Sim.element(app, "screen.workspaces").exists
        }
        Sim.wait(app, "workspace.\(Self.recordID(app, workspace)).\(workspace)", 30)
        Sim.mark("second-start")
        Sim.waitMark("counted", 60)
    }

    /// Rows 3 and 4: the address and the code typed. `PAIR_CODE` is written
    /// as the script gives it (lower case with dashes, to test the reading
    /// rule). `PAIR_EXPECT`: `wait` ("Click Allow on your Mac.", then the
    /// script denies: row 8 with "Start over"), or `row6` for a wrong code,
    /// `PAIR_TRIES` times in a row ("Enter the code again" between them).
    func test_a718_simTypesCode() {
        let address = Sim.required("PAIR_ADDRESS")
        let code = Sim.required("PAIR_CODE")
        let expect = Sim.value("PAIR_EXPECT", "wait")
        let tries = Int(Sim.value("PAIR_TRIES", "1")) ?? 1
        let app = Sim.launch()
        Sim.wait(app, "screen.pairing", 30)
        for _ in 1...tries {
            Self.type(app, "pairing.address", address)
            Self.type(app, "pairing.code", code)
            Sim.wait(app, "pairing.pair").tap()
            if expect == "row6" {
                // Row 6 of 5.3 (the rows of a session show in `pairing.text`).
                Sim.label(app, "pairing.text", holds: "did not take this code", 30)
                Sim.wait(app, "pairing.enterTheCodeAgain").tap()
                continue
            }
            Sim.label(app, "pairing.text", holds: "Click Allow on your Mac.", 30)
            Sim.mark("waiting")
            if expect == "cancel" {
                // Cancel goes back to the first screen, with its fields.
                Sim.wait(app, "pairing.cancel").tap()
                Sim.wait(app, "pairing.code", 30, "(Cancel went back to the first screen)")
                Sim.wait(app, "pairing.scan", 5)
                Sim.shot("canceled")
            }
            if expect == "deny" {
                Sim.label(app, "pairing.text", holds: "The request was denied on your Mac.", 60)
                Sim.wait(app, "pairing.startOver", 5)
                Sim.shot("denied")
            }
        }
        Sim.mark("done")
    }

    /// 15.1: the waiting screen of 5.2 step 6 after a typed code: "Click
    /// Allow on your Mac.", the name that the Mac shows, and the minutes
    /// left until the request ends.
    func test_a718_simWaitsForAllow() {
        let address = Sim.required("PAIR_ADDRESS")
        let code = Sim.required("PAIR_CODE")
        let app = Sim.launch()
        Sim.wait(app, "screen.pairing", 30)
        let phone = (Sim.wait(app, "pairing.name").value as? String) ?? ""
        Self.type(app, "pairing.address", address)
        Self.type(app, "pairing.code", code)
        Sim.wait(app, "pairing.pair").tap()
        Sim.label(app, "pairing.text", holds: "Click Allow on your Mac.", 30)
        Sim.label(app, "pairing.detail", holds: "Your Mac shows \(phone) in the window where you chose Add a phone.", 5)
        let left = Sim.wait(app, "pairing.timeLeft", 5)
        Sim.until(10, "no minutes left on the waiting screen (\"\(left.label)\")") {
            left.label.range(of: #"^([2-9]|10) minutes left\.$"#, options: .regularExpression) != nil
        }
        Sim.wait(app, "pairing.cancel", 5)
        Sim.mark("waiting")
        Sim.waitMark("checked", 60)
    }

    // MARK: Helpers

    /// The record ID of the one paired host, read from the identifier of
    /// the row of `workspace` (`workspace.<record>.<workspace>`).
    static func recordID(_ app: XCUIApplication, _ workspace: String) -> String {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH %@", ".\(workspace)")).firstMatch
        _ = row.waitForExistence(timeout: 30)
        let parts = row.identifier.split(separator: ".")
        return parts.count == 3 ? String(parts[1]) : "none"
    }

    /// Clears the field `id` and types `text` into it.
    static func type(_ app: XCUIApplication, _ id: String, _ text: String) {
        let field = Sim.wait(app, id)
        field.tap()
        if let old = field.value as? String, !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }
}
