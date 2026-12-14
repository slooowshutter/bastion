import Foundation
import Observation

/// Only a save made on this screen may announce itself. A background retry
/// or an older answer never describes a newer draft.
@MainActor @Observable
final class PhoneIdeaNotices {
    struct Notice: Identifiable {
        let id = UUID()
        let text: String
        let owner: Int
        let succeeded: Bool

        var symbol: String { succeeded ? "checkmark.circle" : "exclamationmark.triangle" }
    }

    private var current: Notice?
    @ObservationIgnored private var waiting: (idea: PhoneIdea, owner: Int)?
    var active = false {
        didSet { if !active { clear() } }
    }

    func clear() {
        current = nil
        waiting = nil
    }

    func visible(owner: Int, undo: PhoneArchiveUndo) -> Notice? {
        guard active, current?.owner == owner, undo.offer == nil, undo.confirmation == nil,
              undo.restoring == nil, undo.failure == nil else { return nil }
        return current
    }

    func linkCopied(_ copied: Bool, owner: Int) {
        guard active else { return }
        current = Notice(text: copied ? "Copied a link to this idea" : "Couldn’t copy the idea link", owner: owner, succeeded: copied)
    }

    func deleted(_ id: String, owner: Int) {
        guard active else { return }
        if waiting?.owner == owner && waiting?.idea.ideaID == id { waiting = nil }
        current = Notice(text: "Idea deleted", owner: owner, succeeded: true)
    }

    func expire(_ id: UUID) {
        if current?.id == id { current = nil }
    }

    func expectSave(_ idea: PhoneIdea, owner: Int) {
        guard active else { return }
        waiting = (idea, owner)
    }

    func answered(_ stored: PhoneIdea, sent: PhoneIdea, owner: Int) {
        guard let request = waiting, request.owner == owner, request.idea == sent else { return }
        waiting = nil
        guard stored.command == sent.command else { return }
        confirmed(stored, owner: owner)
    }

    func confirmed(_ idea: PhoneIdea, owner: Int) {
        guard active else { return }
        waiting = nil
        current = Notice(text: "Saved “\(idea.title)” to Ideas", owner: owner, succeeded: true)
    }

    func fromTalk(_ idea: PhoneIdea, talkID: String?, owner: Int) {
        guard active, !idea.ideaID.isEmpty, !idea.talkID.isEmpty, idea.talkID == talkID,
              idea.source == PhoneIdea.Source.voice else { return }
        current = Notice(text: "Saved one idea from your talk", owner: owner, succeeded: true)
    }
}
