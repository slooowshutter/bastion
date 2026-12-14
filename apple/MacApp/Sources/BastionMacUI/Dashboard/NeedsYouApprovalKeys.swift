import AppKit
import BastionKit
import Combine
import SwiftUI

extension ApprovalRow {
    var isPlainCommand: Bool {
        isFirst && engineQuestion == nil && buttons.isEmpty && summary.boxIsCommand
            && !summary.box.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !summary.hasHiddenSpace && !summary.needsNewerApp && !summary.inputCut
    }
}

extension NeedsYouItem {
    /// Only the plain command card. Engine questions and agent-defined choices
    /// retain their own buttons even if a label happens to say "Allow".
    @MainActor var commandKeys: (once: NeedsYouAction, deny: NeedsYouAction)? {
        guard waits, offReason == nil, case .asks(let rows) = kind, rows.count == 1,
              let row = rows.first, row.isPlainCommand, follow?.source.row == row else { return nil }
        // The displayed buttons already check for cut and oversized inputs.
        let offered = buttons
        guard offered.count == 2, offered.allSatisfy(\.isOn),
              let once = offered.first(where: { button in
                  guard case .approval(_, let answer) = button.action else { return false }
                  return ChatController.isOnce(answer)
              }),
              let deny = offered.first(where: { $0.action == .approval(requestID: row.requestID, .decision(.deny)) })
        else { return nil }
        return (once.action, deny.action)
    }
}

/// The agent mark alone can receive these keystrokes, never the card or page.
struct NeedsYouApprovalKeys: ApprovalKeyCard {
    let model: DashboardModel
    let item: NeedsYouItem
    let token: UUID

    var page: DashboardPageID { .needsYou }
    var keyID: String { NeedsYouID.field("approval.keys") }

    func sameCommand(as other: Self) -> Bool {
        token == other.token && item.follow == other.item.follow
    }

    func answer(allow: Bool) -> Bool {
        guard let actions = item.commandKeys else { return false }
        return model.perform(allow ? actions.once : actions.deny, for: item)
    }

    func visit(in window: NSWindow) -> NeedsYouWork.TestKeyVisit? {
        guard model.page == .needsYou, model.needsYou.picked == item.id, model.activeAtWorkMenu == nil,
              let key = item.frontKey, let follow = item.follow, model.needsYouFront?.follow == follow,
              let shown = model.needsYou.shown[key], shown.token == token, shown.card == item.frontCard,
              model.needsYou.answers[key] == nil, !model.needsYou.tooTall.contains(key),
              model.needsYouArmed(key, card: shown.card), let owner = model.owner,
              !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let dashboard = owner.dashboard, dashboard.model === model, dashboard.isInHome || dashboard.isInFront,
              dashboard.presentationWindow === window, window.attachedSheet == nil,
              !dashboard.view.isHiddenOrHasHiddenAncestor, !PageCover.isCovered(dashboard.view) else { return nil }
        return .init(shown: shown, placement: dashboard.placement, forward: model.forward,
                     appGeneration: model.appGeneration, project: model.needsYou.projectID, layout: model.layout())
    }
}

/// A key press is bound to the reviewed command at the time its mark gained focus.
@MainActor
protocol ApprovalKeyCard: View {
    associatedtype Visit: Equatable
    var model: DashboardModel { get }
    var page: DashboardPageID { get }
    var keyID: String { get }
    func sameCommand(as other: Self) -> Bool
    func visit(in window: NSWindow) -> Visit?
    func answer(allow: Bool) -> Bool
}

extension ApprovalKeyCard {
    var body: some View { ApprovalKeyControl(card: self) }
}

private struct ApprovalKeyControl<Card: ApprovalKeyCard>: NSViewRepresentable {
    let card: Card

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.identifier = NSUserInterfaceItemIdentifier(card.keyID)
        view.focusRingType = .exterior
        view.toolTip = "Focus this command. Return allows once. Escape denies."
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Command approval shortcuts")
        view.setAccessibilityHelp(view.toolTip)
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.card = card
    }

    static func dismantleNSView(_ view: Target, coordinator: ()) {
        view.card = nil
    }

    final class Target: NSView {
        var card: Card? {
            didSet {
                guard let oldValue, let card, oldValue.model === card.model, card.sameCommand(as: oldValue) else {
                    visit = nil
                    page = nil
                    return
                }
            }
        }
        private var visit: Card.Visit?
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
            guard let card, let window else { return }
            visit = card.visit(in: window)
            // A page departure and return can precede the next SwiftUI draw.
            let expected = card.page
            page = card.model.$page.sink { [weak self] value in
                if value != expected { self?.visit = nil }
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
            guard event.type == .keyDown, !event.isARepeat,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  let key = event.charactersIgnoringModifiers, key == "\r" || key == "\u{1B}",
                  let window, event.window === window, window.firstResponder === self,
                  NSApp.keyWindow == nil || window.isKeyWindow, let card, let visit else { return false }
            self.visit = nil
            guard !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty, card.visit(in: window) == visit else { return false }
            return card.answer(allow: key == "\r")
        }
    }
}
