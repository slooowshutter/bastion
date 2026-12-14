import AppKit
import Combine
import SwiftUI

/// Only the icon takes these keys. A selectable title, a link, a button or the
/// note editor can never hand a key up to an enclosing answer shortcut.
struct NeedsYouTestKeys: NSViewRepresentable {
    let model: DashboardModel
    let work: NeedsYouWork
    let test: NeedsYouTest
    let token: UUID

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.identifier = NSUserInterfaceItemIdentifier(NeedsYouID.field("test.keys"))
        view.focusRingType = .exterior
        view.toolTip = "Focus the test. Command-Return marks it as working. Escape opens a note."
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Test shortcuts")
        view.setAccessibilityHelp(view.toolTip)
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.card = self
    }

    static func dismantleNSView(_ view: Target, coordinator: ()) {
        view.card = nil
    }

    final class Target: NSView {
        fileprivate var card: NeedsYouTestKeys?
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
            visit = card.work.testKeyVisit(card.test, token: card.token)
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
                  !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty, let card, let visit else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let works = event.charactersIgnoringModifiers == "\r" && flags == .command
            guard works || (event.charactersIgnoringModifiers == "\u{1B}" && flags.isEmpty) else { return false }
            return card.work.testKey(card.test, token: card.token, visit: visit, in: window, works: works)
        }
    }
}
