import AppKit
import BastionKit

/// Only a link in a chat pane supplies an origin. The pane can be reused
/// when the file comes forward, but the original tab must still exist.
@MainActor
final class ReviewChatReturn {
    let owner: ReviewFileHistory.Owner
    private let shown: ShownChat
    private let created: UInt64
    private weak var tab: DockChatView?

    init?(_ shown: ShownChat, in review: ReviewController) {
        let key = ReviewController.Key(hostID: shown.hostID, workspaceID: shown.workspaceID)
        guard let app = review.feedApp, let host = app.host as? DockAppHost, review.key == key,
              let owner = ReviewFileHistory.Owner(key, review: review),
              let record = app.chat.record(of: shown), record.createdMs > 0,
              let tab = host.controller.dock.panel(DockChatHost.panelID(shown.chatID))?.view as? DockChatView else { return nil }
        self.owner = owner
        self.shown = shown
        created = record.createdMs
        self.tab = tab
    }

    private var panel: String { DockChatHost.panelID(shown.chatID) }

    private func current(in review: ReviewController) -> DockWindowController? {
        guard let app = review.feedApp, let host = app.host as? DockAppHost, let tab,
              host.controller.review === review, host.controller.chat === app.chat,
              let key = review.key, ReviewFileHistory.Owner(key, review: review) == owner,
              let selection = review.selection(), owner.matches(selection),
              owner.host.elementsEqual(shown.hostID.utf8), owner.workspace.elementsEqual(shown.workspaceID.utf8),
              let records = app.hosts[shown.hostID]?.work.chats.filter({ $0.chatID == shown.chatID }),
              records.count == 1, let record = records.first, record.createdMs == created,
              record.workspaceID.utf8.elementsEqual(shown.workspaceID.utf8), record.chatID.utf8.elementsEqual(shown.chatID.utf8),
              app.chat.movedReason(of: shown) == nil,
              tab.chatID.utf8.elementsEqual(shown.chatID.utf8),
              tab.title.utf8.elementsEqual((record.title.isEmpty ? "New chat" : record.title).utf8),
              host.controller.dock.panel(panel)?.view === tab,
              host.controller.dock.model.group(holding: panel)?.tabs.contains(where: { $0.utf8.elementsEqual(panel.utf8) }) == true
        else { return nil }
        return host.controller
    }

    func presented(_ slot: ChatPaneSlot, in review: ReviewController) -> Bool {
        guard slot.chat == shown, let tab, let window = current(in: review)?.window,
              slot.pane.window === window, slot.pane.isDescendant(of: tab), !slot.pane.isHiddenOrHasHiddenAncestor,
              !slot.pane.visibleRect.isEmpty else { return false }
        return true
    }

    func title(in review: ReviewController) -> String? {
        guard current(in: review) != nil, let tab else { return nil }
        let title = PairSheetModel.shown(tab.title)
        return title.isEmpty ? nil : title
    }

    func activate(in review: ReviewController, from editor: EditorView) {
        guard let controller = current(in: review), let window = controller.window, window === editor.window,
              window.windowController === controller, !window.isMiniaturized, !controller.palette.isOpen,
              !controller.home.isOn, !controller.chief.isOn, NSApp.modalWindow == nil,
              controller.dock.renaming == nil, controller.dock.draggedPanel == nil,
              review.feedApp?.anySheetOpen() == false, editor.chatReturnVisible,
              let group = controller.dock.model.group(holding: panel), controller.dock.placement.rect(of: group.id) != nil
        else { return }
        controller.dock.change(using: panel) { $0.activate(panel) }
        if controller.chat?.shown == shown, current(in: review) === controller { controller.chat?.focusComposer() }
    }
}
