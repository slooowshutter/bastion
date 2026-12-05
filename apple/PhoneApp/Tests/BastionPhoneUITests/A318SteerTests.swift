import BastionKit
import Testing

@testable import BastionPhoneUI

// Tests of card A318 on the iPhone: Send steers while a turn runs and the
// chat has `steer` (CONTRACTS-3.md 18.8 rule 4). No setting.

@MainActor @Test func a318_sendSteersOnlyWhileATurnRunsInAChatThatSteers() {
    var state = ChatState()
    state.chat.capabilities = ["images", "model_list", "effort", "deny_message", "account", "limits", "steer"]
    // The states in which the stop button shows: a turn runs.
    for running in [BNSessionState.starting, .running, .compacting] {
        state.chat.state = running
        #expect(PhoneModel.steers(state), "\(running)")
    }
    // No turn runs: the prompt starts a turn, or waits as before.
    for other in [BNSessionState.idle, .requiresAction, .limitWait, .exited, .unspecified] {
        state.chat.state = other
        #expect(!PhoneModel.steers(state), "\(other)")
    }
    // A chat without `steer` (ACP), or of a host that sends no capabilities, never steers.
    state.chat.state = .running
    state.chat.capabilities = ["model_list", "effort"]
    #expect(!PhoneModel.steers(state))
    state.chat.capabilities = []
    #expect(!PhoneModel.steers(state))
}

/// While a chat that can steer runs, Send shows once the box holds text and
/// Stop shows while it is empty; a chat that cannot steer keeps Stop and no
/// Send, as before (A722).
@MainActor @Test func a318_sendShowsWhileTheAgentWorksWhenTheChatCanSteer() {
    var running = ChatValues.sample
    running.running = true
    running.steers = true
    #expect(ChatScreen.canSend("also do this", values: running))
    #expect(!ChatScreen.showsStop("also do this", values: running))
    #expect(ChatScreen.showsStop("", values: running), "an empty box keeps Stop")
    #expect(ChatScreen.showsStop("  ", values: running))
    #expect(!ChatScreen.canSend("  ", values: running))

    running.steers = false
    #expect(!ChatScreen.canSend("also do this", values: running))
    #expect(ChatScreen.showsStop("also do this", values: running))

    var idle = ChatValues.sample
    idle.steers = true
    #expect(ChatScreen.canSend("hello", values: idle))
    #expect(!ChatScreen.showsStop("hello", values: idle))
    idle.catchingUp = true
    #expect(!ChatScreen.canSend("hello", values: idle), "a chat that catches up takes nothing")
}
