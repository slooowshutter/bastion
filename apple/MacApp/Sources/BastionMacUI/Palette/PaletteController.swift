import AppKit
import BastionKit

// Card A922. The command bar of the dock window, as the web's
// `CommandPalette` and `PaletteLayer` (testing-ui/app/variants/v11-palette.tsx):
// ⌘P finds a file of the selected workspace, and typed first `>` runs a
// command or changes a setting, `:` goes to a line of the file in front,
// `@` to a symbol of it, and `?` lists these. The bar is a view over the
// dock window's content, never a window of its own: the dock window stays
// the key window, and the keyboard goes back where it was when it closes.

/// The command bar of one dock window: what it shows and what it does.
@MainActor
public final class PaletteController: NSObject, NSTextFieldDelegate {
    weak var owner: DockWindowController?
    let style: StyleModel
    /// Reads and sets the rows of the Settings window, on the theme in front.
    lazy var settings = SettingsModel(style: style)
    /// Card A956. The pages whose rows the bar lists, as the Settings window has them: each built page's rows
    /// show as "Category: Label", so a page built later shows with no change here. A test gives its own groups.
    var settingsGroups = SettingsPage.groups {
        didSet { pageModel = nil }
    }
    var pageModel: SettingsModel? {
        didSet {
            // Retire the old store's live override before another page can replace it.
            if oldValue !== pageModel, case .pick(let pick) = step, pick.previews { back() }
        }
    }
    /// Card A956. Opens the Settings window at a page for one of its rows (the page and the row's id). `nil`: the
    /// app's Settings window. A test records it instead, so no window comes on the screen.
    var openSettingsPage: (@MainActor (_ page: SettingsPageID, _ rowID: String) -> Void)?

    /// What the field holds.
    private(set) var text = ""
    /// The step the bar is at: its first, or a list or a value of a setting.
    private(set) var step: PaletteStep = .root
    /// The row the arrows moved to; `selected` keeps it inside the rows.
    private(set) var index = 0
    /// The rows, or a note in their place, for the step and the text.
    private(set) var items: [PaletteItem] = []
    private(set) var note: String?
    /// The commands used last, newest first: "Recently used" (this run).
    var recentCommands: [String] { didSet { defaults?.set(recentCommands, forKey: Self.commandsKey) } }
    /// The files opened in each workspace (`recentKey`), newest first.
    var recentFiles: [String: [String]] { didSet { defaults?.set(recentFiles, forKey: Self.filesKey) } }
    /// The workspaces of `recentFiles`, newest first: the oldest go when there are more than `recentWorkspaces`.
    private var workspaceOrder: [String] { didSet { defaults?.set(workspaceOrder, forKey: Self.orderKey) } }
    static let recentFilesPerWorkspace = 10
    static let recentWorkspaces = 20
    /// Where "Recently used" and "Recently opened" are kept across runs (the web keeps them in its settings store);
    /// nil: in the run only (a test, the fixture, the tour's window).
    let defaults: UserDefaults?
    static let commandsKey = "bastion.palette.recentCommands"
    static let filesKey = "bastion.palette.recentFiles"
    static let orderKey = "bastion.palette.recentWorkspaces"
    /// The rows asked the review for the list of the files: they are made again when it comes.
    var waitingForFiles = false
    /// Each Files read has its own identity, even when Swift considers two Unicode paths equal.
    private var files: (listing: ChatFileListing, files: [PaletteFile])?
    var fileWorkspace: ReviewController.Key?
    private(set) var rowGeneration = 0
    /// The row last shown live, and the step it was in.
    private var focused: (key: String, step: Int)?
    private var stepNumber = 0
    /// What had the keyboard before the bar opened.
    private weak var before: NSResponder?
    /// The watch on the clicks while the bar is open (an `NSEvent` monitor).
    private var watcher: Any?
    /// The bar on the screen; nil while it is closed.
    private(set) var card: PaletteCardView?
    private var toast: PaletteToastView?

    /// The app's defaults in the app bundle. Anywhere else (a test, `swift
    /// run`) nil, and also in a run with `--fixture` or `--root`, even in the
    /// installed bundle (the debug app has its bundle id): the memory is
    /// kept in the run only, and nothing is written to the person's settings.
    static func appDefaults(arguments: [String] = CommandLine.arguments) -> UserDefaults? {
        guard Bundle.main.bundlePath.hasSuffix(".app"), !arguments.contains("--fixture"), !arguments.contains("--root") else { return nil }
        return .standard
    }

    init(owner: DockWindowController, style: StyleModel, defaults: UserDefaults? = PaletteController.appDefaults()) {
        self.owner = owner
        self.style = style
        self.defaults = defaults
        recentCommands = defaults?.stringArray(forKey: Self.commandsKey) ?? []
        let files = defaults?.dictionary(forKey: Self.filesKey) as? [String: [String]] ?? [:]
        recentFiles = files
        let order = defaults?.stringArray(forKey: Self.orderKey) ?? []
        workspaceOrder = order.filter { files[$0] != nil } + files.keys.filter { !order.contains($0) }.sorted()
        super.init()
    }

    isolated deinit {
        stopWatching()
        endPreview()
    }

    /// True while the bar is on the screen.
    public var isOpen: Bool { card != nil }

    /// The selected row: the web's `min(index, items.length - 1)`.
    var selected: Int { min(index, max(items.count - 1, 0)) }

    // MARK: Opening and closing

    /// Opens the bar with `initial` in its field ("" finds a file, ">" lists
    /// the commands), or puts that text in the open one. `animated`: it comes
    /// in as the web's (not when nothing moves, `Motion`, nor for a picture).
    public func open(_ initial: String = "", animated: Bool = true) {
        guard let owner, let window = owner.window, !owner.root.hasSheet else { return }
        let root = owner.root
        let card: PaletteCardView
        let isNew = self.card == nil
        if let open = self.card {
            card = open
        } else {
            before = Self.responder(window.firstResponder)
            card = PaletteCardView(controller: self, style: style)
            self.card = card
            root.addSubview(card)
            watchClicks()
        }
        endPreview()
        step = .root
        stepNumber += 1
        text = initial
        index = 0
        card.field.stringValue = initial
        window.makeFirstResponder(card.field)
        update(scrollToTop: true)
        root.layoutSubtreeIfNeeded()
        card.moveCursorToEnd()
        if isNew, animated, Motion.moves { card.appear() }
    }

    /// Closes the bar: a theme shown live goes back, and the keyboard goes
    /// back where it was. `action` runs once the bar is gone; with
    /// `focusEditor`, the keyboard then goes to the text of the open file.
    func close(focusEditor: Bool = false, then action: (@MainActor () -> Void)? = nil) {
        guard let card else {
            action?()
            return
        }
        endPreview()
        stopWatching()
        let window = card.window
        self.card = nil
        card.field.setAccessibilityExpanded(false)
        card.removeFromSuperview()
        step = .root
        text = ""
        items = []
        note = nil
        index = 0
        focused = nil
        waitingForFiles = false
        fileWorkspace = nil
        action?()
        if focusEditor, owner?.review?.focusEditor() == true { return }
        if let view = before as? NSView, view.window === window { window?.makeFirstResponder(view) }
    }

    /// The control that had the keyboard: a field's editor stands for its field.
    private static func responder(_ responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSResponder { return field }
        return responder
    }

    /// A click anywhere but on the bar closes it, and does what it does there too (the web's `useDismiss`).
    private func watchClicks() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowClosing(_:)), name: NSWindow.willCloseNotification, object: owner?.window)
        watcher = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.clicked(event) }
            return event
        }
    }

    private func stopWatching() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if let watcher { NSEvent.removeMonitor(watcher) }
        watcher = nil
    }

    @objc private func windowClosing(_ note: Notification) {
        close()
    }

    func clicked(_ event: NSEvent) {
        guard let card else { return }
        if event.window === card.window, card.cardRect.contains(card.convert(event.locationInWindow, from: nil)) { return }
        close()
    }

    /// ⌘P opens the bar on the files, ⇧⌘P or F1 on the commands, ⌃G on a line and ⇧⌘O on a symbol.
    func keyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, owner?.root.hasSheet == false, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.specialKey == .f1 {
            // A terminal needs its function keys. F1 belongs to this dock only,
            // even if another window asks the app to look for an equivalent.
            guard flags.isEmpty, let window = owner?.window, window === event.window,
                window.attachedSheet == nil, !Self.terminalHasKeyboard(window)
            else { return false }
            open(">")
            return true
        }
        let text: String
        switch (key, flags) {
        case ("p", .command): text = ""
        case ("p", [.command, .shift]): text = ">"
        case ("g", .control):
            // ⌃G is the abort key of a terminal's programs: it goes there.
            // The menu would take it (and an item that is off still takes it),
            // so the terminal gets it here, as AppKit would give it to the view.
            if Self.terminalHasKeyboard(owner?.window) {
                owner?.window?.firstResponder?.keyDown(with: event)
                return true
            }
            text = ":"
        case ("o", [.command, .shift]): text = "@"
        default: return false
        }
        open(text)
        return true
    }

    /// True while the keyboard is in a terminal (its view or one inside it).
    static func terminalHasKeyboard(_ window: NSWindow?) -> Bool {
        var view = window?.firstResponder as? NSView
        while let current = view {
            if current is SwiftTermSurface { return true }
            view = current.superview
        }
        return false
    }

    // MARK: The rows

    /// Makes the rows again for the step and the text, and shows the selected one live.
    func update(scrollToTop: Bool = false) {
        rowGeneration += 1
        waitingForFiles = false
        fileWorkspace = nil
        (items, note) = makeItems()
        card?.reload(scrollToTop: scrollToTop)
        focusSelected()
    }

    /// The web's `useLayoutEffect` on the selected key and the step: a row that becomes the selected one shows itself live.
    private func focusSelected() {
        guard items.indices.contains(selected) else {
            focused = nil
            return
        }
        let item = items[selected]
        guard focused?.key != item.key || focused?.step != stepNumber else { return }
        focused = (item.key, stepNumber)
        item.focus?()
    }

    /// Puts `value` in the field, as a mode or a command does, at the first row.
    func setText(_ value: String) {
        text = value
        index = 0
        card?.field.stringValue = value
        card?.moveCursorToEnd()
        update(scrollToTop: true)
    }

    /// Goes to another step with this text in the field, at the row `start`.
    func enter(_ next: PaletteStep, text value: String, index start: Int = 0) {
        endPreview()
        step = next
        stepNumber += 1
        text = value
        index = start
        card?.field.stringValue = value
        card?.moveCursorToEnd()
        update(scrollToTop: true)
        card?.list.showSelected()
    }

    /// ⌫ in an empty field of a second step: back to the commands.
    func back() {
        enter(.root, text: ">")
    }

    private func endPreview() {
        if case .pick(let pick) = step { pick.onLeave?() }
    }

    /// The arrows: the row below (1) or above (-1), round the ends.
    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        index = (selected + delta % items.count + items.count) % items.count
        card?.list.selectionChanged()
        card?.list.showSelected()
        focusSelected()
    }

    /// The pointer moved over a row.
    func hover(_ row: Int) {
        guard items.indices.contains(row), row != selected else { return }
        index = row
        card?.list.selectionChanged()
        focusSelected()
    }

    /// Return runs the selected row or validates the typed setting.
    func runSelected() {
        switch step {
        case .input(let row):
            commitInput(row)
        case .previewPath:
            commitPreviewPath()
        case .root, .pick:
            run(selected)
        }
    }

    func run(_ row: Int) {
        guard items.indices.contains(row) else { return }
        items[row].run()
    }

    // MARK: What the dock tells the bar

    /// A file showed in its tab: it goes first in "Recently opened" of its workspace.
    func fileShown(_ path: String) {
        guard let key = owner?.review?.key else { return }
        recordShown(path, workspace: Self.recentKey(key))
        if isOpen, fileWorkspace == key, !waitingForFiles, text.trimmingCharacters(in: .whitespaces).isEmpty {
            update()
        }
    }

    func recordShown(_ path: String, workspace id: String) {
        let older = (recentFiles[id] ?? []).filter { !$0.utf8.elementsEqual(path.utf8) }
        recentFiles[id] = Array(([path] + older).prefix(Self.recentFilesPerWorkspace))
        workspaceOrder = Array(([id] + workspaceOrder.filter { $0 != id }).prefix(Self.recentWorkspaces))
        for gone in recentFiles.keys where !workspaceOrder.contains(gone) { recentFiles[gone] = nil }
    }

    /// The review drew again: the list of the files the bar waited for may be there.
    func reviewChanged() {
        guard isOpen, let fileWorkspace else { return }
        guard let review = owner?.review, review.key == fileWorkspace else { close(); return }
        guard let current = review.chatFiles(for: fileWorkspace), review.movedReason(fileWorkspace) == nil else {
            if !waitingForFiles { close() }
            return
        }
        if waitingForFiles || files?.listing !== current { update() }
    }

    /// The files of `listing`, read once while it stays the same.
    func fileIndex(_ listing: FileListing, verifiedBy current: ChatFileListing) -> [PaletteFile] {
        if let files, files.listing === current { return files.files }
        let made = Self.repositoryFiles(listing)
        files = (current, made)
        return made
    }

    // MARK: The confirmation

    /// Says a problem to VoiceOver, with a high priority. A test listens here.
    var announce: @MainActor (_ text: String, _ element: NSObject) -> Void = { text, element in
        NSAccessibility.post(
            element: element, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Only feedback from a palette choice is a live status message. Generic
    /// toasts stay quiet and app problems keep their own immediate alert.
    var announceConfirmation: @MainActor (String, NSObject) -> Void = { text, element in
        NSAccessibility.post(
            element: element, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.low.rawValue])
    }

    func confirm(_ text: String, announcement: String? = nil) {
        guard let root = owner?.root else { return }
        say(text)
        announceConfirmation(announcement ?? text, root.window ?? root)
    }

    /// The web's `say`: a line at the foot of the window for a moment. A
    /// problem of the app stays longer, with the sign of an alert, and is
    /// said to VoiceOver.
    func say(_ text: String, isProblem: Bool = false) {
        guard let root = owner?.root else { return }
        toast?.removeFromSuperview()
        let view = PaletteToastView(text: text, style: style, isProblem: isProblem)
        toast = view
        root.addSubview(view)
        // Placed now: a root that needs no layout would leave it with no size.
        view.place(in: root.bounds)
        view.appear()
        // VoiceOver reads a problem at once: the toast goes after a few seconds.
        if isProblem { announce(text, root.window ?? root) }
        Task { @MainActor [weak self, weak view] in
            try? await Task.sleep(for: .seconds(isProblem ? Theme.Bar.problemTime : Theme.Bar.toastTime))
            guard let view else { return }
            view.disappear()
            if self?.toast === view { self?.toast = nil }
        }
    }

    /// The confirmation on the screen, for tests.
    var shownToast: String? { toast?.text }

    // MARK: NSTextFieldDelegate

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = card?.field else { return }
        text = field.stringValue
        index = 0
        update(scrollToTop: true)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if case .previewPath = step, control !== card?.field || control.currentEditor() !== textView { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            move(1)
        case #selector(NSResponder.moveUp(_:)):
            move(-1)
        case #selector(NSResponder.insertNewline(_:)):
            runSelected()
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        case #selector(NSResponder.deleteBackward(_:)):
            guard text.isEmpty, !step.isRoot else { return false }
            back()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            if let card, !card.ideaButton.isHidden { card.window?.makeFirstResponder(card.ideaButton) }
        default:
            return false
        }
        return true
    }
}
