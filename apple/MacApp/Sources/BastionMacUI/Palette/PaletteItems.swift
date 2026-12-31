import AppKit
import BastionKit

// Card A922. What the command bar lists: the web's `Item` and `Step`
// (testing-ui/app/variants/v11-palette.tsx, 319 to 340), the commands that
// the Mac app has, and every row of the Settings window as a command.

/// One row of the bar.
struct PaletteItem {
    /// What sits before the name.
    enum Glyph: Equatable {
        /// The web's `FileMark`, for this path.
        case file(String)
        case hash, at
        case content(PaletteContentKind)
        /// A mode of `?`: its sign in the code face, "…" for files.
        case mode(String)
    }

    /// What sits at the right, before the keys.
    enum Aside: Equatable {
        case text(String)
        /// A switch: On or Off.
        case toggle(Bool)
        /// A color: its swatch and its hex.
        case color(RGB?, String)
        /// The line of a symbol.
        case line(Int)
    }

    var key: String
    var label: String
    /// The characters of `label` and of `detail` that the search found.
    var hits: [Int] = []
    var detail: String?
    var detailHits: [Int] = []
    /// The heading the row sits under; a heading shows where the group changes.
    var group: String?
    var glyph: Glyph?
    var aside: Aside?
    var keys: [String] = []
    var checked = false
    /// Opens the row in the Settings window.
    var gear: (@MainActor () -> Void)?
    var run: @MainActor () -> Void
    /// Called when the row becomes the selected one: a live preview.
    var focus: (@MainActor () -> Void)?
    /// A result from a loaded list can disappear without another keystroke.
    var contentAvailable: (@MainActor () -> Bool)?
}

/// A second step of the bar: a list to choose from, or a value to type.
enum PaletteStep {
    case root
    case pick(PalettePick)
    case input(ThemeRow)
    indirect case previewPath(PaletteController.ProjectSettingsLink, UserDefaults, original: String)

    var isInput: Bool {
        switch self {
        case .input, .previewPath: return true
        case .root, .pick: return false
        }
    }

    var isRoot: Bool {
        if case .root = self { return true }
        return false
    }
}

/// A list to choose from, with its heading and what to do when it is left.
struct PalettePick {
    var title: String
    var placeholder: String
    var items: @MainActor (String) -> [PaletteItem]
    var onLeave: (@MainActor () -> Void)?
    var previews = false
}

/// What the app gives the bar that its window does not know: the commands
/// of `AppModel` (the usage, the archive, the agents, the next unread chat).
/// A command with no action here is not offered.
public struct PaletteActions {
    /// One command: whether it can run now, and what it does.
    public struct Action {
        public var isOn: @MainActor () -> Bool
        public var run: @MainActor () -> Void

        public init(isOn: @escaping @MainActor () -> Bool = { true }, run: @escaping @MainActor () -> Void) {
            self.isOn = isOn
            self.run = run
        }
    }

    /// Card A926. One place that the selected workspace can move to (an
    /// item of part 8's menu, with its title), and what its pick does.
    public struct Target {
        public var title: String
        public var run: @MainActor () -> Void

        public init(title: String, run: @escaping @MainActor () -> Void) {
            self.title = title
            self.run = run
        }
    }

    public var usage: Action?
    public var archive: Action?
    public var agents: Action?
    public var nextUnread: Action?
    /// Card A926. "Machines: Add a machine…": the sheet of part 8.
    public var addMachine: Action?
    /// Card A926. "Workspace: Move to another machine…": the places that
    /// the selected workspace can move to now, in the order of part 8's
    /// menu. None: no move can start, and the command is not offered.
    public var moveTargets: (@MainActor () -> [Target])?

    public init(
        usage: Action? = nil, archive: Action? = nil, agents: Action? = nil, nextUnread: Action? = nil, addMachine: Action? = nil,
        moveTargets: (@MainActor () -> [Target])? = nil
    ) {
        self.usage = usage
        self.archive = archive
        self.agents = agents
        self.nextUnread = nextUnread
        self.addMachine = addMachine
        self.moveTargets = moveTargets
    }
}

/// A command of `>`: the web's `Command`, with `when` already applied.
struct PaletteCommand {
    var id: String
    var title: String
    var keys: [String] = []
    /// It changes the bar (another mode, a second step) and does not close it.
    var keepOpen = false
    /// A retained command must still match its original target before it enters history.
    var available: (@MainActor () -> Bool)? = nil
    var run: @MainActor () -> Void
}

extension PaletteController {
    /// The word before the colon of a setting, as "Theme: Depth": the
    /// Settings window's rows are the web's Theme section, whose category is
    /// "Theme" (`v11-settings.ts`).
    static let settingsCategory = "Theme"
    /// How many commands "Recently used" keeps.
    static let recentCount = 6
    /// How many files a search shows at most.
    static let fileLimit = 60
    /// The name of the Local engine's machine (`LocalEngine.start`): a
    /// workspace there needs no machine at its right.
    static let thisMac = "This Mac"

    /// The web's `stepItems`: the rows, or a note, for the step and the text.
    func makeItems() -> (items: [PaletteItem], note: String?) {
        switch step {
        case .pick(let pick):
            return (pick.items(text), nil)
        case .input:
            return ([], "Press Return to save, or Escape to leave it as it is.")
        case .previewPath:
            return ([], "Return saves on this Mac. Clear the path to restore /. Escape cancels.")
        case .root:
            break
        }
        if let location = showLink() { return location }
        if text.hasPrefix(">") { return (commandItems(String(text.dropFirst()).trimmingCharacters(in: .whitespaces)), nil) }
        if text.hasPrefix(":") { return lineItems() }
        if text.hasPrefix("@") { return symbolItems(String(text.dropFirst()).trimmingCharacters(in: .whitespaces)) }
        if text.hasPrefix("?") { return (modeItems(), nil) }
        let query = text.trimmingCharacters(in: .whitespaces)
        return addingContent(to: fileItems(query), query: query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Files

    private func fileItems(_ query: String) -> (items: [PaletteItem], note: String?) {
        guard let review = owner?.review, let key = review.key else {
            return ([], "No workspace is open. Type > to run a command.")
        }
        fileWorkspace = key
        guard let listing = review.listing else {
            // The Files tab's own reading of the list, which comes back to `refreshFiles`.
            waitingForFiles = true
            review.loadFiles()
            return ([], "The files of \(workspaceName) are not listed yet.")
        }
        guard let current = review.chatFiles(for: key), review.movedReason(key) == nil else {
            waitingForFiles = true
            return ([], "The files of \(workspaceName) are not available.")
        }
        let files = fileIndex(listing, verifiedBy: current)
        func row(_ file: PaletteFile, group: String?, nameHits: [Int] = [], dirHits: [Int] = []) -> PaletteItem {
            PaletteItem(
                key: file.path, label: file.name, hits: nameHits, detail: file.folder.isEmpty ? nil : file.folder, detailHits: dirHits,
                group: group, glyph: .file(file.path), run: fileAction(file.path, listing: current))
        }
        guard !query.isEmpty else {
            let (recent, rest) = orderedFiles(files, in: key)
            return (recent.map { row($0, group: "Recently opened") } + rest.map { row($0, group: "Files") }, nil)
        }
        let words = Self.words(query)
        var found: [(file: PaletteFile, score: Double, nameHits: [Int], dirHits: [Int], order: Int)] = []
        for (order, file) in files.enumerated() {
            if let match = PaletteMatch.fuzzy(words, file.nameLetters) {
                found.append((file, match.score + 50, match.hits, [], order))
            } else if let match = PaletteMatch.fuzzy(words, file.pathLetters) {
                let offset = file.pathLetters.count - file.nameLetters.count
                found.append((file, match.score, match.hits.filter { $0 >= offset }.map { $0 - offset }, match.hits.filter { $0 < offset }, order))
            }
        }
        found.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.file.path.count != b.file.path.count { return a.file.path.count < b.file.path.count }
            return a.order < b.order
        }
        guard !found.isEmpty else { return ([], "No file matches. Type > to run a command.") }
        return (found.prefix(Self.fileLimit).map { row($0.file, group: nil, nameHits: $0.nameHits, dirHits: $0.dirHits) }, nil)
    }

    /// The name of the selected workspace, for a note.
    private var workspaceName: String {
        owner?.work?.selected.map { WorkspaceHeader.title($0.workspace) } ?? "this workspace"
    }

    /// The key of a workspace in `recentFiles`.
    static func recentKey(_ key: ReviewController.Key) -> String { "\(key.hostID)/\(key.workspaceID)" }

    /// The words of a query in lower case, one entry for each character, as `PaletteMatch.fuzzy` reads them.
    static func words(_ query: String) -> [[String]] {
        query.split(whereSeparator: \.isWhitespace).map { PaletteMatch.letters(String($0)) }
    }

    /// Opens a file of the workspace as its tab, at a line, and closes the bar; the keyboard goes to its text.
    func openFile(_ path: String, line: Int?) {
        guard let review = owner?.review else { return }
        close(focusEditor: true) {
            review.openFile(path, line: line)
        }
    }

    // MARK: Commands and settings

    private func commandItems(_ query: String) -> [PaletteItem] {
        var all: [(item: PaletteItem, score: Double, order: Int)] = []
        let commands = standardCommands()
        for command in commands {
            // Keep the native Usage command and its rank for existing queries.
            // The palette spells out whose usage the command shows.
            let label = command.id == "usage.open" ? "\(command.title) of each account" : command.title
            let match = PaletteMatch.fuzzy(query, command.title) ?? (label == command.title ? nil : PaletteMatch.fuzzy(query, label))
            guard let match else { continue }
            let item = PaletteItem(
                key: command.id, label: label, hits: match.hits, keys: command.keys,
                run: { [weak self] in
                    guard let self, command.available?() != false else { return }
                    self.remember(command.id)
                    if !command.keepOpen { self.close() }
                    command.run()
                }, contentAvailable: command.available)
            // An action ranks a little above a setting that matches as well.
            all.append((item, match.score + 5, all.count))
        }
        let values = settings
        for row in ThemeRow.all {
            let title = "\(Self.settingsCategory): \(row.label)"
            let more = "\(row.keywords) \(row.description ?? "")"
            guard let match = Self.settingMatch(query, title: title, more: more) else { continue }
            let item = PaletteItem(
                key: "set:\(row.id)", label: title, hits: match.hits, aside: Self.aside(of: row, value: values.value(of: row.field)),
                gear: { [weak self] in self?.openInSettings(.theme, row: row.id) },
                run: { [weak self, rowGeneration] in
                    guard let self, self.isOpen, self.rowGeneration == rowGeneration else { return }
                    self.choose(row)
                })
            all.append((item, match.score, all.count))
        }
        // Card A956. Every other built page's rows, as the web lists its settings; a row that is also a command
        // shows once, as the command.
        let titles = Set(commands.map { Self.sameTitle($0.title) })
        let rows = pageRows
        lazy var projectLink = projectSettingsLink()
        for (page, row) in rows where page.id != .theme {
            let title = "\(page.category): \(row.label)"
            guard !titles.contains(Self.sameTitle(title)) else { continue }
            let more = "\(row.keywords) \(row.description ?? "") \(page.label)"
            guard let match = Self.settingMatch(query, title: title, more: more) else { continue }
            let open: @MainActor () -> Void = { [weak self] in self?.openInSettings(page.id, row: row.id) }
            var item = PaletteItem(key: "set:\(row.id)", label: title, hits: match.hits, keys: row.keys, gear: open, run: open)
            if page.id == .projects, pageModel?.app != nil || openSettingsPage == nil {
                guard let projectLink else { continue }
                item.detail = projectLink.detail
                item.contentAvailable = projectLink.available
                item.run = { projectLink.open(row.id) }
                item.gear = item.run
            } else if page.id == .statusBar { configureStatusBar(&item, page: page, row: row) }
            else { configureLocalSetting(&item, page: page, row: row) }
            all.append((item, match.score, all.count))
        }
        for (item, score) in chatSettingCommands(in: rows, matching: query) {
            all.append((item, score, all.count))
        }
        if rows.contains(where: { $0.page.id == .projects }), let projectLink {
            if let (item, score) = projectPreviewCommand(projectLink, matching: query) {
                all.append((item, score, all.count))
            }
            for (item, score) in projectChatCommands(projectLink, matching: query) {
                all.append((item, score, all.count))
            }
        }
        if rows.contains(where: { $0.row.id == MachinesPageRows.addMachine && $0.page.id == .machines }),
           let (item, score) = machineDefaultCommand(matching: query) {
            all.append((item, score, all.count))
        }
        if let (item, score) = notificationSoundCommand(in: rows, matching: query) {
            all.append((item, score, all.count))
        }
        if !query.isEmpty {
            if let (talk, score) = talkItem(query) {
                all.append((talk, score, all.count))
            }
            let ranked = all.sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }.map(\.item)
            guard ranked.count < Self.fileLimit else { return ranked }
            return ranked + shippingItems().prefix(Self.fileLimit - ranked.count)
        }
        let recent = recentCommands.compactMap { id in all.first { $0.item.key == id }?.item }
        let rest = all.map(\.item).filter { !recentCommands.contains($0.key) }.sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
        return recent.map { item in
            var item = item
            item.group = "Recently used"
            return item
        }
            + rest.map { item in
                var item = item
                item.group = recent.isEmpty ? nil : "All commands"
                return item
            }
    }

    /// Card A955c. A setting's row matches its title (whose letters light up), else its title and its words read as
    /// one text, as the window's search reads a row: "theme dark" finds a row titled "Theme" whose keywords say
    /// "dark".
    static func settingMatch(_ query: String, title: String, more: String) -> PaletteMatch.Match? {
        if let match = PaletteMatch.fuzzy(query, title) { return match }
        guard !query.isEmpty, PaletteMatch.fuzzy(query, "\(title) \(more)") != nil else { return nil }
        return PaletteMatch.Match(score: 1, hits: [])
    }

    /// Puts a command first in "Recently used".
    func remember(_ id: String) {
        recentCommands = Array(([id] + recentCommands.filter { $0 != id }).prefix(Self.recentCount))
    }

    /// The commands that the app can run now, each with its keys. One it
    /// cannot run now (no workspace, no file in front, no chat that waits)
    /// is left out, as the web's `when`.
    func commands() -> [PaletteCommand] {
        // VoiceOver rechecks live command IDs before pressing a result.
        standardCommands() + shippingItems().map { PaletteCommand(id: $0.key, title: $0.label, keepOpen: true, run: $0.run) }
    }

    private func standardCommands() -> [PaletteCommand] {
        guard let owner else { return [] }
        let actions = owner.paletteActions
        let plus = owner.dock.plusSource
        var list: [PaletteCommand] = []
        if let forgetAllowedCommand { list.append(forgetAllowedCommand) }
        if let suggestedCommand { list.append(suggestedCommand) }
        if owner.review?.key != nil {
            list.append(PaletteCommand(id: "go.file", title: "Go to file", keys: ["⌘", "P"], keepOpen: true) { [weak self] in self?.setText("") })
        }
        if let review = owner.review, review.canGoBack, let key = review.key {
            list.append(PaletteCommand(id: "editor.back", title: "Editor: Go back", keys: ["⌃", "-"]) { [weak review] in
                if review?.key == key { review?.goBack() }
            })
        }
        if owner.review?.fileInFront != nil {
            list.append(PaletteCommand(id: "go.line", title: "Go to line", keys: ["⌃", "G"], keepOpen: true) { [weak self] in self?.setText(":") })
            list.append(PaletteCommand(id: "go.symbol", title: "Go to symbol in file", keys: ["⇧", "⌘", "O"], keepOpen: true) { [weak self] in self?.setText("@") })
        }
        if let selection = owner.work?.selected, selection.workspace.state == .ready,
           selection.project?.chief != true {
            list.append(PaletteCommand(id: "feed.open", title: "Workspace: Show activity feed") { [weak owner] in owner?.feed.open() })
        }
        if let app = owner.review?.feedApp, let target = WorkspaceArtifactsSheet.Target(app), let card {
            let generation = rowGeneration
            list.append(PaletteCommand(id: "workspace.artifacts", title: "Workspace: Artifacts", keepOpen: true) {
                [weak self, weak app, weak card] in
                guard let self, let app, let card, self.card === card, self.rowGeneration == generation,
                      let owner = self.owner, owner.palette === self, owner.review === app.review,
                      let window = owner.window, window === card.window, !owner.root.hasSheet,
                      // The card frame includes its click-through shadow. Check the visible commands.
                      !card.scroll.visibleRect.isEmpty, !PageCover.isCovered(card.scroll), let responder = window.firstResponder,
                      (responder as? NSTextView)?.delegate === card.field || (responder as? NSView)?.isDescendant(of: card) == true,
                      WorkspaceArtifactsSheet.Target(app) == target else { return }
                // Closing the palette restores the responder that should receive focus after the sheet.
                self.close()
                WorkspaceArtifactsSheet.present(target, in: app)
            })
        }
        if let data = owner.data, let key = owner.search?.key {
            let current = { [weak owner, weak data, weak model = data.model] () -> DataController? in
                guard let owner, let data, let model, owner.data === data, owner.search?.key == key,
                    data.model === model, owner.window?.attachedSheet == nil
                else { return nil }
                return data
            }
            list.append(PaletteCommand(id: "data.open", title: "Data: Open the databases") { current()?.open() })
            if let card, let window = owner.window, let destination = data.redisDestination() {
                let available: @MainActor () -> Bool = { [weak self, weak card, weak owner, weak window, rowGeneration] in
                    guard let self, let card, let owner, let window, self.rowGeneration == rowGeneration, self.step.isRoot,
                          (!window.isVisible || window.isKeyWindow), !card.scroll.visibleRect.isEmpty, self.activePicker(owner, window, card) else { return false }
                    return destination.current()
                }
                list.append(PaletteCommand(id: "data.redis", title: "Data: Open Redis", keepOpen: true, available: available) {
                    [weak self] in
                    guard let self, available() else { return }
                    self.close()
                    destination.run()
                })
            }
            if !data.model.connections.isEmpty && !data.model.isRunning {
                list.append(PaletteCommand(id: "data.connections", title: "Data: Show every connection") { current()?.showConnections() })
            }
        }
        // Card A923. The web's `search.files`, with a workspace to search.
        if owner.search?.key != nil {
            list.append(PaletteCommand(id: "search.files", title: "Search: Find in files", keys: ["⇧", "⌘", "F"]) { [weak owner] in owner?.showSearch() })
        }
        list.append(
            PaletteCommand(id: "prefs.open", title: "Preferences: Open settings", keys: ["⌘", ","]) { [style] in
                SettingsWindowController.show(style: style)
            })
        list.append(
            PaletteCommand(id: "prefs.keys", title: "Preferences: Keyboard shortcuts") { [weak self] in
                self?.openInSettings(.shortcuts)
            })
        if let plus, plus.agents() != nil {
            list.append(PaletteCommand(id: "chat.new", title: "Chat: New chat", keys: ["⌘", "N"]) { plus.newChat(nil) })
        }
        if let plus, let machines = plus.machines()?.filter(\.isConnected), !machines.isEmpty {
            list.append(
                PaletteCommand(id: "terminal.new", title: "Terminal: New terminal", keys: ["⌘", "T"], keepOpen: machines.count > 1) { [weak self] in
                    if machines.count == 1 {
                        plus.newTerminal(machines[0].id)
                    } else {
                        self?.pickMachine(machines, plus: plus)
                    }
                })
        }
        if owner.dock.panel(DockWorkShell.panelID) != nil {
            list.append(
                PaletteCommand(id: "view.workspaces", title: "View: Show or hide the workspaces", keys: ["⇧", "⌘", "L"]) { [weak owner] in
                    guard let dock = owner?.dock else { return }
                    if dock.model.group(holding: DockWorkShell.panelID) == nil {
                        dock.change { $0.add(DockWorkShell.panelID) }
                    } else {
                        dock.toggleGroup(holding: DockWorkShell.panelID)
                    }
                })
        }
        if owner.toolsPanel != nil {
            list.append(PaletteCommand(id: "view.tools", title: "View: Show or hide the tools", keys: ["⌥", "⌘", "B"]) { [weak owner] in
                guard let owner, let panel = owner.toolsPanel else { return }
                owner.dock.toggleGroup(holding: panel)
            })
        }
        lazy var menuShortcuts = Shortcut.all(in: NSApp?.mainMenu)
        if owner.terminalPanel != nil {
            let keys = menuShortcuts.first { $0.menuTitle == "Toggle Terminal" }?.keys ?? []
            list.append(PaletteCommand(id: "view.terminal", title: "View: Show or hide the terminal", keys: keys) { [weak owner] in
                guard let owner, let panel = owner.terminalPanel else { return }
                owner.dock.toggleGroup(holding: panel)
            })
        }
        list.append(PaletteCommand(id: "view.reset", title: "View: Reset the layout") { [weak owner] in owner?.resetLayout() })
        // Part 22, card A2206. Home, as the house of the title bar and ⇧⌘H: on, or off again; and Home on "Needs you".
        if owner.dashboard != nil {
            list.append(PaletteCommand(id: "home.toggle", title: HomeText.title, keys: ["⇧", "⌘", "H"]) { [weak owner] in owner?.home.toggle() })
            list.append(PaletteCommand(id: "home.needsYou", title: HomeText.needsYou) { [weak owner] in owner?.home.show(page: .needsYou) })
        }
        // Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 1). Chief's place, as its row of the Sidebar; and a new thread there.
        list.append(PaletteCommand(id: "chief.show", title: ChiefText.title) { [weak owner] in owner?.chief.show() })
        if owner.work?.currentHostID != nil {
            list.append(PaletteCommand(id: "chief.newThread", title: ChiefText.newThread) { [weak owner] in owner?.chief.newThread() })
        }
        // Card A955. The Dashboard's tab, on the page it keeps, or on each page.
        if owner.dashboard != nil {
            list.append(PaletteCommand(id: "dashboard.open", title: "Dashboard: Open") { [weak owner] in owner?.openDashboard() })
            list.append(PaletteCommand(id: "window.dashboard", title: "Open Dashboard in Separate Window") { [weak owner, weak board = owner.dashboard] in
                guard let owner, let board, owner.dashboard === board, board.canOpenWindow else { return }
                board.openWindow()
            })
            if let action = newIdeaAction() {
                list.append(PaletteCommand(id: "idea.new", title: "New idea", keepOpen: true, run: action))
            }
            let destinations: [(String, String, DashboardPageFocus)] = [
                ("artifacts.open", "Artifacts: Browse saved and archived pages", .artifacts),
                ("bookmarks.open", "Bookmarks: Open saved posts from X", .bookmarks),
                ("projects.open", "Projects: Open in Dashboard", .projects),
            ]
            for (id, title, focus) in destinations {
                list.append(PaletteCommand(id: id, title: title) { [weak owner] in
                    guard let owner, let dashboard = owner.dashboard, !owner.root.hasSheet,
                          let window = owner.window, window.attachedSheet == nil else { return }
                    // Projects lives on Overview. A hidden tab can already be on that page.
                    if focus == .projects, dashboard.model.page == .overview {
                        guard DashboardIdeas.existing(dashboard.model)?.newIdea == nil else { return }
                        owner.chief.leave()
                        if !owner.home.isOn { owner.openDashboard() }
                    }
                    focus.open(in: dashboard.model) { page in
                        owner.chief.leave()
                        if owner.home.isOn { owner.home.show(page: page) } else { owner.openDashboard(page: page) }
                    }
                })
            }
            for page in DashboardPage.shown {
                list.append(
                    PaletteCommand(id: "dashboard.\(page.id.rawValue)", title: "Dashboard: \(page.title)") { [weak owner] in
                        guard let owner, let dashboard = owner.dashboard, !owner.root.hasSheet,
                              let window = owner.window, window.attachedSheet == nil else { return }
                        DashboardPageFocus.page(page.id).open(in: dashboard.model) { owner.openDashboard(page: $0) }
                    })
            }
        }
        if let usage = actions.usage, usage.isOn() {
            list.append(PaletteCommand(id: "usage.open", title: "Usage: Show the usage", keys: ["⇧", "⌘", "U"], run: usage.run))
        }
        if !workspaces().isEmpty {
            list.append(PaletteCommand(id: "workspace.switch", title: "Workspace: Switch to another workspace", keepOpen: true) { [weak self] in self?.pickWorkspace() })
        }
        if let archive = actions.archive ?? owner.workShell?.archive.map({ archive in
            PaletteActions.Action(isOn: { [weak archive] in archive?.blocked == nil }, run: { [weak archive] in archive?.open() })
        }), archive.isOn() {
            list.append(PaletteCommand(id: "workspace.archive", title: "Workspace: Archive the workspace\(Quiet.on ? "" : "…")", run: archive.run))
        }
        if let agents = actions.agents, agents.isOn() {
            list.append(PaletteCommand(id: "agents.open", title: "Agents: Show the agents…", run: agents.run))
        }
        if let next = actions.nextUnread, next.isOn() {
            let keys = menuShortcuts.first { $0.menuTitle == "Next Unread" }?.keys
                ?? Shortcut.caps(of: NextUnreadMenu.makeItem(target: nil, action: nil))
            list.append(PaletteCommand(id: "chat.nextUnread", title: "Chat: Next unread", keys: keys, run: next.run))
        }
        if let markReadCommand { list.append(markReadCommand) }
        // Card A926. Part 8's sheets: "Add a machine…" always, and the move
        // while one can start; with more than one place, they are a second step.
        if let add = actions.addMachine, add.isOn() {
            list.append(PaletteCommand(id: "machines.add", title: "Machines: Add a machine…", run: add.run))
        }
        if let targets = actions.moveTargets?(), !targets.isEmpty {
            list.append(
                PaletteCommand(id: "workspace.move", title: "Workspace: Move to another machine…", keepOpen: targets.count > 1) { [weak self] in
                    if targets.count == 1 {
                        targets[0].run()
                    } else {
                        self?.pickMoveTarget(targets)
                    }
                })
        }
        return list
    }

    /// Card A926. The second step of "Workspace: Move to another
    /// machine…": the places of part 8's menu, by their titles, in its order.
    private func pickMoveTarget(_ targets: [PaletteActions.Target]) {
        let pick = PalettePick(
            title: "Workspace: Move to another machine…", placeholder: "Choose the machine",
            items: { [weak self] query in
                targets.enumerated().compactMap { index, target in
                    PaletteMatch.fuzzy(query, target.title).map { match in
                        PaletteItem(
                            key: "move:\(index)", label: target.title, hits: match.hits,
                            run: { [weak self] in
                                self?.close()
                                target.run()
                            })
                    }
                }
            }, onLeave: nil)
        enter(.pick(pick), text: "")
    }

    // MARK: Settings

    /// The value of a row at its right: On or Off, a swatch and its hex, or the label of its choice.
    static func aside(of row: ThemeRow, value: String) -> PaletteItem.Aside {
        switch row.control {
        case .toggle: return .toggle(value == "true")
        case .color: return .color(RGB(hex: value), value.uppercased())
        default: return .text(row.label(of: value))
        }
    }

    /// How a setting reads in the confirmation: "Theme: Depth, 50%".
    private func said(_ row: ThemeRow) -> String {
        let value = settings.value(of: row.field)
        let shown: String
        switch Self.aside(of: row, value: value) {
        case .toggle(let on): shown = on ? "On" : "Off"
        case .color(_, let hex): shown = hex
        case .text(let text): shown = text
        case .line(let line): shown = "\(line)"
        }
        return "\(Self.settingsCategory): \(row.label), \(shown)"
    }

    /// What a setting does when it is chosen: a switch flips, a choice opens its list, a color asks for its value.
    func choose(_ row: ThemeRow) {
        let title = "\(Self.settingsCategory): \(row.label)"
        if row.field == .preset || row.field == .codePreset {
            let preview = style.beginPreview()
            let saved = settings.value(of: row.field)
            // An empty filter result restores the saved look without ending this picker's preview.
            pickSetting("set:\(row.id)", title: title, label: row.label, options: row.choices, saved: saved,
                        current: { [style] in style.previewID == preview },
                        focus: { [style] in style.preview(row.field, value: $0 ?? saved, id: preview) },
                        leave: { [style] in style.endPreview(preview) },
                        set: { [settings] in settings.set(row.field, to: $0) })
            return
        }
        let now = settings.value(of: row.field)
        switch row.control {
        case .toggle:
            commit(row, now == "true" ? "false" : "true")
        case .color:
            enter(.input(row), text: now)
        case .themes, .segmented, .slider, .menu:
            let pick = PalettePick(
                title: title, placeholder: "Choose the \(row.label.lowercased())",
                items: { [weak self] query in
                    row.choices.compactMap { option in
                        guard let match = PaletteMatch.fuzzy(query, option.label) else { return nil }
                        return PaletteItem(
                            key: option.value, label: option.label, hits: match.hits, detail: option.note, checked: option.value == now,
                            run: { [weak self] in self?.commit(row, option.value) })
                    }
                })
            enter(.pick(pick), text: "", index: row.choices.firstIndex { $0.value == now } ?? 0)
        }
    }

    /// Sets a row, closes the bar and says so.
    func commit(_ row: ThemeRow, _ value: String) {
        settings.set(row.field, to: value)
        remember("set:\(row.id)")
        close()
        confirm(said(row))
    }

    /// Return in the step of a color: `#rgb`, `#rrggbb`, or nothing for the theme's own.
    func commitInput(_ row: ThemeRow) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.isEmpty || SettingsModel.color(typed) != nil else {
            let hint = "Try #7AA2F7 or #7AF."
            confirm("“\(typed)” is not a color. \(hint)", announcement: "Invalid color. \(hint)")
            return
        }
        commit(row, typed)
    }

    /// Card A956. The rows of the built pages (`SettingsModel.pageRows`): the one source of the window's search and of
    /// the bar. A page that shows the app (projects, machines, agents) reads the registered one. Card A955c: made
    /// once for each opening of the bar (its card), not at each key.
    var pageRows: [(page: SettingsPage, row: SettingsPage.Row)] {
        let model = pageModel ?? SettingsModel(style: style, groups: settingsGroups)
        pageModel = model
        if model.app == nil { model.app = SettingsWindowController.app }
        // Card A955d: an opening's rows are known by its card itself, held weakly: an address freed and given to a
        // new card is not the same card, and an opening whose card went is dropped.
        Self.openedRows.removeAll { $0.card == nil || $0.controller == nil }
        if let card, let known = Self.openedRows.first(where: { $0.controller === self }), known.card === card, known.model === model {
            return known.rows
        }
        let rows = model.pageRows
        Self.pageRowsMade += 1
        Self.openedRows.removeAll { $0.controller === self }
        if let card { Self.openedRows.append(OpenedRows(controller: self, card: card, model: model, rows: rows)) }
        return rows
    }

    /// Card A955c, A955d. The pages' rows of a bar's opening: the bar, its card, the model they came from (each held
    /// weakly), the rows.
    final class OpenedRows {
        weak var controller: PaletteController?
        weak var card: PaletteCardView?
        weak var model: SettingsModel?
        let rows: [(page: SettingsPage, row: SettingsPage.Row)]

        init(controller: PaletteController, card: PaletteCardView, model: SettingsModel, rows: [(page: SettingsPage, row: SettingsPage.Row)]) {
            self.controller = controller
            self.card = card
            self.model = model
            self.rows = rows
        }
    }

    static var openedRows: [OpenedRows] = []
    /// How many times the pages' rows were made: a test reads it.
    static var pageRowsMade = 0

    /// Card A956. A title as a command and a row are compared: no case, and no "…" at its end.
    static func sameTitle(_ title: String) -> String {
        var title = title.lowercased()
        while title.hasSuffix("…") || title.hasSuffix(".") { title.removeLast() }
        return title.trimmingCharacters(in: .whitespaces)
    }

    /// Card A956. Opens the Settings window at the row's page, and closes the bar. Card A960: the page brings the
    /// row into view and washes it, as the web's palette does.
    func openInSettings(_ page: SettingsPageID, row: String? = nil, linked: Bool = false) {
        close()
        if let openSettingsPage {
            openSettingsPage(page, row ?? "")
        } else if linked, let row {
            SettingsWindowController.shared(style: style).openLinkedRow(page: page, row: row)
        } else {
            SettingsWindowController.open(page: page, row: row, style: style)
        }
    }

    // MARK: Workspaces and machines

    /// The workspaces of every machine but the archived ones: the machine's name, the workspace, its host.
    private func workspaces() -> [(hostID: String, machine: String, workspace: BNWorkspace)] {
        guard let work = owner?.work else { return [] }
        let hosts = work.hosts()
        let labels = Self.machineLabels(hosts.map { ($0.chip.id, $0.chip.name) }, local: Self.localMachines())
        // Card A3001: Chief's workspace is Chief's place, not a workspace to switch to.
        return hosts.flatMap { host in
            WorkController.withoutChief(host.work).workspaces.filter { !WorkController.isArchived($0) }.map {
                (host.chip.id, labels[host.chip.id] ?? host.chip.name, $0)
            }
        }
    }

    /// Card A955c. The machines that are this Mac, as the app knows them (none without the app).
    static func localMachines() -> Set<String> {
        Set((SettingsWindowController.app?.machineFacts ?? []).filter(\.isLocal).map(\.id))
    }

    /// Card A955c. Each machine's name as a row shows it: two with the same name say which is which, by their kind
    /// ("this Mac", "over Tailscale") where that tells them apart, else by their place in the chip menu's order.
    static func machineLabels(_ machines: [(id: String, name: String)], local: Set<String>) -> [String: String] {
        var labels: [String: String] = [:]
        for (name, same) in Dictionary(grouping: machines, by: \.name) {
            guard same.count > 1 else {
                labels[same[0].id] = name
                continue
            }
            let kinds = same.map { local.isEmpty ? nil : (local.contains($0.id) ? "this Mac" : "over Tailscale") }
            for (index, machine) in same.enumerated() {
                if let kind = kinds[index], kinds.filter({ $0 == kind }).count == 1 {
                    labels[machine.id] = "\(name) (\(kind))"
                } else {
                    labels[machine.id] = "\(name) (\(index + 1))"
                }
            }
        }
        return labels
    }

    private func pickWorkspace() {
        let all = workspaces()
        let current = owner?.work?.selected?.workspace.workspaceID
        let pick = PalettePick(
            title: "Switch workspace", placeholder: "Find a workspace",
            items: { [weak self] query in
                let found = all.enumerated().compactMap { order, entry in
                    PaletteMatch.fuzzy(query, WorkspaceHeader.title(entry.workspace)).map { (entry, $0, order) }
                }
                let sorted = query.isEmpty ? found : found.sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.2 < $1.2 }
                return sorted.map { entry, match, _ in
                    PaletteItem(
                        key: "\(entry.hostID)/\(entry.workspace.workspaceID)", label: WorkspaceHeader.title(entry.workspace), hits: match.hits,
                        detail: entry.workspace.branch.isEmpty ? nil : entry.workspace.branch,
                        aside: entry.machine == Self.thisMac ? nil : .text(entry.machine), checked: entry.workspace.workspaceID == current,
                        run: { [weak self] in
                            self?.close()
                            // Card A2206: a workspace picked leaves Home.
                            self?.owner?.home.leave()
                            self?.owner?.work?.show(workspaceID: entry.workspace.workspaceID, onHost: entry.hostID)
                        })
                }
            }, onLeave: nil)
        enter(.pick(pick), text: "")
    }

    private func pickMachine(_ machines: [DockPlusSource.Machine], plus: DockPlusSource) {
        let labels = Self.machineLabels(machines.map { ($0.id, $0.name) }, local: Self.localMachines())
        let pick = PalettePick(
            title: "Terminal: New terminal", placeholder: "Choose the machine",
            items: { [weak self] query in
                machines.compactMap { machine in
                    let label = labels[machine.id] ?? machine.name
                    return PaletteMatch.fuzzy(query, label).map { match in
                        PaletteItem(
                            key: machine.id, label: label, hits: match.hits,
                            run: { [weak self] in
                                self?.close()
                                plus.newTerminal(machine.id)
                            })
                    }
                }
            }, onLeave: nil)
        enter(.pick(pick), text: "")
    }

    // MARK: A line, a symbol, the modes

    private func lineItems() -> (items: [PaletteItem], note: String?) {
        guard let file = owner?.review?.fileInFront else { return ([], "Open a file first, then type the number of a line.") }
        let name = (file.path as NSString).lastPathComponent
        let count = file.text.components(separatedBy: "\n").count
        guard let line = PaletteMatch.leadingInteger(String(text.dropFirst())) else {
            return ([], "Type a line number between 1 and \(count) in \(name).")
        }
        let target = min(max(line, 1), count)
        let item = PaletteItem(
            key: "line", label: "Go to line \(target)", detail: name, glyph: .hash,
            run: fileAction(file.path, line: target))
        return ([item], nil)
    }

    private func symbolItems(_ query: String) -> (items: [PaletteItem], note: String?) {
        guard let file = owner?.review?.fileInFront else { return ([], "Open a file first, then find a name in it.") }
        let name = (file.path as NSString).lastPathComponent
        var found = PaletteMatch.symbols(path: file.path, text: file.text).enumerated().compactMap { order, symbol in
            PaletteMatch.fuzzy(query, symbol.name).map { (symbol, $0, order) }
        }
        if query.isEmpty {
            found.sort { $0.0.line != $1.0.line ? $0.0.line < $1.0.line : $0.2 < $1.2 }
        } else {
            found.sort { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.2 < $1.2 }
        }
        guard !found.isEmpty else { return ([], query.isEmpty ? "\(name) declares no symbol." : "No symbol matches.") }
        return (
            found.map { symbol, match, _ in
                PaletteItem(
                    key: "\(symbol.name):\(symbol.line)", label: symbol.name, hits: match.hits, detail: symbol.kind, glyph: .at, aside: .line(symbol.line),
                    run: fileAction(file.path, line: symbol.line))
            }, nil
        )
    }

    private func modeItems() -> [PaletteItem] {
        let modes: [(String, String)] = [("", "Go to file"), (">", "Show and run commands"), (":", "Go to line"), ("@", "Go to symbol in file")]
        return modes.map { prefix, label in
            PaletteItem(key: prefix.isEmpty ? "file" : prefix, label: label, glyph: .mode(prefix.isEmpty ? "…" : prefix)) { [weak self] in
                self?.setText(prefix)
            }
        }
    }
}

/// A file of the workspace, read once for the search.
struct PaletteFile {
    let path: String
    let name: String
    let folder: String
    let nameLetters: [String]
    let pathLetters: [String]

    init(_ path: String) {
        self.path = path
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        name = parts.last.map(String.init) ?? path
        folder = parts.dropLast().joined(separator: "/")
        nameLetters = PaletteMatch.letters(name)
        pathLetters = PaletteMatch.letters(path)
    }
}
