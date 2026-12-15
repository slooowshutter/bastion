import AppKit
import Combine
import SwiftUI

/// Only the icon takes these keys. A selectable title, a link, a button or the
/// note editor can never hand a key up to an enclosing answer shortcut.
struct NeedsYouTestKeys: View {
    let model: DashboardModel
    let work: NeedsYouWork
    let test: NeedsYouTest
    let token: UUID

    var body: some View {
        NeedsYouWorkKeys(model: model, work: work, key: test.id, drawing: .test(test.card), token: token,
                         field: "test.keys", label: "Test shortcuts",
                         help: "Focus the test. Command-Return marks it as working. Escape opens a note.") { text, flags, visit, window in
            let works = text == "\r" && flags == .command
            guard works || (text == "\u{1B}" && flags.isEmpty) else { return false }
            return work.testKey(test, token: token, visit: visit, in: window, works: works)
        }
    }
}

struct NeedsYouWorkKeys: NSViewRepresentable {
    let model: DashboardModel
    let work: NeedsYouWork
    let key: String
    let drawing: NeedsYouCard
    let token: UUID
    let field: String
    let label: String
    let help: String
    let perform: (String, NSEvent.ModifierFlags, NeedsYouWork.TestKeyVisit, NSWindow) -> Bool

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.identifier = NSUserInterfaceItemIdentifier(NeedsYouID.field(field))
        view.focusRingType = .exterior
        view.toolTip = help
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(label)
        view.setAccessibilityHelp(view.toolTip)
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.card = context.environment.isEnabled ? self : nil
    }

    static func dismantleNSView(_ view: Target, coordinator: ()) {
        view.card = nil
    }

    final class Target: NSView {
        fileprivate var card: NeedsYouWorkKeys? {
            didSet {
                guard let card, let oldValue, card.model === oldValue.model, card.work === oldValue.work,
                      card.token == oldValue.token, card.drawing == oldValue.drawing else {
                    visit = nil
                    page = nil
                    return
                }
            }
        }
        private var selection: UUID?
        private var visit: NeedsYouWork.TestKeyVisit?
        private var page: AnyCancellable?

        override var acceptsFirstResponder: Bool { card != nil }
        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() { bounds.fill() }

        override func mouseDown(with event: NSEvent) {
            if window?.firstResponder === self { remember() }
            else { window?.makeFirstResponder(self) }
        }

        override func becomeFirstResponder() -> Bool {
            guard acceptsFirstResponder, super.becomeFirstResponder() else { return false }
            remember()
            return true
        }

        private func remember() {
            guard let card else { return }
            visit = card.work.keyVisit(card.key, card: card.drawing, token: card.token)
            selection = card.model.needsYou.failureVisit
            // A trip to another page and back can precede SwiftUI's next draw.
            page = card.model.$page.sink { [weak self] value in
                if value != .needsYou { self?.visit = nil }
            }
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            visit = nil
            page = nil
            return true
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            handle(event) || super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if !handle(event) { super.keyDown(with: event) }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard event.type == .keyDown, !event.isARepeat, let window, event.window === window,
                  window.firstResponder === self, NSApp.keyWindow == nil || window.isKeyWindow,
                  !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty, let card, let visit,
                  let text = event.charactersIgnoringModifiers else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if case .chief = card.drawing {
                guard selection == card.model.needsYou.failureVisit, text == event.characters else { return false }
            }
            let handled = card.perform(text, flags, visit, window)
            // A second digit must not answer while focus moves to the note.
            if handled, case .chief = card.drawing { self.visit = nil }
            return handled
        }
    }
}
