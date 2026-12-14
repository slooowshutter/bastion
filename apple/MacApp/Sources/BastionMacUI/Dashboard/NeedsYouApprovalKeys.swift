import AppKit
import BastionKit
import Combine
import SwiftUI

extension NeedsYouItem {
    /// Only the plain command card. Engine questions and agent-defined choices
    /// retain their own buttons even if a label happens to say "Allow".
    @MainActor var commandKeys: (once: NeedsYouAction, deny: NeedsYouAction)? {
        guard waits, offReason == nil, case .asks(let rows) = kind, rows.count == 1,
              let row = rows.first, row.isFirst, follow?.source.row == row,
              row.engineQuestion == nil, row.buttons.isEmpty, row.summary.boxIsCommand,
              !row.summary.box.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !row.summary.hasHiddenSpace, !row.summary.needsNewerApp else { return nil }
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
struct NeedsYouApprovalKeys: NSViewRepresentable {
    let model: DashboardModel
    let item: NeedsYouItem
    let token: UUID

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.identifier = NSUserInterfaceItemIdentifier(NeedsYouID.field("approval.keys"))
        view.focusRingType = .exterior
        view.toolTip = "Focus this command. Return allows once. Escape denies."
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Command approval shortcuts")
        view.setAccessibilityHelp(view.toolTip)
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.card = self
    }

    static func dismantleNSView(_ view: Target, coordinator: ()) {
        view.card = nil
    }

    private func visit(in window: NSWindow) -> NeedsYouWork.TestKeyVisit? {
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

    final class Target: NSView {
        fileprivate var card: NeedsYouApprovalKeys? {
            didSet {
                if oldValue?.model !== card?.model || oldValue?.token != card?.token || oldValue?.item.follow != card?.item.follow {
                    visit = nil
                    page = nil
                }
            }
        }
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
            guard let card, let window else { return }
            visit = card.visit(in: window)
            // A page departure and return can precede the next SwiftUI draw.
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
            guard event.type == .keyDown, !event.isARepeat,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  let key = event.charactersIgnoringModifiers, key == "\r" || key == "\u{1B}",
                  let window, event.window === window, window.firstResponder === self,
                  NSApp.keyWindow == nil || window.isKeyWindow, let card, let visit else { return false }
            self.visit = nil
            guard !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty, card.visit(in: window) == visit,
                  let actions = card.item.commandKeys else { return false }
            return card.model.perform(key == "\r" ? actions.once : actions.deny, for: card.item)
        }
    }
}
