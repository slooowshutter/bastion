import AppKit
import PitwallKit
import QuartzCore

// Card A22. The chat tabs in the center of the header: one pill for each
// chat of the workspace, with the state dot of its agent, and "+". Every
// size, font and color is in `Theme.Chat` and `Theme.Color`.

/// One chat of the workspace, as a tab.
public struct ChatTab: Equatable, Sendable, Identifiable {
    /// The `chat_id`.
    public var id: String
    /// `Chat.title`. Empty: the tab shows "New chat".
    public var title: String
    /// From `AgentDot.of(chat:seenSeq:lastTurnFailed:)`.
    public var dot: AgentDot
    /// How deep a nested chat sits under its parent, from
    /// `NestedRuns.ordered` (CONTRACTS-4.md 11.6). 0: a chat of the owner.
    public var depth: Int
    /// A nested chat whose parent is not in the list: its tooltip says
    /// "Started by another chat".
    public var orphan: Bool

    public init(id: String, title: String, dot: AgentDot, depth: Int = 0, orphan: Bool = false) {
        self.id = id
        self.title = title
        self.dot = dot
        self.depth = depth
        self.orphan = orphan
    }
}

/// What the owner did in the tabs.
public enum ChatTabsAction: Equatable, Sendable {
    /// A click on a tab.
    case select(String)
    /// A click on "+".
    case new
    /// A double click on a tab: its owner shows a field for the new title.
    case rename(String)
    /// Card A37. A click on the arrow of "+": its owner asks `check_agent`
    /// and opens `AgentMenu` under `agentMenuAnchor`.
    case agentMenu
}

/// The identifiers of the views of the tabs: `view.identifier?.rawValue`.
public enum ChatTabsID {
    /// The pill of a tab: an `NSControl`.
    public static func tab(_ id: String) -> String { "chatTabs.tab.\(id)" }
    /// The title of a tab: an `NSTextField` that is a label.
    public static func title(_ id: String) -> String { "chatTabs.title.\(id)" }
    /// The state dot of a tab.
    public static func dot(_ id: String) -> String { "chatTabs.dot.\(id)" }
    /// The mark of a nested chat before its title.
    public static func nested(_ id: String) -> String { "chatTabs.nested.\(id)" }
    /// "+": an `NSControl`.
    public static let add = "chatTabs.new"
    /// Card A37. The arrow of "+" that opens the agent menu: an `NSControl`.
    public static let agentMenu = "chatTabs.agentMenu"
}

/// The color of a state dot, or nil for `.idle` (no dot view).
@MainActor
private func dotColor(_ dot: AgentDot) -> NSColor? {
    switch dot {
    case .needsYou: Theme.Color.orange
    case .working: Theme.Color.amber
    case .error: Theme.Color.del
    case .unread: Theme.Color.blue
    case .idle: nil
    }
}

/// One tab: the pill, its title and its state dot.
@MainActor
private final class ChatTabButton: ShellButton {
    let chatID: String

    var onRename: (@MainActor () -> Void)?

    private let titleField = NSTextField(labelWithString: "")
    private let dotView = NSView()
    private let nestedMark = NSImageView()
    private var depth = 0
    private var tracking: NSTrackingArea?
    private var isSelected = false
    private var pointerInside = false

    init(chatID: String) {
        self.chatID = chatID
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChatTabsID.tab(chatID))
        layer?.cornerRadius = Theme.Chat.tabRadius
        titleField.font = Theme.Font.ui(Theme.Chat.tabTitleSize)
        titleField.maximumNumberOfLines = 1
        titleField.usesSingleLineMode = true
        titleField.lineBreakMode = .byTruncatingTail
        titleField.identifier = NSUserInterfaceItemIdentifier(ChatTabsID.title(chatID))
        addSubview(titleField)
        nestedMark.identifier = NSUserInterfaceItemIdentifier(ChatTabsID.nested(chatID))
        nestedMark.image = NSImage(systemSymbolName: "arrow.turn.down.right", accessibilityDescription: "Nested chat")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Chat.tabTitleSize, weight: .regular))
        nestedMark.contentTintColor = Theme.Color.mute
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChatTabButton is made in code")
    }

    func configure(title: String, dot: AgentDot, selected: Bool, depth: Int, orphan: Bool) {
        titleField.stringValue = title.isEmpty ? "New chat" : title
        self.depth = depth
        if depth > 0 {
            if nestedMark.superview == nil { addSubview(nestedMark) }
        } else {
            nestedMark.removeFromSuperview()
        }
        toolTip = orphan ? "Started by another chat" : nil
        isSelected = selected
        applyTitleColor()
        layer?.backgroundColor = selected ? Theme.Color.raised.cgColor : nil

        let color = dotColor(dot)
        if let color {
            if dotView.superview == nil { addSubview(dotView) }
            dotView.identifier = NSUserInterfaceItemIdentifier(ChatTabsID.dot(chatID))
            dotView.toolTip = dot.label
            dotView.wantsLayer = true
            dotView.layer?.backgroundColor = color.cgColor
            dotView.layer?.cornerRadius = Theme.Chat.tabDot / 2
            if dot == .working {
                pulse()
            } else {
                dotView.layer?.removeAnimation(forKey: "pulse")
            }
        } else {
            dotView.removeFromSuperview()
        }
    }

    /// The width of the tab: the sum of its padding and its parts.
    func measuredWidth() -> CGFloat {
        var width = Theme.Chat.tabPaddingX + indent() + titleWidth() + Theme.Chat.tabPaddingX
        if dotView.superview != nil { width += Theme.Chat.tabInnerGap + Theme.Chat.tabDot }
        return width
    }

    /// The space before the title of a nested chat: one `tabInnerGap` for
    /// each level above the first, then the mark and a `tabInnerGap`.
    private func indent() -> CGFloat {
        guard depth > 0 else { return 0 }
        return CGFloat(depth - 1) * Theme.Chat.tabInnerGap + markWidth() + Theme.Chat.tabInnerGap
    }

    private func markWidth() -> CGFloat {
        ceil(nestedMark.image?.size.width ?? Theme.Chat.tabTitleSize)
    }

    private func titleWidth() -> CGFloat {
        min(fittedSize(titleField).width, Theme.Chat.tabTitleMaxWidth)
    }

    private func applyTitleColor() {
        titleField.textColor = isSelected || pointerInside ? Theme.Color.text : Theme.Color.mute
    }

    /// The working dot fades between full and 35 percent, 1.6 seconds a round.
    private func pulse() {
        guard let layer = dotView.layer, layer.animation(forKey: "pulse") == nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1.0
        animation.toValue = 0.35
        animation.duration = 0.8
        animation.autoreverses = true
        animation.repeatCount = .infinity
        layer.add(animation, forKey: "pulse")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        applyTitleColor()
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        applyTitleColor()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onRename?()
            return
        }
        super.mouseDown(with: event)
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let titleSize = fittedSize(titleField)
        let titleX = Theme.Chat.tabPaddingX + indent()
        if depth > 0 {
            let markSize = nestedMark.image?.size ?? NSSize(width: Theme.Chat.tabTitleSize, height: Theme.Chat.tabTitleSize)
            nestedMark.frame = NSRect(
                x: titleX - Theme.Chat.tabInnerGap - markWidth(), y: (height - markSize.height) / 2, width: markWidth(), height: markSize.height)
        }
        titleField.frame = NSRect(x: titleX, y: (height - titleSize.height) / 2, width: titleWidth(), height: titleSize.height)
        guard dotView.superview != nil else { return }
        let dotX = titleX + titleWidth() + Theme.Chat.tabInnerGap
        dotView.frame = NSRect(x: dotX, y: (height - Theme.Chat.tabDot) / 2, width: Theme.Chat.tabDot, height: Theme.Chat.tabDot)
    }
}

/// "+": a round control with the `plus` symbol, washed under the pointer.
@MainActor
private final class ChatAddButton: ShellButton {
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChatTabsID.add)
        toolTip = "New chat"
        setSymbol("plus", size: Theme.Chat.tabAddIcon, color: Theme.Color.mute)
        layer?.cornerRadius = Theme.Chat.tabAddButton / 2
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChatAddButton is made in code")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }
}

/// The arrow after "+" that opens the agent menu (card A37): a round-cornered
/// control with the `chevron.down` symbol, washed under the pointer.
@MainActor
private final class ChatAgentArrowButton: ShellButton {
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChatTabsID.agentMenu)
        toolTip = "New chat with another agent"
        setSymbol("chevron.down", size: Theme.Chat.tabAgentArrowIcon, color: Theme.Color.mute)
        layer?.cornerRadius = Theme.Chat.tabAgentArrowRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChatAgentArrowButton is made in code")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }
}

/// The chat tabs.
///
/// The view is "dumb": a click sends an action through `onAction` and
/// changes nothing. Its owner (card A23) sets the new `tabs` and
/// `selectedID`. The view draws nothing behind itself: the header shows
/// through. It lays out with no window on the screen.
///
/// A label of one line is as wide as its `fittingSize`: its
/// `intrinsicContentSize` is some points too narrow, and the text is then cut.
///
/// **The layout.** The tabs are in one row from the left edge, in the
/// order of `tabs`, `tabGap` apart, centered in the height of the view.
/// `tabGap` after the last tab comes "+". When the view is narrower than
/// `fittingWidth`, "+" stays at the right edge of the view, and the tabs
/// scroll sideways in the space at its left (`tabGap` before "+"), with no
/// scroller shown. After each change of `tabs`, of `selectedID` or of the
/// size, the selected tab is scrolled into that space, whole.
///
/// **A tab** is a control with the identifier `ChatTabsID.tab(id)`:
/// `tabHeight` high, round at both ends (`tabRadius`), with `tabPaddingX`
/// at each side. Inside it: the title, a label with the identifier
/// `ChatTabsID.title(id)` in `Theme.Font.ui(tabTitleSize)`, on one line, at
/// most `tabTitleMaxWidth` wide, cut with "…" at its end
/// (`lineBreakMode` `.byTruncatingTail`). An empty title shows "New chat".
/// Then, when `dot` is not `.idle`: `tabInnerGap` and the state dot, a
/// round view of `tabDot` with the identifier `ChatTabsID.dot(id)`. Its
/// layer has the color as `backgroundColor`: `.needsYou` `orange`,
/// `.working` `amber`, `.error` `del`, `.unread` `blue`. A `.working` dot
/// pulses as the working dot of the rail does (`RailRowButton` in
/// `Shell/ShellControls.swift`): a `CABasicAnimation` of the opacity of its
/// layer from 1 to 0.35 in 0.8 seconds, with `autoreverses` and no end,
/// under the key "pulse". The tooltip of the dot is `dot.label`. An `.idle`
/// tab has no dot view.
///
/// **A nested chat** (`depth` above 0, CONTRACTS-4.md 11.6) comes right
/// after its parent (its owner orders the tabs with `NestedRuns.ordered`).
/// Before its title: `tabInnerGap` for each level above the first, the SF
/// Symbol `arrow.turn.down.right` of `tabTitleSize` in `mute` with the
/// identifier `ChatTabsID.nested(id)`, and `tabInnerGap`. An `orphan` tab
/// has the tooltip "Started by another chat".
///
/// The selected tab has `raised` behind it and its title in `text`. Every
/// other tab has nothing behind it and its title in `mute`, and in `text`
/// while the pointer is over it.
///
/// A click on a tab sends `.select(id)`, also on the selected one. A
/// double click sends `.rename(id)` after the `.select(id)` of its first
/// click: the tab overrides `mouseDown(with:)`, and for an event with a
/// `clickCount` of 2 it sends `.rename(id)` and returns without calling
/// `super`.
///
/// **"+"** is a control with the identifier `ChatTabsID.add`: round,
/// `tabAddButton` wide, with the SF Symbol `plus` of `tabAddIcon` in
/// `mute`, and `Theme.Color.hoverWash` behind it while the pointer is over
/// it. Its tooltip is "New chat". A click sends `.new`.
///
/// **The agent menu (card A37).** While `showsAgentMenu` is true, an arrow
/// stands right after "+", with no gap: a control with the identifier
/// `ChatTabsID.agentMenu`, `tabAgentArrowWidth` wide and `tabAddButton`
/// high, centered in the height of the view like "+", with the SF Symbol
/// `chevron.down` of `tabAgentArrowIcon` in `mute`, centered in it, and
/// `Theme.Color.hoverWash` behind it while the pointer is over it (corners
/// of `tabAgentArrowRadius`). Its tooltip is "New chat with another
/// agent". A click sends `.agentMenu`. `fittingWidth` then counts
/// `tabAgentArrowWidth` more, and when the view is narrower, "+" and the
/// arrow stay together at the right edge (the arrow at the edge, "+" just
/// before it) and the tabs scroll in the space at their left, `tabGap`
/// before "+". While `showsAgentMenu` is false the view is exactly as
/// above: no arrow, and every place and width as before.
@MainActor
public final class ChatTabsView: NSView {
    private var storedTabs: [ChatTab]
    private var storedSelectedID: String?

    private let scrollView = NSScrollView()
    private let documentView = FlippedView()
    private let addButton = ChatAddButton()
    private let agentArrow = ChatAgentArrowButton()
    private var tabButtons: [ChatTabButton] = []

    /// The chats of the workspace, in their order.
    public var tabs: [ChatTab] {
        get { storedTabs }
        set {
            storedTabs = newValue
            rebuild()
            needsLayout = true
            invalidateIntrinsicContentSize()
        }
    }

    /// The `id` of the tab of the chat that is shown. `nil`, or an ID that
    /// no tab has: no tab is selected.
    public var selectedID: String? {
        get { storedSelectedID }
        set {
            storedSelectedID = newValue
            applySelection()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (ChatTabsAction) -> Void)?

    /// Card A37. Shows the arrow of the agent menu after "+". False when
    /// the view is made. A new value lays the view out again.
    public var showsAgentMenu: Bool {
        get { agentArrow.superview != nil }
        set {
            guard newValue != showsAgentMenu else { return }
            if newValue {
                addSubview(agentArrow)
            } else {
                agentArrow.removeFromSuperview()
            }
            needsLayout = true
            invalidateIntrinsicContentSize()
        }
    }

    /// Card A37. The arrow, for the owner to open `AgentMenu` under it.
    /// `nil` while `showsAgentMenu` is false.
    public var agentMenuAnchor: NSView? {
        showsAgentMenu ? agentArrow : nil
    }

    public init(tabs: [ChatTab], selectedID: String?) {
        storedTabs = tabs
        storedSelectedID = selectedID
        super.init(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = documentView
        addSubview(scrollView)
        addButton.onClick = { [weak self] in self?.onAction?(.new) }
        addSubview(addButton)
        agentArrow.onClick = { [weak self] in self?.onAction?(.agentMenu) }
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChatTabsView is made in code")
    }

    public override var isFlipped: Bool { true }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: fittingWidth, height: Theme.Chat.tabHeight)
    }

    private func rebuild() {
        for button in tabButtons { button.removeFromSuperview() }
        tabButtons = []
        for tab in storedTabs {
            let button = ChatTabButton(chatID: tab.id)
            button.onClick = { [weak self] in self?.onAction?(.select(tab.id)) }
            button.onRename = { [weak self] in self?.onAction?(.rename(tab.id)) }
            documentView.addSubview(button)
            tabButtons.append(button)
        }
        applySelection()
    }

    private func applySelection() {
        for (index, button) in tabButtons.enumerated() {
            let tab = storedTabs[index]
            button.configure(title: tab.title, dot: tab.dot, selected: tab.id == storedSelectedID, depth: tab.depth, orphan: tab.orphan)
        }
    }

    /// The extent of the tabs alone, gaps between them included. No gap
    /// after the last one.
    private func tabsExtent() -> CGFloat {
        var width: CGFloat = 0
        for (index, button) in tabButtons.enumerated() {
            if index > 0 { width += Theme.Chat.tabGap }
            width += button.measuredWidth()
        }
        return width
    }

    /// The width of "+" and, with the agent menu, its arrow.
    private var addWidth: CGFloat {
        Theme.Chat.tabAddButton + (showsAgentMenu ? Theme.Chat.tabAgentArrowWidth : 0)
    }

    /// The width that shows every tab and "+" with nothing scrolled.
    public var fittingWidth: CGFloat {
        tabsExtent() + (tabButtons.isEmpty ? 0 : Theme.Chat.tabGap) + addWidth
    }

    public override func layout() {
        super.layout()
        let height = bounds.height
        let content = tabsExtent()
        let arrowWidth = showsAgentMenu ? Theme.Chat.tabAgentArrowWidth : 0
        let needed = content + (tabButtons.isEmpty ? 0 : Theme.Chat.tabGap) + addWidth
        let avail: CGFloat
        let addX: CGFloat
        if bounds.width >= needed {
            avail = content
            addX = tabButtons.isEmpty ? 0 : content + Theme.Chat.tabGap
        } else {
            avail = max(0, bounds.width - Theme.Chat.tabGap - addWidth)
            addX = max(0, bounds.width - addWidth)
        }
        if showsAgentMenu {
            agentArrow.frame = NSRect(
                x: addX + Theme.Chat.tabAddButton,
                y: (height - Theme.Chat.tabAddButton) / 2,
                width: arrowWidth,
                height: Theme.Chat.tabAddButton
            )
        }

        scrollView.frame = NSRect(x: 0, y: 0, width: avail, height: height)
        addButton.frame = NSRect(
            x: addX,
            y: (height - Theme.Chat.tabAddButton) / 2,
            width: Theme.Chat.tabAddButton,
            height: Theme.Chat.tabAddButton
        )
        documentView.frame = NSRect(x: 0, y: 0, width: max(content, avail), height: height)

        var x: CGFloat = 0
        for button in tabButtons {
            let width = button.measuredWidth()
            button.frame = NSRect(x: x, y: 0, width: width, height: height)
            x += width + Theme.Chat.tabGap
        }

        scrollView.layoutSubtreeIfNeeded()
        let offset = selectedOffset(avail: avail, content: content)
        if abs(scrollView.contentView.bounds.origin.x - offset) > 0.5 {
            scrollView.contentView.scroll(to: NSPoint(x: offset, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func selectedOffset(avail: CGFloat, content: CGFloat) -> CGFloat {
        guard let id = storedSelectedID, let index = tabButtons.firstIndex(where: { $0.chatID == id }) else { return 0 }
        var x: CGFloat = 0
        for i in 0..<index { x += tabButtons[i].measuredWidth() + Theme.Chat.tabGap }
        let width = tabButtons[index].measuredWidth()
        var offset = x
        if x + width > avail { offset = x + width - avail }
        return min(max(0, offset), max(0, content - avail))
    }
}
