import XCTest

/// Card A2803 (CONTRACTS-28.md 4.1 and 4.2) in fixture mode: the mic of the
/// composer of a chat, its row while it asks for the microphone, and the
/// line under the text when the owner refuses it. The microphone is refused
/// on purpose, so that the sound of the Mac is never touched. No script is
/// needed: `xcodebuild test ... -only-testing:
/// BastionPhoneUITests/A2803DictationSimTests`. With
/// `TEST_RUNNER_SHOTS=<folder>` it leaves a picture of each step there.
@MainActor
final class A2803DictationSimTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    func test_a2803_simTheMicOfAChat() {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture"]
        // iOS asks again: the question shows, and the test refuses.
        app.resetAuthorizationStatus(for: .microphone)
        app.launch()
        Sim.wait(app, "screen.workspaces", 30)
        A718SimTests.openChat(app, "workspace.fixture.ws-tie")
        let mic = Sim.wait(app, "composer.dictate", 20)
        Sim.until(20, "the mic stayed off (the chat may still catch up)") { mic.isEnabled }
        Sim.shot("a2803-mic")

        // The tap: the row of the dictation while iOS asks.
        mic.tap()
        Sim.wait(app, "composer.dictateCancel", 10, "(the row of the dictation)")
        Sim.wait(app, "composer.dictateDone", 5)
        Sim.shot("a2803-asking")
        XCTAssertTrue(Sim.tapAlert(["Don’t Allow", "Don't Allow"], 20), "iOS did not ask for the microphone")

        // Refused: the line under the text, and the mic back in its row.
        let line = Sim.wait(app, "composer.dictateError", 20, "(the line of the refused microphone)")
        XCTAssertEqual(line.label, "Bastion needs the microphone. Turn it on in Settings, Privacy, Microphone.")
        Sim.wait(app, "composer.dictate", 10)
        XCTAssertFalse(Sim.element(app, "composer.dictateDone").exists)
        Sim.shot("a2803-refused")

        // An edit takes the line away.
        let field = Sim.wait(app, "composer.text")
        field.tap()
        field.typeText("Keep head to head")
        Sim.until(10, "the line stayed after an edit") { !Sim.element(app, "composer.dictateError").exists }
    }
}
