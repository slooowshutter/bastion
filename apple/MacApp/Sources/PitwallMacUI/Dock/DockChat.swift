import AppKit
import PitwallKit

// Card A907. The real chat in the dock: the chat tabs hold the one pane of
// the `ChatController` (its list, its blocks, its approval cards and its
// composer), in the colors of the theme in front (`Theme.style`).

/// The dock as the window of the chat. Each chat of the workspace is a tab
/// whose view is a `DockChatView`. The controller shows one chat at a time
/// in its one pane, and the pane sits in the tab of that chat: the same
/// view, moved, never made again. A chat whose tab the person uses (a
/// click, a drop, "+") is selected in the controller. With two chat tabs in
/// front, in two groups, the one used last holds the pane. The chat's own
/// tabs are not shown: the dock's tab is the title. A sheet covers the
/// window's content.
@MainActor
final class DockChatHost: ChatHost {
    /// The view of each chat's tab, in the order of the chats.
    private(set) var views: [DockChatView]
    private let style: StyleModel
    private weak var dock: DockView?
    private weak var chat: ChatController?
    private var pane: NSView?
    private var sheet: NSView?
    /// The chats whose tabs the person used, the last first.
    private var history: [String] = []
    /// The chat whose tab the pane went into last.
    private var placed: String?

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
        let ids = Set(chats.map(\.id))
        let removed = views.filter { !ids.contains($0.chatID) }.map { Self.panelID($0.chatID) }
        var added: [DockPanel] = []
        views = chats.map { chat in
            if let view = view(of: chat.id) {
                view.title = chat.title
                return view
            }
            let view = makeView(chat)
            added.append(DockPanel(id: Self.panelID(chat.id), title: chat.title, isWork: true, view: view))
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
        views.map { DockPanel(id: Self.panelID($0.chatID), title: $0.title, isWork: true, view: $0) }
    }

    /// Joins the dock and the controller, and shows the chat whose tab is in
    /// front (the first one when several are).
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
    /// web's "home"): the group of the chat shown, else of any chat's tab.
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

    private var frontChats: [String] {
        views.map(\.chatID).filter(isFront)
    }

    /// The person used a tab. A chat's tab takes the pane.
    private func tabUsed(_ panel: String) {
        guard let view = views.first(where: { Self.panelID($0.chatID) == panel }) else { return }
        use(view.chatID)
    }

    /// The chat used last: the controller selects it, and its tab gets the
    /// pane when the controller draws it (`setChat`).
    private func use(_ chatID: String) {
        history = [chatID] + history.filter { $0 != chatID }
        guard let chat, chat.shown?.chatID != chatID else { return }
        chat.send(ChatTabsAction.select(chatID))
    }

    /// Puts the pane in the tab of the chat on the screen. When that tab
    /// closed or went behind, the chat used last of those whose tab is in
    /// front is selected in its place. A chat with no tab here keeps the
    /// pane where it is.
    private func arrange() {
        guard let chat, let pane, let shown = chat.shown?.chatID, let holder = view(of: shown) else { return }
        if isFront(shown) {
            if pane.superview !== holder { holder.hold(pane) }
            placed = shown
            return
        }
        let front = frontChats
        guard let next = history.first(where: front.contains) ?? front.first else { return }
        chat.send(ChatTabsAction.select(next))
    }

    // MARK: ChatHost

    var window: NSWindow? { dock?.window }

    func setChat(_ view: NSView?) {
        if pane !== view {
            pane?.removeFromSuperview()
            pane = view
        }
        guard view != nil, let dock, let shown = chat?.shown?.chatID, self.view(of: shown) != nil else { return }
        // The controller showed another chat by itself (a link to a parent
        // chat): its tab comes in front, in the group of the pane.
        if shown != placed, !isFront(shown) {
            let group = placed.flatMap { dock.model.group(holding: Self.panelID($0))?.id }
            dock.change { $0.add(Self.panelID(shown), to: group) }
        }
        arrange()
    }

    /// The chat's tabs are not shown: the dock's tab is the title.
    func setHeaderCenter(_ view: NSView?, width: CGFloat) {}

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

/// The view of a chat's tab. While the tab holds the chat's pane, the pane
/// fills it. Else it shows the chat's title and a quiet "Click to show this
/// chat here", in the theme in front, and a click on it brings the pane.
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
