import AppKit
import BastionKit
import SwiftUI

extension NeedsYouChief {
    var hasTestNoteKey: Bool {
        item.kind == .test && !item.itemID.isEmpty && ChiefState.isOpen(item)
    }

    var hasQuestionKeys: Bool {
        guard item.kind == .question, !item.itemID.isEmpty, ChiefState.isOpen(item) else { return false }
        var ids = Set<String>(), labels = Set<String>()
        for choice in item.choices {
            let label = choice.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !choice.choiceID.isEmpty, !choice.choiceID.contains(where: \.isWhitespace), !label.isEmpty,
                  !(choice.choiceID + label).unicodeScalars.contains(where: { $0.properties.isBidiControl || $0.properties.generalCategory == .control }),
                  ids.insert(choice.choiceID).inserted, labels.insert(label).inserted else { return false }
        }
        return true
    }

    // The list folds duplicate IDs. A shortcut needs one original, still-current item.
    @MainActor fileprivate func acceptsShortcut(
        model: DashboardModel, work: NeedsYouWork, token: UUID, visit: NeedsYouWork.TestKeyVisit, in window: NSWindow
    ) -> Bool {
        guard NSApp.modalWindow == nil, model.currentWorkCard(id, token: token),
              work.acceptsKey(id, card: .chief(card), token: token, visit: visit, in: window),
              work.source.testApp == nil || (window.isVisible && window.isKeyWindow && NSApp.isActive) else { return false }
        let hosts = work.source.hosts().filter { $0.chip.id == hostID }
        guard hosts.count == 1, let host = hosts.first, host.chip.id.utf8.elementsEqual(hostID.utf8) else { return false }
        let items = host.work.chief.items.filter { $0.itemID == item.itemID }
        guard items.count == 1, let raw = items.first, CheckedChiefAnswer.matches(raw, item) else { return false }
        guard let source = work.source.testApp else { return true }
        return current != nil && NeedsYouCurrentChief(self, in: source()) == current
    }
}

struct NeedsYouChiefKeys: View {
    let model: DashboardModel
    let work: NeedsYouWork
    let chief: NeedsYouChief
    let token: UUID
    let choose: (String) -> Void
    let focusNote: () -> Void

    var body: some View {
        let test = chief.hasTestNoteKey
        let offersWorks = test && CheckedChiefAnswer.eligible(chief.item)
            && NeedsYouChiefWords.label(NeedsYouChiefWords.works, of: chief.item) == "Works"
            && NeedsYouChiefWords.label(NeedsYouChiefWords.doesNotWork, of: chief.item) == "Does not work"
        let testHelp = "Focus the flask. Escape moves to the test note."
            + (offersWorks ? " With an empty note, Command-Return chooses Works." : "")
        NeedsYouWorkKeys(model: model, work: work, key: chief.id, drawing: .chief(chief.card), token: token,
                         field: "chief.keys", label: test ? "Test shortcuts" : "Question shortcuts",
                         help: test ? testHelp
                             : "Focus the question mark. Press a choice number to answer or the note number to write.") {
            text, flags, visit, window in
            if offersWorks, text == "\r", flags == .command {
                guard (work.notes[chief.id] ?? "").isEmpty,
                      chief.acceptsShortcut(model: model, work: work, token: token, visit: visit, in: window) else { return false }
                choose(NeedsYouChiefWords.works)
                return work.sending[chief.id] != nil
            }
            guard flags.isEmpty, text.utf8.count == 1 else { return false }
            let number = Int(text)
            guard test ? text == "\u{1B}" : number != nil,
                  chief.acceptsShortcut(model: model, work: work, token: token, visit: visit, in: window) else { return false }
            if test {
                focusNote()
                return true
            }
            guard let number, number > 0, number <= chief.item.choices.count + 1,
                  chief.hasQuestionKeys else { return false }
            if number > chief.item.choices.count {
                focusNote()
                return true
            }
            choose(chief.item.choices[number - 1].choiceID)
            return true
        }
        .id(offersWorks)
    }
}

/// Mounted behind the question editor for one focus visit. A button shortcut
/// would also fire while a different control in this window owns the keyboard.
struct NeedsYouChiefNoteKeys: NSViewRepresentable {
    let model: DashboardModel
    let work: NeedsYouWork
    let chief: NeedsYouChief
    let token: UUID

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.identifier = NSUserInterfaceItemIdentifier(NeedsYouID.field("chief.note.keys"))
        view.visit = work.keyVisit(chief.id, card: .chief(chief.card), token: token)
        view.selection = model.needsYou.failureVisit
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.card = context.environment.isEnabled ? self : nil
    }

    static func dismantleNSView(_ view: Target, coordinator: ()) {
        view.card = nil
    }

    final class Target: NSView {
        fileprivate var visit: NeedsYouWork.TestKeyVisit?
        fileprivate var selection: UUID?
        fileprivate var card: NeedsYouChiefNoteKeys?
        private(set) weak var editor: NSTextView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // SwiftUI can mount the background before it finishes moving focus.
            // Bind once at focus time, never to the recipient of a later key event.
            Task { @MainActor [weak self] in
                guard let self, editor == nil, let note = window?.firstResponder as? NSTextView,
                      !note.isFieldEditor, note.visibleRect.intersects(convert(visibleRect, to: note)) else { return }
                editor = note
            }
        }

        // A resize restarts the arming delay. Only that timestamp may change.
        // acceptsKey still checks the delay and every other part of this visit.
        private func noteVisit(_ card: NeedsYouChiefNoteKeys) -> NeedsYouWork.TestKeyVisit? {
            guard let visit, let since = card.model.needsYou.shown[card.chief.id]?.since else { return nil }
            var shown = visit.shown
            shown.since = since
            return .init(shown: shown, placement: visit.placement, forward: visit.forward,
                         appGeneration: visit.appGeneration, project: visit.project, layout: visit.layout)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.type == .keyDown, !event.isARepeat,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "\r", event.characters == "\r",
                  let window, event.window === window, NSApp.keyWindow == nil || window.isKeyWindow,
                  let editor, window.firstResponder === editor, editor.isEditable, !editor.isFieldEditor,
                  !editor.hasMarkedText(), !editor.isHiddenOrHasHiddenAncestor, !isHiddenOrHasHiddenAncestor,
                  editor.visibleRect.intersects(convert(visibleRect, to: editor)),
                  let card, let visit = noteVisit(card), selection == card.model.needsYou.failureVisit,
                  card.chief.hasQuestionKeys,
                  let note = card.work.notes[card.chief.id], note.utf8.elementsEqual(editor.string.utf8),
                  !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  card.chief.acceptsShortcut(model: card.model, work: card.work, token: card.token, visit: visit, in: window)
            else { return false }
            return card.work.answer(card.chief, choiceID: "", note: note)
        }
    }
}
