import XCTest

/// The chat and the workspaces against `p7_host` (16.1 rows 7 and 8): the
/// phone opens the chat, sends "hello", the stand-in asks for a `Bash`
/// approval, the workspace shows "Needs you", "Allow once" answers it; then
/// a second prompt is stopped with the stop button. The script reads the
/// host's side with `pitwall chat read`.
extension A718SimTests {
    func test_a718_simChat() {
        let workspace = Sim.required("WORKSPACE_ID")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        let rowID = "workspace.\(Self.recordID(app, workspace)).\(workspace)"
        Self.openChat(app, rowID)

        Self.send(app, "hello")
        // While the turn runs: the stop button, and "Working" on the list.
        Sim.wait(app, "composer.stop", 20, "(the turn runs)")
        Sim.wait(app, "back").tap()
        Sim.label(app, rowID, holds: "Working", 20)
        Sim.shot("workspaces-working")
        // The approval waits: "Needs you" on the list.
        Sim.label(app, rowID, holds: "Needs you", 60)
        Sim.shot("workspaces-needs-you")
        Self.openChat(app, rowID)
        Sim.wait(app, "approval.allow", 30, "(the approval card of the Bash call)")
        Sim.shot("chat-approval")
        Sim.mark("approval-shown")
        Sim.element(app, "approval.allow").tap()
        Sim.until(30, "the approval card stayed after Allow once") {
            !Sim.element(app, "approval.allow").exists
        }
        // The turn ends.
        Sim.until(60, "the turn did not end after Allow once") { !Sim.element(app, "composer.stop").exists }
        Sim.mark("allowed")

        // The stop button stops a turn before its approval comes.
        Self.send(app, "stop this one")
        Sim.wait(app, "composer.stop", 20, "(the second turn runs)").tap()
        Sim.until(30, "the turn did not stop") { !Sim.element(app, "composer.stop").exists }
        Sim.mark("stopped")
        // The stand-in of p7_host replays a recording with no interrupt, so
        // its approval still comes: "Deny" leaves the chat idle for the next test.
        if Sim.element(app, "approval.deny").waitForExistence(timeout: 30) {
            Sim.element(app, "approval.deny").tap()
            Sim.until(30, "the approval card stayed after Deny") { !Sim.element(app, "approval.deny").exists }
        }
        Sim.waitMark("checked", 60)
    }

    /// Taps the row of the workspace and waits for its chat.
    static func openChat(_ app: XCUIApplication, _ rowID: String) {
        Sim.wait(app, rowID, 30).tap()
        Sim.wait(app, "screen.chat", 20)
        Sim.wait(app, "composer.text", 20, "(the chat of the host is shown)")
    }

    /// Types `text` in the composer and sends it.
    static func send(_ app: XCUIApplication, _ text: String) {
        let field = Sim.wait(app, "composer.text")
        field.tap()
        field.typeText(text)
        let send = Sim.wait(app, "composer.send")
        Sim.until(20, "Send stayed off (the chat may still catch up)") { send.isEnabled }
        send.tap()
    }
}
