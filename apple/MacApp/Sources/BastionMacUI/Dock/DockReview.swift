import AppKit
import BastionKit

// Card A908. The review in the dock: the tabs Changes, Files and Checks
// hold the real views of the `ReviewController` (design 15's drawers), in
// the colors of the theme in front, several in front at once. A file that
// the review opens (design 15's editor over the chat) is a tab
// `file:<path>` with the chats, as the web does. The state of the workspace
// (the pull request) sits at the right of the title bar.

/// The dock as the window of the review. Each kind of drawer is a tab whose
/// view is a `DockReviewView`: the controller's view of that kind, or its
/// hint, moves into it and is never made again by the dock. The kinds whose
/// tab is in front of a group are the drawers that show: the controller
/// keeps their views up to date, and draws a kind again when its tab comes
/// in front.
@MainActor
final class DockReviewHost: ReviewHost {
    /// The drawers that have a tab in the fixture, in the order of the tabs.
    static let kinds: [DrawerKind] = [.changes, .files, .checks]
    /// The id of a drawer's panel in the dock: "changes", "files", "checks".
    static func panelID(_ kind: DrawerKind) -> String { kind.rawValue }
    /// The id of the panel of an open file.
    static func filePanelID(_ path: String) -> String { "file:\(path)" }

    /// The drawers that have a tab here, in the order of the tabs. Card
    /// A911: the app's dock has Tools too.
    let kinds: [DrawerKind]
    /// The view of each drawer's tab.
    let views: [DrawerKind: DockReviewView]
    /// The group of the chats, where a file opens (the web's "home"). `nil`:
    /// where `DockLayout.add` puts a new tab.
    var home: @MainActor () -> String? = { nil }
    private weak var dock: DockView?
    private weak var root: DockRootView?
    private weak var review: ReviewController?
    private typealias Cover = (view: NSView, path: String)
    private var covers: [Cover] = []
    private var syncing = false
    private(set) var keptOwner: ReviewController.Key?
    private var restoring = false
    private weak var previewBehind: EditorView?
    /// Card A1301. The `.env` view of the open file's tab, around its editor, when the file is an env file.
    private var envTab: EnvTab?
    /// The drawers whose tab was in front at the last placing of the groups.
    private var front: [DrawerKind] = []
    /// Every body that a drawer showed and that lives still: each takes
    /// the colors of a new theme, also one that waits behind its tab.
    private let bodies = NSHashTable<NSView>.weakObjects()
    /// The Changes view whose clicks open the file too.
    private weak var changesView: ChangesDrawerView?
    /// Card A922. A file showed in its tab (opened, or opened again): the
    /// command bar's "Recently opened".
    var onShowFile: (@MainActor (String) -> Void)?
    /// Card A922. The review drew again (it gives its editor at each render).
    var onRender: (@MainActor () -> Void)?

    /// Card A911. What Tools shows while the chat on the screen has no list
    /// of tools, as design 15's drawer says it.
    private lazy var toolsHint: DrawerHintView = {
        let hint = DrawerHintView()
        hint.show(text: DrawerKind.tools.emptyText, button: nil, action: nil)
        return hint
    }()

    init(style: StyleModel, kinds: [DrawerKind] = DockReviewHost.kinds) {
        self.kinds = kinds
        views = Dictionary(uniqueKeysWithValues: kinds.map { ($0, DockReviewView(style: style)) })
    }

    /// A tab for each drawer. The tools sit back on `frame`, as design 15's
    /// drawers sit on its `surface`.
    var panels: [DockPanel] {
        kinds.compactMap { kind in views[kind].map { DockPanel(id: Self.panelID(kind), title: kind.title, view: $0) } }
    }

    /// Joins the dock, its title bar and the controller, and draws the
    /// review once.
    func join(_ dock: DockView, root: DockRootView, review: ReviewController) {
        self.dock = dock
        self.root = root
        self.review = review
        dock.onPlace.append { [weak self] in self?.placed() }
        dock.onUse.append { [weak self] panel in
            guard let self, let active = self.covers.first(where: { Self.filePanelID($0.path).utf8.elementsEqual(panel.utf8) }),
                  self.dock?.model.group(holding: panel)?.active == panel else { return }
            self.review?.activateEditor(active.view)
            self.onShowFile?(active.path)
        }
        front = shownDrawers
        review.changed()
    }

    /// Opens the file at `path` as a tab with the chats, in front: a click
    /// on a changed file, a link of the chat.
    func open(_ path: String) {
        review?.openFile(path, line: nil)
    }

    /// Brings the tab of a drawer in front, opening it again beside the
    /// other drawers when it was closed (a hint's button, "Show the
    /// folder"), and draws the review.
    func show(_ kind: DrawerKind) {
        guard let dock, views[kind] != nil else { return }
        let id = Self.panelID(kind)
        let beside = kinds.lazy.compactMap { dock.model.group(holding: Self.panelID($0))?.id }.first
        dock.setGroup(holding: id, visible: true)
        dock.setOverview(false)
        dock.change { $0.add(id, to: beside) }
        review?.render()
    }

    /// The colors of a new theme, which `Theme.style` holds already, for
    /// every body of a drawer and for the editor of the file's tab (card
    /// A916).
    func applyColors() {
        for cover in covers { (cover.view as? EditorView)?.applyColors() }
        for view in views.values { view.needsLayout = true }
        for body in bodies.allObjects {
            switch body {
            case let files as FilesDrawerView: files.applyColors()
            case let changes as ChangesDrawerView: changes.applyColors()
            case let checks as ChecksDrawerView: checks.applyColors()
            case let hint as DrawerHintView: hint.applyColors()
            default: break
            }
        }
    }

    /// Card A911. The app shows another workspace: the tab of the open file
    /// goes with the old one, and its editor stays open in the review for
    /// when that workspace comes back (the review gives it again then). The
    /// next layout has no tab for it, which must not close the editor.
    func leaveWorkspace() {
        if !covers.isEmpty { fileTitleChanged() }
        for cover in covers { dock?.forget(Self.filePanelID(cover.path)) }
        covers.removeAll()
        envTab = nil
        keptOwner = nil
        restoring = false
        previewBehind = nil
    }

    /// Only live views that belonged to this layout may fill its file slots.
    /// In particular a path in a saved layout never opens a file.
    func restoreKept(_ layout: DockLayout, for owner: ReviewController.Key, explicitChat: Bool) -> Bool {
        guard let dock, let review, review.key == owner, covers.isEmpty else { return false }
        let sessions = review.editorTabs
        for session in sessions where review.canRestore(session, for: owner) {
            let id = Self.filePanelID(session.path)
            guard layout.panels.contains(where: { $0.utf8.elementsEqual(id.utf8) }) else { continue }
            let file: Cover = (session.view, session.path)
            covers.append(file)
            dock.register(filePanel(file, kept: true))
        }
        guard !covers.isEmpty else { return false }
        keptOwner = owner
        restoring = true
        if let preview = sessions.first(where: { !$0.kept }) {
            let id = Self.filePanelID(preview.path)
            if explicitChat || layout.group(holding: id)?.active != id { previewBehind = preview.view }
        }
        return true
    }

    /// A click inside a second visible editor does not use its tab.
    func editorFocused(_ panel: DockPanel) {
        guard !syncing, !restoring, let dock, let path = panel.filePath,
              let group = dock.model.group(holding: panel.id), group.active == panel.id,
              dock.placement.rect(of: group.id) != nil,
              let file = covers.first(where: { $0.path.utf8.elementsEqual(path.utf8) }),
              file.view === panel.view || file.view === (panel.view as? EnvTab)?.editor else { return }
        review?.activateEditor(file.view)
    }

    func fileTitleChanged() {
        root?.refreshFileTitle()
    }

    func presentsInTitle(_ view: EditorView, path: String) -> Bool {
        guard let dock, let group = dock.model.group(holding: Self.filePanelID(path)),
              let holder = dock.groupView(group.id), view.isDescendant(of: holder) else { return false }
        return presents(view, path: path)
    }

    /// A retained control from a hidden split must not navigate the current file.
    func presents(_ view: EditorView, path: String) -> Bool {
        let id = Self.filePanelID(path)
        guard !syncing, !restoring, let dock, let window = dock.window, view.window === window,
              !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty, root?.hasSheet == false,
              window.attachedSheet == nil, let group = dock.model.group(holding: id),
              dock.placement.rect(of: group.id) != nil, group.active.utf8.elementsEqual(id.utf8),
              let panel = dock.panel(id), panel.filePath?.utf8.elementsEqual(path.utf8) == true else { return false }
        return panel.view === view || (panel.view as? EnvTab)?.editor === view
    }

    /// After each placing of the groups. A file whose tab the person closed
    /// closes its editor, and a drawer whose tab came in front is drawn.
    private func placed() {
        guard !syncing, !restoring, let dock, let review else { return }
        if !covers.isEmpty { fileTitleChanged() }
        for cover in covers where dock.model.group(holding: Self.filePanelID(cover.path)) == nil {
            close(cover)
        }
        // Closing the source chat does not necessarily redraw the editor.
        for session in review.editorTabs {
            if let origin = session.chatOrigin, origin.title(in: review) == nil {
                session.chatOrigin = nil
                session.view.setChatReturn(nil)
            }
        }
        if let active = covers.first(where: { cover in
            let id = Self.filePanelID(cover.path)
            return dock.model.group(holding: id)?.active == id
        }) {
            review.activateEditor(active.view)
        }
        let now = shownDrawers
        guard now != front else { return }
        front = now
        review.render()
    }

    /// The tab of the file was closed: its editor closes as the editor's own
    /// close button closes it. With text not saved the person is asked
    /// first, and on "Keep editing" the editor and its tab stay.
    private func close(_ open: (view: NSView, path: String)) {
        (open.view as? EditorView)?.onAction?(.close)
        guard covers.contains(where: { $0.view === open.view }) else { return }
        bringForward(open.path)
    }

    /// The tab of the open file comes in front, with the chats when it was closed.
    private func bringForward(_ path: String) {
        let id = Self.filePanelID(path)
        let group = home()
        dock?.setGroup(holding: id, visible: true)
        dock?.change { $0.add(id, to: group) }
    }

    // MARK: ReviewHost

    func setHeaderRight(_ view: NSView?, width: CGFloat) {
        root?.setHeaderRight(view, width: width)
    }

    /// The count on the tab of Changes, as the web's "Changes 3". Set at
    /// each render: the tab of Checks takes the web's "3/5" then too.
    var changesCount = 0 {
        didSet { showCounts() }
    }

    private func showCounts() {
        guard let dock else { return }
        dock.setAside(changesCount > 0 ? "\(changesCount)" : nil, of: Self.panelID(.changes))
        let pullRequest = review?.git.flatMap { $0.hasPullRequest ? $0.pullRequest : nil }
        let checks = pullRequest.flatMap { $0.checks.isEmpty ? nil : "\($0.checksPassed)/\($0.checks.count)" }
        dock.setAside(checks, of: Self.panelID(.checks))
    }

    /// The drawers whose tab is in front of a group on the screen.
    var shownDrawers: [DrawerKind] {
        guard let dock else { return [] }
        return kinds.filter { views[$0]?.superview?.superview === dock }
    }

    func setDrawerBody(_ view: NSView?, of kind: DrawerKind) {
        guard let holder = views[kind] else { return }
        if let changes = view as? ChangesDrawerView, changes !== changesView {
            changesView = changes
            let select = changes.onAction
            changes.onAction = { [weak self] action in
                select?(action)
                // As the web does: a click on a changed file also opens it, as a tab with the chats.
                if case .select(let path) = action { self?.open(path) }
            }
        }
        let body = view ?? (kind == .tools ? toolsHint : nil)
        if let body { bodies.add(body) }
        holder.hold(body)
    }

    /// A file opened again: its tab comes in front, with the chats when it
    /// was closed. (Card A920: the review gives the line of a click on the
    /// diff to the editor itself, card A917's rule.)
    func showCover() {
        guard let cover = covers.first else { return }
        bringForward(cover.path)
        onShowFile?(cover.path)
    }

    /// The editor is the view of a tab `file:<path>`, titled with the name
    /// of the file and its glyph: with the chats, or where the file before
    /// it was. `nil`: the editor closed, and its tab goes.
    func setCover(_ view: NSView?, path: String?) {
        onRender?()
        guard let dock, !syncing else { return }
        if view != nil || !covers.isEmpty { fileTitleChanged() }
        // The layout is first placed without the replaceable preview.
        // Its temporary front file must not enter history or trigger a poll.
        defer {
            if restoring {
                restoring = false
                placed()
            }
        }
        let sessions = review?.editorTabs ?? []
        let next: [Cover]
        if let view, let path {
            next = sessions.first?.view === view ? sessions.map { ($0.view, $0.path) } : [(view, path)]
        } else {
            next = []
        }
        for session in sessions where session.kept {
            dock.setAside("Kept", of: Self.filePanelID(session.path))
        }
        keptOwner = sessions.first(where: { $0.kept })?.key
        guard !covers.elementsEqual(next, by: { $0.view === $1.view }) else { return }
        // A tab placed during reconciliation is not an owner close. Register
        // all the retained views before bringing the current one forward.
        syncing = true
        defer { syncing = false }
        let old = covers
        covers = next
        let retained = Set(next.map { ObjectIdentifier($0.view) })
        let previous = Set(old.map { ObjectIdentifier($0.view) })
        var group: String?
        for prior in old where !retained.contains(ObjectIdentifier(prior.view)) {
            let id = Self.filePanelID(prior.path)
            group = dock.model.group(holding: id)?.id
            if envTab?.editor === prior.view { envTab = nil }
            dock.remove(id)
        }
        for file in next.reversed() where !previous.contains(ObjectIdentifier(file.view)) {
            let kept = sessions.first(where: { $0.view === file.view })?.kept == true
            let panel = filePanel(file, kept: kept)
            if file.view === previewBehind, let target = home(), let front = dock.model.group(target)?.active {
                dock.register(panel)
                dock.change {
                    $0.add(panel.id, to: target)
                    $0.activate(front)
                }
                continue
            }
            dock.open(panel, in: group ?? home())
            if view === file.view { onShowFile?(file.path) }
        }
        previewBehind = nil
    }

    private func filePanel(_ file: Cover, kept: Bool) -> DockPanel {
        let path = file.path
        (file.view as? EditorView)?.applyColors()
        var panel = DockPanel(id: Self.filePanelID(path), title: (path as NSString).lastPathComponent,
                              aside: kept ? "Kept" : nil, isWork: true, view: tabView(file.view, path: path))
        panel.glyph = .file
        panel.filePath = path
        return panel
    }

    /// Card A1301. What a file's tab shows: an env file (`EnvFile.isEnvFile`) its `.env` view around the editor,
    /// which shows the editor alone for a binary file; every other file its editor.
    private func tabView(_ view: NSView, path: String) -> NSView {
        guard let editor = view as? EditorView, EnvFile.isEnvFile(path) else {
            return view
        }
        if let envTab, envTab.editor === editor, envTab.path == path { return envTab }
        let tab = EnvTab(editor: editor, path: path, review: review)
        envTab = tab
        return tab
    }
}

/// The view of a drawer's tab: it holds the body that the review gives for
/// that drawer (its real view, or a hint that says why there is none). The
/// body starts as far under the tab bar as a tab stands from the bar's foot
/// (`tabBlock`), so the first row does not touch the bar.
@MainActor
final class DockReviewView: NSView {
    /// The body on the screen in this tab.
    private(set) var body: NSView?
    private let style: StyleModel

    init(style: StyleModel) {
        self.style = style
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The room of the body. Card A915: the filter of Files has a ground
    /// of its own, so it stands at least as far under the bar as the tree
    /// stands under it, also where the tabs sit flush on the bar's line.
    var bodyRect: CGRect {
        let block = body is FilesDrawerView ? max(style.tokens.tabBlock, Theme.Review.filterBottom) : style.tokens.tabBlock
        let top = min(block, bounds.height)
        return CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
    }

    func hold(_ view: NSView?) {
        guard body !== view else { return }
        if body?.superview === self { body?.removeFromSuperview() }
        body = view
        guard let view else { return }
        view.frame = bodyRect
        addSubview(view)
    }

    override func layout() {
        super.layout()
        body?.frame = bodyRect
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        body?.frame = bodyRect
    }
}
