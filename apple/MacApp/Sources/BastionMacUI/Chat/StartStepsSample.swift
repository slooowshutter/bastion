import AppKit
import BastionKit

// Card A1201. The steps of a start on the fixture's dock window, for the
// pictures (`BastionApp --fixture --start-steps <state>`, CONTRACTS-12.md
// 8.10): the chat in front, "Tie-break rule", takes the sample state of
// `StartStepsSamples`. Sample texts only: no host, no tool, no token.

extension DockWindowController {
    /// The chat in front in the state `state` of `StartStepsSamples.names`
    /// ("collapsed" when `nil`); "expanded" opens the steps that run, as
    /// the owner's setting does. A state with "-open" after its name opens
    /// the folded line of a start that ended ("finished-open").
    public func showStartStepsSample(_ state: String?) {
        guard let chat else { return }
        let word = state ?? "collapsed"
        let opensLine = word.hasSuffix("-open")
        let name = opensLine ? String(word.dropLast("-open".count)) : word
        guard let sample = StartStepsSamples.state(name) else {
            NSLog("Bastion: no start steps sample %@: %@", word, StartStepsSamples.names.joined(separator: ", "))
            return
        }
        let chatID = Fixture.chatIDs[0]
        let samples = chat.sampleState
        chat.sampleState = { $0 == chatID ? sample : samples($0) }
        // The fixture's settings are in memory only (`SettingsDefaults`).
        chat.chatSettings.setOpensStartSteps(name == "expanded")
        guard let slot = chat.slots[chatID] else { return }
        slot.rowsAreStale = true
        chat.renderPane(slot)
        if opensLine { chat.send(ChatListAction.toggle("start-\(StartStepsSamples.startID)"), in: slot) }
    }
}
