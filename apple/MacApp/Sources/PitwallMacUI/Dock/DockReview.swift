import AppKit
import PitwallKit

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
    private var sheet: NSView?
    /// The editor on the screen and the path of its file: its tab is `file:<path>`.
    private var cover: (view: NSView, path: String)?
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
        dock.change { $0.add(id, to: beside) }
        review?.render()
    }

    /// The colors of a new theme, which `Theme.style` holds already, for
    /// every body of a drawer and for the editor of the file's tab (card
    /// A916).
    func applyColors() {
        (cover?.view as? EditorView)?.applyColors()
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
        guard let cover else { return }
        self.cover = nil
        dock?.forget(Self.filePanelID(cover.path))
    }

    /// After each placing of the groups. A file whose tab the person closed
    /// closes its editor, and a drawer whose tab came in front is drawn.
    private func placed() {
        guard let dock, let review else { return }
        if let cover, dock.model.group(holding: Self.filePanelID(cover.path)) == nil {
            close(cover)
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
        guard let cover, cover.view === open.view else { return }
        bringForward(cover.path)
    }

    /// The tab of the open file comes in front, with the chats when it was closed.
    private func bringForward(_ path: String) {
        let id = Self.filePanelID(path)
        let group = home()
        dock?.change { $0.add(id, to: group) }
    }

    // MARK: ReviewHost

    var window: NSWindow? { dock?.window }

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
        guard let cover else { return }
        bringForward(cover.path)
        onShowFile?(cover.path)
    }

    /// The editor is the view of a tab `file:<path>`, titled with the name
    /// of the file and its glyph: with the chats, or where the file before
    /// it was. `nil`: the editor closed, and its tab goes.
    func setCover(_ view: NSView?, path: String?) {
        onRender?()
        guard let dock else { return }
        if let cover, cover.view === view { return }
        // Forgotten first: the placing that closes the old tab must not close this editor.
        let old = cover
        cover = nil
        let group = old.flatMap { dock.model.group(holding: Self.filePanelID($0.path))?.id }
        if let old { dock.remove(Self.filePanelID(old.path)) }
        guard let view, let path else { return }
        // An editor that waited with another workspace may have the colors of a theme before.
        (view as? EditorView)?.applyColors()
        cover = (view, path)
        var panel = DockPanel(id: Self.filePanelID(path), title: (path as NSString).lastPathComponent, isWork: true, view: tabView(view, path: path))
        panel.glyph = .file
        dock.open(panel, in: group ?? home())
        onShowFile?(path)
    }

    /// Card A1301. What a file's tab shows: an env file (`EnvFile.isEnvFile`) its `.env` view around the editor,
    /// which shows the editor alone for a binary file; every other file its editor.
    private func tabView(_ view: NSView, path: String) -> NSView {
        guard let editor = view as? EditorView, EnvFile.isEnvFile(path) else {
            envTab = nil
            return view
        }
        if let envTab, envTab.editor === editor, envTab.path == path { return envTab }
        let tab = EnvTab(editor: editor, path: path, review: review)
        envTab = tab
        return tab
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
