import AppKit
import BastionKit

// Card A907. The real chat in the dock: the chat tabs hold the panes of the
// `ChatController` (a list, blocks, approval cards and a composer each), in
// the colors of the theme in front (`Theme.style`). Card A924: each chat tab
// in front of a group holds the pane of its own chat, so two chats (or more)
// show side by side, as the web's dock does.

/// The dock as the window of the chat. Each chat of the workspace is a tab
/// whose view is a `DockChatView`. Each chat whose tab is in front of a
/// group holds a pane of its own (card A924), the same view when its tab
/// moves to another group. The chat in front of the controller is the one
/// whose tab the person used last, or whose pane has the keyboard; when its
/// tab closes or goes behind, the chat that took its place in that group,
/// else the one used last of those in front, takes its place. The chat's
/// own tabs are not shown: the dock's tab is the title. A sheet covers the
/// window's content.
@MainActor
final class DockChatHost: ChatHost {
    /// The view of each chat's tab, in the order of the chats.
    private(set) var views: [DockChatView]
    private let style: StyleModel
    private weak var dock: DockView?
    private weak var chat: ChatController?
    /// The pane of each chat, as the controller gave them last.
    private var panes: [String: NSView] = [:]
    private var sheet: NSView?
    /// The chats that were in front of the controller, the last first.
    private var history: [String] = []
    /// The chat in front of the controller when its tab was in front last.
    /// When that tab goes, the person closed it or put it behind.
    private var placed: String?
    private var behindEditor: (chat: ShownChat, choice: UUID?)?
    /// Opens a chat's tab when no chat has one: the owner of the dock knows the place (`DockAppHost`).
    var openFirst: ((String) -> Void)?

    /// The chat behind a kept file is already placed. A notification
    /// selecting that same chat again must still bring it forward.
    func restoreBehindEditor(_ shown: ShownChat, choice: UUID?) {
        guard chat?.shown == shown, chat?.chatChoices[shown.workspaceID] == choice else { return }
        placed = shown.chatID
        behindEditor = (shown, choice)
    }
    /// Card A924. True while the app's dock follows the app (`DockAppHost`):
    /// a tab that goes behind then is no doing of the person, and the panes
    /// follow when the controller places them.
    var isSyncing = false
    /// Marks for the tabs only. The controller's dots also drive unread counts and notifications.
    private var marks: [String: AgentDot] = [:]

    init(chats: [(id: String, title: String)], style: StyleModel) {
        self.style = style
        views = []
        views = chats.map(makeView)
    }

    private func makeView(_ chat: (id: String, title: String)) -> DockChatView {
        let view = DockChatView(chatID: chat.id, title: chat.title, style: style)
        view.onShow = { [weak self] in self?.use(chat.id) }
        return view
    }

    /// Card A911. The chats of the workspace that the app shows now, in
    /// their order: each keeps its view and takes its title, a new one gets
    /// a view, and the view of one that went is dropped. Returns the panels
    /// of the new ones and the ids of the panels that went; the owner of the
    /// dock puts them in or takes them out.
    func update(chats: [(id: String, title: String)]) -> (added: [DockPanel], removed: [String]) {
        if let prior = behindEditor, prior.chat != chat?.shown || prior.choice != chat?.chatChoices[prior.chat.workspaceID] {
            behindEditor = nil
            placed = nil
        }
        let ids = Set(chats.map(\.id))
        let removed = views.filter { !ids.contains($0.chatID) }.map { Self.panelID($0.chatID) }
        var added: [DockPanel] = []
        views = chats.map { chat in
            if let view = view(of: chat.id) {
                view.title = chat.title
                return view
            }
            let view = makeView(chat)
            added.append(panel(of: view))
            return view
        }
        history.removeAll { !ids.contains($0) }
        if let placed, !ids.contains(placed) { self.placed = nil }
        return (added, removed)
    }

    /// The id of a chat's panel in the dock.
    static func panelID(_ chatID: String) -> String { "chat:\(chatID)" }

    /// A tab for each chat. A chat is work: it sits on the lit color.
    var panels: [DockPanel] {
        views.map(panel(of:))
    }

    /// The tab of a chat, with the mark of its state (card A925).
    private func panel(of view: DockChatView) -> DockPanel {
        var panel = DockPanel(id: Self.panelID(view.chatID), title: view.title, isWork: true, view: view)
        panel.mark = marks[view.chatID]
        return panel
    }

    private func showMarks() {
        marks = [:]
        if let chat, let selection = chat.selection() {
            var candidates: [String: BNChat] = [:]
            for record in chat.chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID) {
                let dot = chat.dot(of: record, onHost: selection.hostID)
                if dot != .idle { marks[record.chatID] = dot }
                if dot == .idle || dot == .unread, record.hasLastTurn, record.lastTurn.status == .failed,
                   !record.failureSetAside, chat.slots[record.chatID]?.chat.hostID != selection.hostID,
                   chat.heldState(ofChat: record.chatID, onHost: selection.hostID) == nil {
                    candidates[record.chatID] = record
                }
            }
            if !candidates.isEmpty { markFailures(candidates, in: selection, chat: chat) }
        }
        guard let dock else { return }
        for view in views {
            dock.setMark(marks[view.chatID], of: Self.panelID(view.chatID))
        }
    }

    /// The tab list can include newly created chats absent from the host snapshot.
    /// Match its exact records and verify the snapshot once for all candidate tabs.
    private func markFailures(_ candidates: [String: BNChat], in selection: WorkSelection, chat: ChatController) {
        let hosts = chat.currentHosts()
        guard let host = hosts.first(where: { $0.chip.id == selection.hostID }),
              host.work.workspaces.contains(selection.workspace),
              let project = selection.project, project.projectID == selection.workspace.projectID,
              host.work.projects.contains(project) else { return }
        let turns = DashboardLastTurn.read(hosts, chat: chat)
        for record in host.work.chats where candidates[record.chatID] == record {
            guard let turn = turns[record.chatID], turn.unopened, !turn.setAside, turn.outcome.status == .failed else { continue }
            marks[record.chatID] = .error
        }
    }

    /// Joins the dock and the controller, and shows the chat whose tab is in
    /// front (the first one when several are; the others get their panes
    /// when the controller follows).
    func join(_ dock: DockView, chat: ChatController) {
        self.dock = dock
        self.chat = chat
        dock.onUse.append { [weak self] panel in self?.tabUsed(panel) }
        dock.onPlace.append { [weak self] in self?.arrange() }
        // Card A919. A chat's tab is renamed in place, through the call of
        // design 15's header; the tab takes the title that the host gives.
        dock.renameText = { [weak self] panel in self?.renameText(panel) }
        dock.onRename = { [weak self] panel, title in
            guard let self, let chatID = self.chatID(ofPanel: panel) else { return }
            self.chat?.rename(chatID, to: title)
        }
        dock.onRenameEnded = { [weak self] in self?.chat?.focusComposer() }
        if let first = frontChats.first, let workspaceID = chat.selection()?.workspace.workspaceID {
            history = [first]
            chat.show(first, inWorkspace: workspaceID)
        }
        chat.changed()
    }

    /// Card A908. The group of the chats, where a file opens as a tab (the
    /// web's "home"): the group of the chat in front, else of any chat's tab.
    var home: String? {
        guard let dock else { return nil }
        let shown = chat?.shown.map { Self.panelID($0.chatID) }
        let group = shown.flatMap(dock.model.group(holding:)) ?? views.lazy.compactMap { dock.model.group(holding: Self.panelID($0.chatID)) }.first
        return group?.id
    }

    private func view(of chatID: String) -> DockChatView? {
        views.first { $0.chatID == chatID }
    }

    /// The chat of a tab of the dock. `nil`: the tab is no chat's.
    private func chatID(ofPanel panel: String) -> String? {
        views.first { Self.panelID($0.chatID) == panel }?.chatID
    }

    /// Card A919. The text that the rename field of a chat's tab starts
    /// with: the chat's title, empty for a chat with none (as design 15's).
    private func renameText(_ panel: String) -> String? {
        guard let chatID = chatID(ofPanel: panel) else { return nil }
        guard let chat, let selection = chat.selection() else { return "" }
        return chat.chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID).first { $0.chatID == chatID }?.title ?? ""
    }

    /// True when the tab of the chat is in front of a group on the screen.
    private func isFront(_ chatID: String) -> Bool {
        guard let dock else { return false }
        return view(of: chatID)?.superview?.superview === dock
    }

    /// The person used a tab. A chat's tab makes its chat the chat in front.
    private func tabUsed(_ panel: String) {
        guard let view = views.first(where: { Self.panelID($0.chatID) == panel }) else { return }
        use(view.chatID)
    }

    /// The chat used last: the controller selects it as the chat in front.
    private func use(_ chatID: String) {
        history = [chatID] + history.filter { $0 != chatID }
        guard let chat, chat.shown?.chatID != chatID else { return }
        chat.send(ChatTabsAction.select(chatID))
    }

    /// After each placing of the groups: each chat in front holds its pane.
    /// When the tab of the chat in front closed or went behind (a click on
    /// another tab, a tab dropped over it), the chat that took its place in
    /// that group, else the one used last of the chats in front, is the
    /// chat in front. When chats came in front or went behind, the
    /// controller gives or takes their panes.
    private func arrange() {
        guard let dock, let chat else { return }
        for view in views where isFront(view.chatID) {
            if let pane = panes[view.chatID], pane.superview !== view { view.hold(pane) }
        }
        guard !isSyncing else { return }
        if let shown = chat.shown?.chatID, view(of: shown) != nil {
            if isFront(shown) {
                behindEditor = nil
                placed = shown
                if history.first != shown { history = [shown] + history.filter { $0 != shown } }
            } else if shown == placed {
                let front = frontChats
                let took = dock.model.group(holding: Self.panelID(shown)).flatMap { chatID(ofPanel: $0.active) }.flatMap { front.contains($0) ? $0 : nil }
                if let next = took ?? history.first(where: front.contains) ?? front.first {
                    chat.send(ChatTabsAction.select(next))
                    return
                }
                // No chat took its place: its tab closed, or a file went in front. It comes back when it is picked again.
                if behindEditor == nil, let hidden = chat.shown { behindEditor = (hidden, chat.chatChoices[hidden.workspaceID]) }
            }
        }
        if Set(frontChats) != Set(panes.keys) { chat.frontChanged() }
    }

    // MARK: ChatHost

    var window: NSWindow? { dock?.window }

    /// The chats whose tab is in front of a group on the screen, in the
    /// order of the groups. Then the chat that the controller put in front
    /// by itself, whose tab comes in front at the next `setPanes`.
    var frontChats: [String] {
        guard let dock else { return [] }
        var front = dock.placement.groups.compactMap { placed -> String? in
            guard let active = dock.model.group(placed.id)?.active, let chatID = chatID(ofPanel: active), isFront(chatID) else { return nil }
            return chatID
        }
        if let shown = chat?.shown?.chatID, shown != placed, view(of: shown) != nil, !front.contains(shown) { front.append(shown) }
        return front
    }

    func setPanes(_ panes: [String: NSView], near: String?) {
        let given = Set(panes.values.map(ObjectIdentifier.init))
        for pane in self.panes.values where !given.contains(ObjectIdentifier(pane)) {
            pane.removeFromSuperview()
        }
        self.panes = panes
        // The controller put a chat in front by itself (a link, a
        // notification, a new chat): its tab comes in front where it is,
        // else beside the tab of `near`. A chat whose tab the person put
        // behind stays there.
        if let dock, let shown = chat?.shown?.chatID, shown != placed, view(of: shown) != nil, !isFront(shown) {
            let group = ([near].compactMap { $0 } + history).lazy.compactMap { dock.model.group(holding: Self.panelID($0))?.id }.first ?? home
            dock.setGroup(holding: Self.panelID(shown), visible: true)
            if group == nil, let openFirst {
                openFirst(Self.panelID(shown))
            } else {
                dock.change { $0.add(Self.panelID(shown), to: group) }
            }
        }
        arrange()
    }

    /// The chat's tabs are not shown: the dock's tab is the title. Card
    /// A925: the controller calls this at each render, so the tabs take
    /// the state of their chats here.
    func setHeaderCenter(_ view: NSView?, width: CGFloat) {
        showMarks()
    }

    func setSheet(_ view: NSView?) {
        guard sheet !== view else { return }
        sheet?.removeFromSuperview()
        sheet = view
        guard let view, let content = window?.contentView else { return }
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
    }
}

extension DockWindowController {
    /// Card A924. Two chats side by side, as the web's `v11-split-chats`
    /// shows one chat dragged into a group of its own: the second chat of
    /// the chats' group moves to a new group at the right of it, and each
    /// shows its own chat (`BastionApp --fixture --split-chats`).
    public func splitChats() {
        let chats = dock.model.panels.filter { $0.hasPrefix("chat:") }
        guard chats.count > 1, let first = dock.model.group(holding: chats[0]), let second = first.tabs.first(where: { $0 != first.active && $0.hasPrefix("chat:") })
        else { return }
        dock.change(using: second) { $0.move(second, to: first.id, edge: .right) }
        root.layoutSubtreeIfNeeded()
    }
}

/// The view of a chat's tab. While the tab holds the chat's pane, the pane
/// fills it. Else it shows the chat's title and a quiet "Click to show this
/// chat here", in the theme in front, and a click on it brings the pane.
/// Card A924: a tab in front gets its pane when the controller places the
/// panes, so the title shows only for that moment.
@MainActor
final class DockChatView: NSView {
    static let hint = "Click to show this chat here"
    /// The identifiers of the title and of the hint, for tests.
    static func titleID(_ chatID: String) -> String { "dock.chat.title.\(chatID)" }
    static func hintID(_ chatID: String) -> String { "dock.chat.hint.\(chatID)" }

    let chatID: String
    /// Card A911: a chat that the agent names takes its new title.
    var title: String {
        didSet { titleLabel.stringValue = title }
    }
    /// A click on the view while another tab holds the pane.
    var onShow: (() -> Void)?
    private let style: StyleModel
    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: DockChatView.hint)
    private var hovered = false {
        didSet { if hovered != oldValue { applyColors() } }
    }

    init(chatID: String, title: String, style: StyleModel) {
        self.chatID = chatID
        self.title = title
        self.style = style
        super.init(frame: .zero)
        titleLabel.stringValue = title
        titleLabel.identifier = NSUserInterfaceItemIdentifier(Self.titleID(chatID))
        hintLabel.identifier = NSUserInterfaceItemIdentifier(Self.hintID(chatID))
        for label in [titleLabel, hintLabel] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        applyColors()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The chat's pane, while this tab holds it.
    var pane: NSView? {
        subviews.first { $0 !== titleLabel && $0 !== hintLabel }
    }

    /// Puts the pane here, over the whole tab.
    func hold(_ pane: NSView) {
        pane.frame = bounds
        addSubview(pane)
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        showLabels(pane == nil)
    }

    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        // The pane leaves: it is still a subview now.
        if subview === pane { showLabels(true) }
    }

    private func showLabels(_ shown: Bool) {
        titleLabel.isHidden = !shown
        hintLabel.isHidden = !shown
        if !shown { hovered = false }
    }

    @objc private func styleChanged(_ note: Notification) {
        applyColors()
    }

    private func applyColors() {
        let tokens = style.tokens
        titleLabel.font = tokens.displayFont(DockMetrics.contentTitle)
        titleLabel.textColor = tokens.text.color()
        hintLabel.font = tokens.font(DockMetrics.contentText)
        hintLabel.textColor = (hovered ? tokens.text : tokens.soft).color()
        needsLayout = true
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        place()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        place()
    }

    /// The pane fills the tab. The title and the hint sit in its middle.
    private func place() {
        pane?.frame = bounds
        let width = max(0, bounds.width - 2 * DockMetrics.contentInset)
        let titleHeight = titleLabel.fittingSize.height
        let hintHeight = hintLabel.fittingSize.height
        var y = ((bounds.height - titleHeight - DockMetrics.contentTitleGap - hintHeight) / 2).rounded()
        titleLabel.frame = CGRect(x: DockMetrics.contentInset, y: y, width: width, height: titleHeight)
        y += titleHeight + DockMetrics.contentTitleGap
        hintLabel.frame = CGRect(x: DockMetrics.contentInset, y: y, width: width, height: hintHeight)
    }

    // MARK: The pointer

    /// With no pane, the whole tab is one button: its labels take no click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard pane == nil else { return super.hitTest(point) }
        return frame.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = pane == nil
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
    }

    /// The press waits for its release: a press that leaves the tab does nothing.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard pane == nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onShow?()
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { pane == nil }
    override func accessibilityRole() -> NSAccessibility.Role? { pane == nil ? .button : super.accessibilityRole() }
    override func accessibilityLabel() -> String? { pane == nil ? "\(title). \(Self.hint)" : super.accessibilityLabel() }

    override func accessibilityPerformPress() -> Bool {
        guard pane == nil else { return false }
        onShow?()
        return true
    }
}
