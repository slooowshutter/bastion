import XCTest

/// The life of a paired phone against `p7_host` (16.1 rows 7, 11 and the
/// rows of a paired host of 5.3): older events, a host that goes and comes
/// back, the background and back. The script changes the host's side.
extension A718SimTests {
    /// Older events load: the chat holds more turns than a reset sends
    /// (`SESSION_REPLAY_TURNS`); at the top of the list the earlier ones
    /// load, down to the first prompt `OLDEST`.
    func test_a718_simOlderEvents() {
        let workspace = Sim.required("WORKSPACE_ID")
        let oldest = Sim.required("OLDEST")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        Self.openChat(app, "workspace.\(Self.recordID(app, workspace)).\(workspace)")
        // The owner's message (its label starts with "You"; the tab shows the
        // same words as the title of the chat).
        let first = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'You' AND label ENDSWITH %@", oldest)
        ).firstMatch
        XCTAssertFalse(first.exists, "the first prompt is there before older events load")
        // Up to the top. The host's reset holds the last SESSION_REPLAY_TURNS
        // turns only (engine/work/src/chats/read.rs), and the script made two
        // more, so the first prompt can only come through `read_events`,
        // which the row "Earlier messages" asks for when it comes into view.
        Sim.until(180, "the first prompt \(oldest) never loaded") {
            if first.exists { return true }
            app.swipeDown(velocity: .fast)
            return first.exists
        }
        Sim.shot("chat-older")
    }

    /// The host goes (the script stops `p7_host`): the row of the host shows
    /// over the last state with "Try again", which keeps it while the host is
    /// away; the host comes back on the same port and the workspaces return.
    func test_a718_simHostRow() {
        let workspace = Sim.required("WORKSPACE_ID")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        let record = Self.recordID(app, workspace)
        Sim.mark("ready")
        Sim.waitMark("stopped", 60)
        Sim.wait(app, "host-row.\(record)", 60, "(the row of a host that cannot be reached)")
        Sim.label(app, "host-row.\(record).text", holds: "Can't reach", 10)
        Sim.shot("host-row")
        // "Try again" while the host is still away: the row stays.
        Sim.wait(app, "host-row.\(record).tryAgain", 10).tap()
        Sim.wait(app, "host-row.\(record)", 30, "(after Try again with the host away)")
        Sim.mark("row")
        Sim.waitMark("started", 120)
        // The host is back: the phone, which keeps dialing (CONTRACTS.md
        // 4.4), connects again, and the row goes.
        Sim.until(60, "the row of the host stayed after the host came back") { !Sim.element(app, "host-row.\(record)").exists }
        Sim.wait(app, "workspace.\(record).\(workspace)", 30, "(the workspaces came back)")
    }

    /// Row 11: the app goes to the background past `PHONE_BACKGROUND_KEEP`
    /// (the script sees the connection close), the host changes (a prompt
    /// `PROMPT` sent from the host), and the app comes back: "Catching up…"
    /// shows, then the current state, with that prompt in the chat.
    func test_a718_simBackgroundAndBack() {
        let workspace = Sim.required("WORKSPACE_ID")
        let prompt = Sim.required("PROMPT")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        Self.openChat(app, "workspace.\(Self.recordID(app, workspace)).\(workspace)")
        Sim.until(30, "the chat still catches up") { !Sim.element(app, "catching-up").exists }
        XCUIDevice.shared.press(.home)
        Sim.mark("home")
        Sim.waitMark("changed", 120)
        app.activate()
        var sawCatchingUp = false
        let sent = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'You' AND label ENDSWITH %@", prompt)
        ).firstMatch
        Sim.until(60, "the chat did not come back to the current state (\(prompt))") {
            if Sim.element(app, "catching-up").exists { sawCatchingUp = true }
            return sawCatchingUp && sent.exists && !Sim.element(app, "catching-up").exists
        }
        XCTAssertTrue(sawCatchingUp, "no \"Catching up…\" on the way back")
        Sim.shot("back-current")
        Sim.mark("back")
    }
}
