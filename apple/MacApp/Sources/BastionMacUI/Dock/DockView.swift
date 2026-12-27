import AppKit
import BastionKit

/// Where a dragged tab would land.
public enum DockDropTarget: Equatable, Sendable {
    /// Into the tab bar of a group, at this index.
    case tabs(group: String, index: Int)
    /// Into a group, at the end of its tabs.
    case center(String)
    /// Into a new group on this side of a group.
    case edge(String, DockEdge)
    /// Into a new group along this whole edge of the dock.
    case dockEdge(DockEdge)
}

/// The dock (card A905): the layout drawn as groups of tabs, the sashes
/// between them, and the drag of a tab from one place to another. It draws
/// what `model` holds and changes it only through the model's operations. It
/// holds every panel's view for the life of the dock, and draws again with
/// the new tokens each time the style changes.
@MainActor
public final class DockView: NSView {
    private struct TabDrag {
        let panel: String
        let source: String
        /// Where the pointer holds the tab, from the tab's top left.
        let grab: CGPoint
        let size: CGSize
        var target: DockDropTarget?
    }

    public private(set) var model: DockLayout
    public private(set) var tokens: StyleTokens
    /// Called after each change that the person made, so it can be saved.
    public var onChange: ((DockLayout) -> Void)?
    /// Card A907. Called with a panel whose tab the person used: a click on
    /// it, a drop of it, or "+" that opened it, after the change. Each owner
    /// of panels (the chat, the review: card A908) adds its own.
    var onUse: [(String) -> Void] = []
    /// Card A907. Called after the groups were placed again: the owner of a
    /// view that moves from panel to panel (the chat's pane) puts it back,
    /// and the review draws the drawers whose tab came in front (card A908).
    var onPlace: [() -> Void] = []
    public private(set) var placement = DockPlacement()
    /// Every panel, in the order given, then the files opened since (card
    /// A908): the "+" lists the closed ones so.
    public private(set) var panels: [DockPanel]
    private var byID: [String: DockPanel]
    /// What "Reset the layout" goes back to: the layout given at the start.
    /// Card A911: the app gives the one of each workspace it shows.
    var standard: DockLayout
    /// Card A913. What the "+" of a tab bar offers besides the closed tabs:
    /// a new chat and a new terminal. `nil` shows both off.
    var plusSource: DockPlusSource?
    /// Card A955. Opens the Dashboard's tab in the group with this id (its "+"), or brings the one tab forward.
    /// `nil`: the window has no Dashboard, and the "+" no item for it.
    var openDashboard: (@MainActor (String?) -> Void)?
    /// Card A913. How long a group chosen by "+" waits for its tab.
    static let expectedTabWait: TimeInterval = 5
    /// The clock of that wait, for tests.
    var now: () -> Date = Date.init
    private var expected: (group: String, at: Date, prefix: String?)?
    private let style: StyleModel
    private var groupViews: [String: DockGroupView] = [:]
    /// Card A979b. The scroll of each group's strip, kept while this dock lives.
    let strips = DockStripMemory()
    private let overlay = DockDropOverlay()
    private var emptyLayout: DialogButton?
    private var emptyNote: NSTextField?
    private var drag: TabDrag?
    private var sashDrag: (sash: DockSash, start: DockLayout, from: CGPoint)?
    private var pendingSash: DockSash?
    private var shownSash: DockSash?
    private var sashAreas: [NSTrackingArea] = []
    // Temporary visibility is per window and never alters the saved layout.
    private var hiddenGroups: Set<String> = []
    private var revealedBesideMax: Set<String> = []
    private(set) var openingChat: String?
    private var revealedWhileOpening: Set<String> = []

    // The app supplies its built-in sections. Standalone docks and
    // the Classic layout still arrange arbitrary panels.
    var workspaceTools: Set<String> = []
    var fixedPanels: Bool {
        !workspaceTools.isEmpty && AppearanceSettings.current.layout == .notion
    }

    func showOpeningChat(_ panel: String?) {
        guard openingChat != panel else { return }
        openingChat = panel
        revealedWhileOpening.removeAll()
        place()
    }

    /// `layout` is the first layout and the one "Reset the layout" goes back
    /// to. A tab whose panel is not in `panels` is closed.
    public init(panels: [DockPanel], layout: DockLayout, style: StyleModel) {
        self.panels = panels
        let byID = Dictionary(panels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.byID = byID
        self.style = style
        tokens = style.tokens
        standard = DockView.known(layout, in: byID)
        model = standard
        super.init(frame: .zero)
        addSubview(overlay)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override public var isFlipped: Bool { true }

    /// `layout` without the tabs of panels that this dock does not have.
    private static func known(_ layout: DockLayout, in panels: [String: DockPanel]) -> DockLayout {
        var layout = layout
        for id in layout.panels where panels[id] == nil { layout.close(id) }
        return layout
    }

    public func panel(_ id: String) -> DockPanel? {
        byID[id]
    }

    /// The panels with no tab, in the order of `panels`.
    public var closedPanels: [DockPanel] {
        let open = Set(model.panels)
        return panels.filter { !open.contains($0.id) }
    }

    /// The room of the groups: apart, they keep the gap from the window's
    /// edges too; flush, they meet the title bar on a line (as the web does).
    public var rootRect: CGRect {
        // The bars of the top groups are the window's top row: no line above them.
        if Quiet.on { return bounds }
        return tokens.flush
            ? CGRect(x: 0, y: DockMetrics.line, width: bounds.width, height: max(0, bounds.height - DockMetrics.line))
            : CGRect(x: tokens.gap, y: 0, width: max(0, bounds.width - tokens.gap * 2), height: max(0, bounds.height - tokens.gap))
    }

    // MARK: The quiet design
    /// The room that the window keeps at the start of the bar of the group at its top left: its three
    /// lights and the buttons beside them.
    var topLead: CGFloat = 0
    /// The room that the window keeps at the end of the bar of one group of the top row, for the state of
    /// the workspace and the buttons of the window's right side.
    var topTrail: (group: String, width: CGFloat)?
    /// What the bar of the overview says: the workspace and its project.
    var overviewTitle: (name: String, detail: String) = ("", "")
    /// The overview of the workspace, which covers what the tools' group shows until the owner opens one
    /// of its tabs. The window gives it; nil: the group shows its tabs as before.
    var overviewView: NSView?
    private(set) var showsOverview = true

    /// The group whose place the overview takes: the one of the review's tabs, when it holds only tools. The
    /// overview has no tabs, so a chat under it could not be reached at all.
    var overviewGroup: DockGroup? {
        guard Quiet.on, overviewView != nil, let group = model.group(holding: DockReviewHost.panelID(.changes)), !Self.holdsWork(group) else { return nil }
        return group
    }

    /// True for a group with a chat, an open file or a terminal among its tabs.
    static func holdsWork(_ group: DockGroup) -> Bool {
        group.tabs.contains { id in ["chat:", "file:", "term:"].contains { id.hasPrefix($0) } }
    }

    /// True while the overview covers the group `id`.
    func coversWithOverview(_ id: String) -> Bool {
        showsOverview && overviewGroup?.id == id
    }

    /// What the window keeps of the top row, and the overview's title: the groups lay their bars out again
    /// only when one of them changed.
    func setTopRow(lead: CGFloat, trail: (group: String, width: CGFloat)?, title: (name: String, detail: String)) {
        let same = lead == topLead && trail?.group == topTrail?.group && trail?.width == topTrail?.width && title == overviewTitle
        guard !same else { return }
        topLead = lead
        topTrail = trail
        overviewTitle = title
        place()
    }

    func setOverview(_ shown: Bool) {
        guard showsOverview != shown else { return }
        showsOverview = shown
        if overviewGroup != nil { place() }
    }

    /// The panel being dragged, if a drag is on.
    public var draggedPanel: String? { drag?.panel }
    /// Where the dragged tab would land now.
    public var dropTarget: DockDropTarget? { drag?.target }


    private func visiblePlacement() -> DockPlacement {
        var layout = model
        if !revealedBesideMax.isEmpty { layout.restore() }
        var hidden = hiddenGroups
        // Keep Setup alive and the saved layout intact. A deliberate reveal
        // wins, including when a late terminal changes the group's contents.
        if let openingChat, model.group(holding: openingChat)?.active == openingChat {
            for group in model.groups where !revealedWhileOpening.contains(group.id) {
                if workspaceTools.contains(group.active) || group.active.hasPrefix("term:") {
                    hidden.insert(group.id)
                }
            }
        }
        return layout.placement(in: rootRect, gap: tokens.groupGap, hidingGroups: hidden)
    }

    @discardableResult
    func setSidebarVisible(_ visible: Bool) -> Bool {
        setGroup(holding: DockWorkShell.panelID, visible: visible)
    }

    @discardableResult
    func toggleGroup(holding panel: String) -> Bool {
        guard let group = model.group(holding: panel) else { return false }
        return setGroup(holding: panel, visible: placement.rect(of: group.id) == nil)
    }

    /// Keep every tab in the model. In particular a terminal must never see
    /// its tab close just because the person hid the group.
    @discardableResult
    func setGroup(holding panel: String, visible: Bool) -> Bool {
        guard drag == nil, sashDrag == nil, renameField == nil,
            let group = model.group(holding: panel), model.groups.count > 1,
            (placement.rect(of: group.id) != nil) != visible
        else { return false }
        let previous = (hiddenGroups, revealedBesideMax, revealedWhileOpening)
        if visible {
            if openingChat != nil { revealedWhileOpening.insert(group.id) }
            hiddenGroups.remove(group.id)
            if let maximized = model.maximized, group.id != maximized {
                revealedBesideMax.insert(group.id)
            }
        } else {
            revealedBesideMax.remove(group.id)
            hiddenGroups.insert(group.id)
        }
        let proposed = visiblePlacement()
        guard !proposed.groups.isEmpty else {
            (hiddenGroups, revealedBesideMax, revealedWhileOpening) = previous
            return false
        }
        if let window, let focused = window.firstResponder as? NSView,
            let group = groupViews.first(where: { focused.isDescendant(of: $0.value) }),
            proposed.rect(of: group.key) == nil, !window.makeFirstResponder(nil)
        {
            (hiddenGroups, revealedBesideMax, revealedWhileOpening) = previous
            return false
        }
        place()
        return true
    }

    private func clearVisibility() {
        hiddenGroups.removeAll()
        revealedBesideMax.removeAll()
    }

    // MARK: Changes

    /// Applies one operation of the model, then draws and reports the result.
    public func change(_ body: (inout DockLayout) -> Void) {
        var next = model
        body(&next)
        guard next != model else { return }
        if !hiddenGroups.isEmpty || !revealedBesideMax.isEmpty {
            hiddenGroups = hiddenGroups.filter { id in
                guard let before = model.group(id), let after = next.group(id) else { return false }
                return before.active == after.active && before.tabs == after.tabs && next.maximized != id
            }
            if next.maximized != model.maximized {
                revealedBesideMax.removeAll()
            } else {
                revealedBesideMax = revealedBesideMax.filter { next.group($0) != nil }
            }
            if next.groups.count <= hiddenGroups.count { clearVisibility() }
        }
        if let target = expected, next.group(target.group) == nil { expected = nil }
        model = next
        place()
        onChange?(model)
    }

    /// Card A913. The next new tab (a chat or a terminal that "+" asked for)
    /// opens in the group `group`, in front: the web's `newChatGroup`. It is
    /// used once, and forgotten after `expectedTabWait` if no tab came.
    /// That makes it safe to keep in one place: it can only be taken by a
    /// tab that comes right after the press, and a tab that comes from
    /// elsewhere in those seconds lands in a group that the person just
    /// pointed at, which is no harm.
    func expectTab(in group: String) {
        expected = (group, now(), nil)
    }

    func expectTab(in group: String, matching prefix: String) {
        expected = (group, now(), prefix)
    }

    /// The host can report other tabs in the same update. Only one tab
    /// of the requested kind gets the destination of the last plus click.
    func takeExpectedTab(in added: [DockPanel]) -> (panel: String, group: String)? {
        guard let expected else { return nil }
        let match = added.first { panel in
            if let prefix = expected.prefix { return panel.id.hasPrefix(prefix) }
            return panel.id.hasPrefix(DockChatHost.panelID("")) || panel.id.hasPrefix(DockAppHost.terminalPanelID(""))
        }
        guard let match, let group = takeExpectedGroup() else { return nil }
        return (match.id, group)
    }

    /// Card A913. The group that `expectTab` kept, if it is still fresh and
    /// still there; forgotten by this call.
    func takeExpectedGroup() -> String? {
        defer { expected = nil }
        guard let expected, now().timeIntervalSince(expected.at) <= Self.expectedTabWait, model.group(expected.group) != nil else { return nil }
        return expected.group
    }

    /// Applies a change by which the person used the tab of `panel`, then
    /// tells `onUse`.
    func change(using panel: String, _ body: (inout DockLayout) -> Void) {
        // A tab of the tools' group that the person asked for shows under the overview's place.
        if overviewGroup?.tabs.contains(panel) == true { showsOverview = false }
        change(body)
        for use in onUse { use(panel) }
    }

    /// Card A908. Opens the tab of `panel` at the end of the group `group`
    /// (as `DockLayout.add` does when it is nil or gone), in front. A panel
    /// that the dock does not have yet is kept from now on, after the others.
    func open(_ panel: DockPanel, in group: String?) {
        if byID[panel.id] == nil {
            panels.append(panel)
            byID[panel.id] = panel
        }
        change { $0.add(panel.id, to: group) }
    }

    /// Card A908. Closes the tab of the panel `id` and forgets the panel: a
    /// file whose editor closed. The "+" does not list it.
    func remove(_ id: String) {
        change { $0.close(id) }
        panels.removeAll { $0.id == id }
        byID[id] = nil
    }

    /// Card A911. Keeps `panel` from now on, after the others, with no tab:
    /// a workspace that the app shows again, before its layout. A panel
    /// that the dock has already is replaced.
    func register(_ panel: DockPanel) {
        if byID[panel.id] == nil {
            panels.append(panel)
        } else if let index = panels.firstIndex(where: { $0.id == panel.id }) {
            panels[index] = panel
        }
        byID[panel.id] = panel
    }

    /// Card A911. Forgets the panel `id` and leaves the layout as it is: a
    /// workspace that the app leaves, whose next layout (`use`) has no tab
    /// for it. The "+" does not list it.
    func forget(_ id: String) {
        panels.removeAll { $0.id == id }
        byID[id] = nil
    }

    /// Card A911. The title of the panel `id` (a chat that the agent named):
    /// its tab is drawn again.
    func setTitle(_ title: String, of id: String) {
        guard let index = panels.firstIndex(where: { $0.id == id }), panels[index].title != title else { return }
        panels[index].title = title
        byID[id] = panels[index]
        if let group = model.group(holding: id), let view = groupViews[group.id] {
            view.update(group, tokens: tokens, front: byID[group.active]?.view)
        }
    }

    /// Card A908. The count or the name after the title of the panel `id`
    /// (the changed files, the checks that passed): its tab is drawn again.
    func setAside(_ aside: String?, of id: String) {
        guard let index = panels.firstIndex(where: { $0.id == id }), panels[index].aside != aside else { return }
        panels[index].aside = aside
        byID[id] = panels[index]
        if let group = model.group(holding: id), let view = groupViews[group.id] {
            view.update(group, tokens: tokens, front: byID[group.active]?.view)
        }
    }

    /// Card A925. The state of the chat of the panel `id` on its tab
    /// (`nil` and `.idle`: no mark): its tab is drawn again.
    func setMark(_ mark: AgentDot?, of id: String) {
        let mark = mark == .idle ? nil : mark
        guard let index = panels.firstIndex(where: { $0.id == id }), panels[index].mark != mark else { return }
        panels[index].mark = mark
        byID[id] = panels[index]
        if let group = model.group(holding: id), let view = groupViews[group.id] {
            view.update(group, tokens: tokens, front: byID[group.active]?.view)
        }
    }

    /// Shows `layout` in place of the one shown, without reporting it: a
    /// saved layout read at the start. Its tabs of unknown panels are closed,
    /// and a layout with no tab left changes nothing.
    public func use(_ layout: DockLayout) {
        // Standard group IDs repeat across workspaces.
        expected = nil
        let known = DockView.known(layout, in: byID)
        guard !known.groups.isEmpty else { return }
        clearVisibility()
        openingChat = nil
        revealedWhileOpening.removeAll()
        model = known
        place()
    }

    /// Goes back to the layout given at the start.
    public func reset() {
        expected = nil
        cancelDrag()
        clearVisibility()
        if model == standard { return place() }
        change { $0 = standard }
    }

    func toggleMaximize(_ group: String) {
        let maximize = model.maximized == nil || !revealedBesideMax.isEmpty || model.maximized.map(hiddenGroups.contains) == true
        revealedBesideMax.removeAll()
        if maximize, model.maximized == group { return place() }
        change { layout in
            if maximize { layout.maximize(group) } else { layout.restore() }
        }
    }

    // MARK: Renaming a tab (card A919)

    /// The title that the field of a tab starts with, `nil` for a tab that
    /// is not renamed here (only a chat's is). The owner of the panels sets it.
    var renameText: (String) -> String? = { _ in nil }
    /// Keeps the new title of the tab `panel`.
    var onRename: (_ panel: String, _ title: String) -> Void = { _, _ in }
    /// The field went away, with or without a new title.
    var onRenameEnded: () -> Void = {}
    /// The tab whose title the field holds, and the field.
    private(set) var renaming: String?
    private(set) var renameField: DockRenameField?

    func canRename(_ panel: String) -> Bool {
        renameText(panel) != nil
    }

    /// Shows the field over the tab of `panel`, with its title selected.
    func beginRename(_ panel: String) {
        endRename(commit: false)
        guard let text = renameText(panel) else { return }
        let field = DockRenameField(text: text, tokens: tokens)
        field.onEnd = { [weak self] commit in self?.endRename(commit: commit) }
        renaming = panel
        renameField = field
        placeRename()
        // A tab that is not on the screen has no field.
        guard renameField === field else { return }
        window?.makeFirstResponder(field.field)
        field.field.currentEditor()?.selectAll(nil)
    }

    /// Takes the field away. `commit`: its text is the new title, when it
    /// has one and it is another than before.
    func endRename(commit: Bool) {
        guard let panel = renaming, let field = renameField else { return }
        renaming = nil
        renameField = nil
        let title = field.text
        field.detach()
        field.removeFromSuperview()
        if commit, !title.isEmpty, title != field.start {
            onRename(panel, title)
        }
        onRenameEnded()
    }

    /// The field over its tab (`DockGroupView.renameRect`, card A979b: the
    /// one place the field is put, also as the tab's strip scrolls). A tab
    /// that went (closed, moved to another group, behind a maximized one)
    /// takes its field away and keeps the old title.
    private func placeRename() {
        guard let panel = renaming, let field = renameField else { return }
        guard let group = model.group(holding: panel), let view = groupViews[group.id], let index = group.tabs.firstIndex(of: panel),
            let rect = view.renameRect(index), field.superview == nil || field.superview === view
        else {
            endRename(commit: false)
            return
        }
        if field.superview == nil { view.addSubview(field) }
        field.frame = rect
        field.tokens = tokens
    }

    @objc private func styleChanged(_ note: Notification) {
        tokens = style.tokens
        place()
    }

    // MARK: Placing

    override public func layout() {
        super.layout()
        place()
    }

    /// An empty dock has no tab bar, so it has lost its last plus menu too.
    private func placeEmptyLayout() {
        guard model.root == nil, !Self.known(standard, in: byID).groups.isEmpty else {
            emptyNote?.removeFromSuperview()
            emptyLayout?.removeFromSuperview()
            emptyNote = nil
            emptyLayout = nil
            return
        }
        let title = "Open the usual layout"
        let button = emptyLayout ?? DialogButton()
        let text = emptyNote ?? shellLabel("Every tab is closed.", font: .systemFont(ofSize: DockMetrics.windowTitle), color: tokens.soft.color())
        if emptyLayout == nil {
            text.identifier = NSUserInterfaceItemIdentifier("dock.empty")
            button.identifier = NSUserInterfaceItemIdentifier("dock.empty.restore")
            button.setAccessibilityLabel(title)
            button.onPress = { [weak self, weak button] in
                guard let self, let button, emptyLayout === button, model.root == nil,
                    window?.attachedSheet == nil, (window?.contentView as? DockRootView)?.hasSheet != true else { return }
                let layout = Self.known(standard, in: byID)
                guard !layout.groups.isEmpty else { return }
                if layout == standard { reset() }
                else { change { $0 = layout } }
            }
            emptyNote = text
            emptyLayout = button
            addSubview(text, positioned: .below, relativeTo: overlay)
            addSubview(button, positioned: .below, relativeTo: overlay)
        }
        text.textColor = tokens.soft.color()
        button.show(title: title, style: .normal, enabled: true)
        let note = fittedSize(text)
        let width = min(rootRect.width, DialogButton.width(of: title))
        let top = (rootRect.midY - (note.height + DockMetrics.titleSpacing + SettingsMetrics.buttonHeight) / 2).rounded()
        text.frame = CGRect(x: (rootRect.midX - note.width / 2).rounded(), y: top, width: note.width, height: note.height)
        button.frame = CGRect(
            x: (rootRect.midX - width / 2).rounded(), y: text.frame.maxY + DockMetrics.titleSpacing,
            width: width, height: SettingsMetrics.buttonHeight)
    }

    private func place() {
        let next = visiblePlacement()
        let changed = placement.sashes != next.sashes
        placement = next
        if changed && sashDrag == nil { trackSashes() }
        let shown = Set(placement.groups.map(\.id))
        for (id, view) in groupViews where !shown.contains(id) {
            // A field that leaves the window ends its editing: it keeps nothing then.
            if renameField?.superview === view { endRename(commit: false) }
            view.show(nil)
            view.removeFromSuperview()
            groupViews[id] = nil
        }
        for placed in placement.groups {
            guard let group = model.group(placed.id) else { continue }
            let view =
                groupViews[placed.id]
                ?? {
                    let view = DockGroupView(group: group, tokens: tokens)
                    view.dock = self
                    addSubview(view, positioned: .below, relativeTo: overlay)
                    groupViews[placed.id] = view
                    return view
                }()
            view.frame = placed.rect
            view.update(group, tokens: tokens, front: byID[group.active]?.view)
        }
        placeEmptyLayout()
        overlay.frame = bounds
        overlay.tokens = tokens
        overlay.needsDisplay = true
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        placeRename()
        for placed in onPlace { placed() }
    }

    /// The tabs of the group `id`, in this view.
    public func tabRects(of id: String) -> [CGRect] {
        guard let view = groupViews[id] else { return [] }
        return view.tabRects.map { view.convert($0, to: self) }
    }

    /// The view of the group `id`, while it is shown.
    func groupView(_ id: String) -> DockGroupView? {
        groupViews[id]
    }

    // MARK: Drawing

    override public func draw(_ dirtyRect: NSRect) {
        defer { drawSash() }
        if tokens.flush {
            // The 1-point spaces between flush groups show the line.
            tokens.frame.color().setFill()
            bounds.fill()
            tokens.lineColor.setFill()
            bounds.fill(using: .sourceOver)
            return
        }
        tokens.window.color().setFill()
        bounds.fill()
        // The shadows under groups apart (the outer items of `panelShadow`).
        for placed in placement.groups {
            Depth.outer(tokens.panelShadow, of: placed.rect, radius: tokens.panelRadius, fill: tokens.window.color())
        }
    }

    // MARK: Sashes

    private func grabRect(_ sash: DockSash) -> CGRect {
        let row = sash.axis == .row
        let thin = row ? sash.rect.width : sash.rect.height
        let grow = max(0, DockMetrics.sashGrab - thin) / 2
        return sash.rect.insetBy(dx: row ? -grow : 0, dy: row ? 0 : -grow)
    }

    private func sash(at point: CGPoint) -> DockSash? {
        placement.sashes.first { grabRect($0).contains(point) }
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if bounds.contains(local), sash(at: local) != nil { return self }
        return super.hitTest(point)
    }

    override public func resetCursorRects() {
        for sash in placement.sashes {
            addCursorRect(grabRect(sash), cursor: sash.axis == .row ? .resizeLeftRight : .resizeUpDown)
        }
    }

    private func trackSashes() {
        clearSash()
        sashAreas.forEach(removeTrackingArea)
        sashAreas = placement.sashes.map { sash in
            let area = NSTrackingArea(rect: grabRect(sash), options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
            addTrackingArea(area)
            return area
        }
    }

    private func drawSash() {
        let handle: DockSash?
        if let moving = sashDrag?.sash {
            handle = placement.sashes.first { $0.path == moving.path && $0.index == moving.index && $0.axis == moving.axis }
        } else {
            handle = shownSash
        }
        guard let handle, drag == nil else { return }
        var line = handle.rect
        let thickness = DockMetrics.line
        if handle.axis == .row {
            line.origin.x = floor(line.midX - thickness / 2)
            line.size.width = thickness
        } else {
            line.origin.y = floor(line.midY - thickness / 2)
            line.size.height = thickness
        }
        tokens.faint.color().setFill()
        line.fill()
    }

    private func clearSash() {
        if pendingSash != nil {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(revealSash), object: nil)
            pendingSash = nil
        }
        if let shownSash {
            setNeedsDisplay(shownSash.rect)
            self.shownSash = nil
        }
    }

    @objc private func revealSash() {
        guard let sash = pendingSash else { return }
        pendingSash = nil
        guard window != nil, drag == nil, sashDrag == nil, !isHiddenOrHasHiddenAncestor,
              placement.sashes.contains(sash), visibleRect.intersects(sash.rect) else { return }
        shownSash = sash
        setNeedsDisplay(sash.rect)
    }

    override public func mouseEntered(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard drag == nil, sashDrag == nil, let sash = sash(at: point) else { return }
        clearSash()
        pendingSash = sash
        if Motion.moves {
            perform(#selector(revealSash), with: nil, afterDelay: DockMetrics.revealDuration)
        } else {
            revealSash()
        }
    }

    override public func mouseExited(with event: NSEvent) {
        clearSash()
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        clearSash()
        super.viewWillMove(toWindow: newWindow)
    }

    override public func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let sash = sash(at: point) else { return }
        clearSash()
        sashDrag = (sash, model, point)
        setNeedsDisplay(sash.rect)
    }

    override public func mouseDragged(with event: NSEvent) {
        guard let (sash, start, from) = sashDrag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let delta = sash.axis == .row ? point.x - from.x : point.y - from.y
        model = start.resized(sash, by: delta, hidingGroups: hiddenGroups)
        place()
    }

    override public func mouseUp(with event: NSEvent) {
        guard sashDrag != nil else { return }
        sashDrag = nil
        trackSashes()
        needsDisplay = true
        onChange?(model)
    }

    // MARK: Dragging a tab

    func beginDrag(panel: String, from group: String, grab: CGPoint, size: CGSize, at point: CGPoint) {
        clearSash()
        drag = TabDrag(panel: panel, source: group, grab: grab, size: size, target: nil)
        groupViews[group]?.needsDisplay = true
        moveDrag(to: point)
    }

    func moveDrag(to point: CGPoint) {
        guard var current = drag else { return }
        current.target = target(at: point, panel: current.panel, source: current.source)
        drag = current
        overlay.highlight = current.target.flatMap(highlight)
        overlay.ghost = byID[current.panel].map { ($0, CGRect(origin: CGPoint(x: point.x - current.grab.x, y: point.y - current.grab.y), size: current.size)) }
        overlay.needsDisplay = true
    }

    func endDrag(at point: CGPoint) {
        moveDrag(to: point)
        guard let done = drag else { return }
        cancelDrag()
        switch done.target {
        case .tabs(let group, let index): change(using: done.panel) { $0.move(done.panel, to: group, at: index) }
        case .center(let group): change(using: done.panel) { $0.move(done.panel, to: group, at: Int.max) }
        case .edge(let group, let edge): change(using: done.panel) { $0.move(done.panel, to: group, edge: edge) }
        case .dockEdge(let edge): change(using: done.panel) { $0.move(done.panel, toDockEdge: edge) }
        case nil: return
        }
    }

    func cancelDrag() {
        guard let source = drag?.source else { return }
        groupViews[source]?.needsDisplay = true
        drag = nil
        overlay.highlight = nil
        overlay.ghost = nil
        overlay.needsDisplay = true
    }

    /// In order: over the tabs or the "+" of a bar, into it before the tab
    /// under the pointer; in the band along an edge of the whole dock, a new
    /// group along that edge; over the rest of a bar, at its end; over a
    /// group, an edge zone splits it and the middle joins it. A target where
    /// a drop would change nothing is no target.
    private func target(at point: CGPoint, panel: String, source: String) -> DockDropTarget? {
        guard bounds.contains(point) else { return nil }
        let placed = placement.groups.first { $0.rect.contains(point) }
        if let placed, let view = groupViews[placed.id], let index = view.tabSlot(at: convert(point, to: view)) {
            return .tabs(group: placed.id, index: index)
        }
        if let edge = dockEdge(at: point), changes({ $0.move(panel, toDockEdge: edge) }) { return .dockEdge(edge) }
        guard let placed, let group = model.group(placed.id) else { return nil }
        let rect = placed.rect
        if point.y < rect.minY + tokens.tabBar { return .tabs(group: placed.id, index: group.tabs.count) }
        let own = placed.id == source
        let content = CGRect(x: rect.minX, y: rect.minY + tokens.tabBar, width: rect.width, height: rect.height - tokens.tabBar)
        let across = (point.x - content.minX) / content.width
        let down = (point.y - content.minY) / content.height
        let near = [(DockEdge.left, across), (.right, 1 - across), (.top, down), (.bottom, 1 - down)]
            .filter { $0.1 < DockMetrics.edgeZone }
            .min { $0.1 < $1.1 }
        if let edge = near?.0 { return own && group.tabs.count == 1 ? nil : .edge(placed.id, edge) }
        return own ? nil : .center(placed.id)
    }

    /// The edge of the whole dock whose band holds `point`, the nearest one
    /// when two do. The band reaches out over the gap at the window's edges.
    private func dockEdge(at point: CGPoint) -> DockEdge? {
        let root = rootRect
        let distances: [(DockEdge, CGFloat)] = [
            (.left, point.x - root.minX), (.right, root.maxX - point.x), (.top, point.y - root.minY), (.bottom, root.maxY - point.y),
        ]
        return distances.filter { $0.1 < DockMetrics.dockEdgeBand }.min { $0.1 < $1.1 }?.0
    }

    /// True when `body` would change the layout.
    private func changes(_ body: (inout DockLayout) -> Void) -> Bool {
        var next = model
        body(&next)
        return next != model
    }

    /// What lights up for a target, as Dockview shows it: the whole group to
    /// join it, the half on the side of an edge, the tab it goes before, or
    /// the band along the edge of the dock where the new group will go.
    public func highlight(for target: DockDropTarget) -> CGRect? {
        switch target {
        case .center(let id):
            return placement.rect(of: id)
        case .edge(let id, let edge):
            guard let rect = placement.rect(of: id) else { return nil }
            let half = CGSize(width: (rect.width / 2).rounded(), height: (rect.height / 2).rounded())
            switch edge {
            case .left: return CGRect(x: rect.minX, y: rect.minY, width: half.width, height: rect.height)
            case .right: return CGRect(x: rect.maxX - half.width, y: rect.minY, width: half.width, height: rect.height)
            case .top: return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: half.height)
            case .bottom: return CGRect(x: rect.minX, y: rect.maxY - half.height, width: rect.width, height: half.height)
            }
        case .tabs(let id, let index):
            let tabs = tabRects(of: id)
            if tabs.indices.contains(index) { return tabs[index] }
            guard let rect = placement.rect(of: id), let last = tabs.last else { return nil }
            // After the last tab: the rest of the bar.
            return CGRect(x: last.maxX, y: last.minY, width: max(0, rect.maxX - last.maxX - tokens.tabBlock), height: last.height)
        case .dockEdge(let edge):
            let root = rootRect
            let band = DockMetrics.dockEdgeBand
            switch edge {
            case .left: return CGRect(x: root.minX, y: root.minY, width: band, height: root.height)
            case .right: return CGRect(x: root.maxX - band, y: root.minY, width: band, height: root.height)
            case .top: return CGRect(x: root.minX, y: root.minY, width: root.width, height: band)
            case .bottom: return CGRect(x: root.minX, y: root.maxY - band, width: root.width, height: band)
            }
        }
    }
}

/// Drawn over the groups and never hit: the drop target and the dragged tab.
@MainActor
final class DockDropOverlay: NSView {
    var tokens = StyleTokens.of(Themes.all[0].id)
    var highlight: CGRect?
    var ghost: (panel: DockPanel, rect: CGRect)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if let highlight {
            let radius = min(DockMetrics.dropRadius, tokens.panelRadius)
            let shape = NSBezierPath(roundedRect: highlight.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            tokens.text.color(DockMetrics.dropFillAlpha).setFill()
            shape.fill()
            tokens.text.color(DockMetrics.dropBorderAlpha).setStroke()
            shape.lineWidth = DockMetrics.line
            shape.stroke()
        }
        guard let ghost else { return }
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.setAlpha(DockMetrics.ghostAlpha)
        context?.beginTransparencyLayer(auxiliaryInfo: nil)
        // It lifts off the dock as a card does (`cardShadow`).
        let radius = tokens.corner(tokens.spec.tabRadius, height: ghost.rect.height)
        Depth.outer(tokens.cardShadow, of: ghost.rect, radius: radius, fill: tokens.raised.color())
        DockTabArt(tokens: tokens).draw(
            ghost.panel, in: ghost.rect, front: true, hover: false, close: false, closeHover: false, surface: tokens.raised.color())
        Depth.inner(tokens.cardShadow, of: ghost.rect, radius: radius)
        context?.endTransparencyLayer()
        context?.restoreGState()
    }
}
