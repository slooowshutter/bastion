import XCTest

/// The notifications of an approval in the Simulator (16.1 rows 12 and 13).
/// The banner and its buttons belong to the home screen of the simulated
/// phone (SpringBoard), which gives them no identifier of ours: they are
/// found by the body that the app posts and by the titles of 7.6.
extension A718SimTests {
    /// Row 12: a prompt from the phone, then the home screen within
    /// `PHONE_BACKGROUND_KEEP`; the first post asks for the permission (the
    /// test allows it); the notification "Bash: <command>" shows and its
    /// button `NOTIFY_ACTION` is tapped. The script reads the answer.
    func test_a718_simLocalApprovalNotification() {
        let workspace = Sim.required("WORKSPACE_ID")
        let body = Sim.required("NOTIFY_BODY")
        let action = Sim.value("NOTIFY_ACTION", "Allow")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        Self.openChat(app, "workspace.\(Self.recordID(app, workspace)).\(workspace)")
        Self.send(app, "notify me")
        Sim.wait(app, "composer.stop", 20, "(the turn runs)")
        XCUIDevice.shared.press(.home)
        Sim.mark("home")
        Self.answer(body: body, action: action, shot: "notification")
        Sim.mark("answered")
    }

    /// Row 13: on a phone just paired (the permission was asked then), the
    /// app goes to the background; past its keep the script sends a prompt
    /// from the host and delivers `approval.apns` with the live IDs (`simctl
    /// push`); the test taps the one button "Deny".
    func test_a718_simPushDeny() {
        let body = Sim.required("NOTIFY_BODY")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        // The permission was given after the pairing (round two): no local
        // notification comes before the push.
        XCUIDevice.shared.press(.home)
        Sim.mark("home")
        Self.answer(body: body, action: "Deny", shot: "push", within: 180, absent: "Allow")
        Sim.mark("answered")
    }

    /// Finds the banner whose text holds `body`, opens its buttons with a
    /// long press, checks that `absent` is not one of them, and taps `action`.
    static func answer(body: String, action: String, shot: String, within: TimeInterval = 60, absent: String? = nil) {
        let springboard = Sim.springboard
        let match = NSPredicate(format: "label CONTAINS %@", body)
        let note = springboard.descendants(matching: .any).matching(match).firstMatch
        // The first post asks for the permission of notifications: the
        // test allows it while it waits for the banner.
        let permission = springboard.alerts.buttons["Allow"]
        Sim.until(within, "no banner with \"\(body)\" (and no permission dialog)") {
            if permission.exists { permission.tap() }
            return note.exists
        }
        Sim.shot(shot)
        note.press(forDuration: 1.5)
        let button = springboard.buttons[action]
        if !button.waitForExistence(timeout: 15) {
            Sim.failed(springboard, "action-\(action)")
            XCTFail("the notification shows no button \(action)")
            return
        }
        // A push never has "Allow" (7.3): its one button is "Deny".
        if let absent, springboard.buttons[absent].exists {
            Sim.failed(springboard, "button-\(absent)")
            XCTFail("the notification shows \(absent)")
            return
        }
        Sim.shot("\(shot)-buttons")
        button.tap()
    }
}
