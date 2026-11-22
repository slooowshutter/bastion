import PitwallKit
import SwiftUI

// Card A1001. What the root builds for the Ideas tab: its parts at the
// launch, its values from the store and the talk, and its actions.

extension PhoneRoot {
    /// An idea that is in no list any more.
    static let ideaGone = "This idea is not on this phone any more. Pull the list of ideas to refresh it."

    /// The store of the ideas, on `ideas-pending.json` of `folder` and the
    /// first record of `model`, and the talk on it. The pending file goes
    /// out each time the connection of that record becomes ready.
    static func ideasParts(model: PhoneModel, folder: PhoneFolder) -> (IdeasStore, VoiceTalk) {
        let ideas = IdeasStore(file: PendingIdeasFile(folder: folder), host: .firstRecord(of: model))
        let talk = VoiceTalk(store: ideas, hosts: { [weak model] in model?.hosts ?? [] }, facts: { [weak model] in model?.chatFacts ?? [:] })
        model.ideasReady = { [weak model, weak ideas] recordID in
            guard recordID == model?.hosts.first?.id else { return }
            ideas?.connected()
        }
        return (ideas, talk)
    }

    /// The values of the Ideas tab: every idea, newest first, in its
    /// section, the pill of the first record (no color while it shows a
    /// row), the note of the list, and the talk.
    static func ideasValues(ideas: IdeasStore, talk: VoiceTalk, hosts: [PhoneHost], now: Date) -> IdeasValues {
        let first = hosts.first
        return IdeasValues(
            host: first.map { machine(of: $0.record) } ?? PhoneMachine(name: "", shortName: "", color: PhoneTheme.Color.mute),
            hostMuted: first?.row != nil,
            sections: IdeasScreen.sections(ideas.all, pending: Set(ideas.pending.map(\.ideaID)), now: now),
            note: IdeasScreen.note(list: ideas.list, hostReady: ideas.hostReady, hostName: ideas.hostName),
            talk: IdeasTalkValues(phase: talk.phase, lines: talk.lines, end: talk.end))
    }

    /// The actions of the Ideas tab: Talk and Stop on the talk, Return in
    /// the field saves a typed idea, a row opens its idea.
    static func ideasActions(ideas: IdeasStore, talk: VoiceTalk, open: @escaping @MainActor @Sendable (String) -> Void) -> IdeasActions {
        IdeasActions(
            talk: { talk.start() },
            stop: { talk.stop() },
            save: { text in
                guard let idea = PhoneIdea.typed(text, id: PitwallID.make(), now: Date()) else { return false }
                ideas.save(idea)
                return true
            },
            open: open,
            refresh: { await ideas.refresh() },
            music: { talk.setMusic($0) })
    }
}

extension View {
    /// One tab of the root: on screen, or kept alive out of sight, with no
    /// touch and no VoiceOver.
    func phoneTab(shown: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}
