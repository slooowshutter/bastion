import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A922: the command bar of the dock window (⌘P, ⇧⌘P), as the
// web's `CommandPalette` (testing-ui/app/variants/v11-palette.tsx). The
// matcher's cases are the web's; the rest drives the fixture's dock window
// (`A905Scene`, never on the screen) with the keys a person presses. The
// window sets `Theme.style`: each test puts the default back (`finish`)
// with no wait in between (tasks/A921.md).

private let a922Shots = URL(fileURLWithPath: "/tmp/a922-shots")
private let testFile = "web/lib/scoring/score-fight.test.ts"

// MARK: - The matcher

@Test func a922_scftFindsScoreFightTestWithItsHits() throws {
    let match = try #require(PaletteMatch.fuzzy("scft", "score-fight.test.ts"))
    // "s" and "c" in one run at the start, "f" after "-", "t" after ".".
    #expect(match.hits == [0, 1, 6, 12])
    #expect(abs(match.score - (40 + 4 - 19 * 0.01)) < 1e-9)
    // A plain substring: its letters in a row, a word start worth 30 more.
    let whole = try #require(PaletteMatch.fuzzy("fight", "score-fight.test.ts"))
    #expect(whole.hits == [6, 7, 8, 9, 10])
    #expect(abs(whole.score - (130 - 6 * 0.2 - 19 * 0.01)) < 1e-9)
    // Upper case finds lower case, and the hits are in the text as written.
    #expect(PaletteMatch.fuzzy("SCFT", "Score-Fight.test.ts")?.hits == [0, 1, 6, 12])
    // A letter that starts no word is not found out of a run.
    #expect(PaletteMatch.fuzzy("scg", "score-fight.ts") == nil)
}

@Test func a922_aSubstringAtAWordStartRanksAboveOneInsideAWord() throws {
    // "test" at a word start, late in the text, beats "test" inside a word, early.
    let start = try #require(PaletteMatch.fuzzy("test", "score-fight.test.ts"))
    let inside = try #require(PaletteMatch.fuzzy("test", "contest.ts"))
    #expect(start.score > inside.score)
    // The boundaries are a space, "/", ".", "_", ":" and "-".
    for separator in [" ", "/", ".", "_", ":", "-"] {
        let match = try #require(PaletteMatch.fuzzy("ab", "x\(separator)ab"))
        #expect(match.score > 129, "after \(separator)")
    }
    #expect(try #require(PaletteMatch.fuzzy("ab", "xab")).score < 100)
    // An empty query fits anything, with no hit.
    #expect(PaletteMatch.fuzzy("  ", "anything") == PaletteMatch.Match(score: 0, hits: []))
}

@Test func a922_everyWordOfTheQueryMustBeFound() throws {
    #expect(PaletteMatch.fuzzy("score zzz", "score-fight.ts") == nil)
    let both = try #require(PaletteMatch.fuzzy("new chat", "Chat: New chat"))
    // "new" after the space, "chat" at the start: both words lit.
    #expect(both.hits == [6, 7, 8, 0, 1, 2, 3])
    let flipped = try #require(PaletteMatch.fuzzy("fight score", "score-fight.ts"))
    #expect(Set(flipped.hits) == Set([0, 1, 2, 3, 4, 6, 7, 8, 9, 10]))
}

@Test func a922_symbolsAndLineNumbersFollowTheWebsRules() {
    let code = [
        "import x from \"y\";", "export default async function main() {", "  const answer = 42;", "}", "public struct Bar {", "func baz() {}",
        "let quux = 1", "create table if not exists \"public.users\" (", "CREATE INDEX users_name on users(name);", "# Not a heading here",
    ].joined(separator: "\n")
    let symbols = PaletteMatch.symbols(path: "a.ts", text: code)
    #expect(symbols.map(\.name) == ["main", "answer", "Bar", "baz", "quux", "public.users", "users_name"])
    #expect(symbols.map(\.kind) == ["function", "const", "struct", "func", "let", "table", "index"])
    #expect(symbols.map(\.line) == [2, 3, 5, 6, 7, 8, 9])
    // Markdown headings of one to three "#", in a .md file only.
    let notes = PaletteMatch.symbols(path: "README.md", text: "# Title\ntext\n## Part two\n#### Too deep")
    #expect(notes.map(\.name) == ["Title", "Part two"] && notes.map(\.kind) == ["heading", "heading"] && notes.map(\.line) == [1, 3])
    // `parseInt`: spaces, a sign, digits, and the rest left.
    #expect(PaletteMatch.leadingInteger("12") == 12)
    #expect(PaletteMatch.leadingInteger(" 12abc") == 12)
    #expect(PaletteMatch.leadingInteger("-3") == -3)
    #expect(PaletteMatch.leadingInteger("+5") == 5)
    #expect(PaletteMatch.leadingInteger("") == nil && PaletteMatch.leadingInteger("abc") == nil && PaletteMatch.leadingInteger("-") == nil)
}

// MARK: - The bar in the fixture's dock window

/// The keys a person presses, sent as the window sends them.
@MainActor
private struct Keys {
    let window: NSWindow

    func event(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    /// ⌘P, or ⇧⌘P with `shift`: a key equivalent, as AppKit gives it to the key window first.
    func commandP(shift: Bool = false) throws {
        let taken = window.performKeyEquivalent(with: try event(shift ? "P" : "p", code: 35, flags: shift ? [.command, .shift] : .command))
        #expect(taken)
    }

    /// A key to whatever has the keyboard.
    func press(_ characters: String, code: UInt16) throws {
        let responder = try #require(window.firstResponder)
        responder.keyDown(with: try event(characters, code: code))
    }

    func down() throws { try press(String(UnicodeScalar(UInt16(NSDownArrowFunctionKey)).map(Character.init) ?? " "), code: 125) }
    func up() throws { try press(String(UnicodeScalar(UInt16(NSUpArrowFunctionKey)).map(Character.init) ?? " "), code: 126) }
    func enter() throws { try press("\r", code: 36) }
    func escape() throws { try press("\u{1b}", code: 53) }
    func delete() throws { try press("\u{7f}", code: 51) }

    /// Text typed into the field, as the keyboard types it.
    func type(_ text: String) throws {
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }
}

/// The fixture's dock window with its bar, in `theme`.
@MainActor
private final class Bar {
    let scene: A905Scene
    let keys: Keys
    var palette: PaletteController { scene.controller.palette }
    var window: NSWindow { scene.window }
    var review: ReviewController? { scene.controller.review }

    init(theme: String = "graphite") throws {
        scene = try A905Scene(theme: theme)
        keys = Keys(window: scene.window)
    }

    func finish() {
        if palette.isOpen { palette.close() }
        scene.finish()
    }

    var labels: [String] { palette.items.map(\.label) }

    /// The field has the keyboard: its editor is the window's first responder.
    var fieldHasKeyboard: Bool {
        guard let editor = window.firstResponder as? NSTextView, let card = palette.card else { return false }
        return editor.delegate === card.field
    }

    func picture(_ name: String) throws {
        try FileManager.default.createDirectory(at: a922Shots, withIntermediateDirectories: true)
        try scene.png().write(to: a922Shots.appendingPathComponent(name))
    }
}

/// The first view of type `T` under `view`, `view` itself included.
@MainActor
private func descendant<T: NSView>(_ type: T.Type, of view: NSView?) -> T? {
    guard let view else { return nil }
    if let found = view as? T { return found }
    return view.subviews.lazy.compactMap { descendant(type, of: $0) }.first
}

@MainActor @Test func a922_commandPOpensTheBarWithTheRecentFilesFirst() throws {
    let bar = try Bar()
    defer { bar.finish() }
    let review = try #require(bar.review)
    review.openFile("web/lib/http.ts", line: nil)
    review.openFile(Fixture.reviewFile, line: nil)

    try bar.keys.commandP()

    #expect(bar.palette.isOpen && bar.fieldHasKeyboard)
    // A view of the dock window, not a window of its own: the window keeps the keyboard.
    #expect(bar.palette.card?.window === bar.window && bar.window.childWindows?.isEmpty != false)
    #expect(Array(bar.labels.prefix(2)) == ["score-fight.ts", "http.ts"])
    #expect(bar.palette.items.prefix(2).allSatisfy { $0.group == "Recently opened" })
    // Then every file by path, as Files lists them, the recent ones not again.
    let rest = bar.palette.items.dropFirst(2)
    #expect(rest.allSatisfy { $0.group == "Files" } && rest.count == Fixture.reviewSample().listing.items.count - 2)
    #expect(rest.first?.label == "ci.yml" && rest.first?.detail == ".github/workflows")
    #expect(bar.palette.items.first?.detail == "web/lib/scoring" && bar.palette.selected == 0)
    try bar.picture("test-files-graphite.png")
}

@MainActor @Test func a922_scftFindsBothScoreFightFilesAndReturnOpensTheChosenTab() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP()
    try bar.keys.type("scft")

    // The web's ranking: the same letters hit in both names, the shorter first.
    #expect(Array(bar.labels.prefix(2)) == ["score-fight.ts", "score-fight.test.ts"])
    #expect(bar.palette.items.count == 2 && bar.palette.items.allSatisfy { $0.hits == [0, 1, 6, 12] && $0.detailHits.isEmpty })
    try bar.picture("test-scft-graphite.png")

    try bar.keys.down()
    try bar.keys.enter()

    #expect(!bar.palette.isOpen && bar.palette.card == nil)
    let group = try #require(bar.scene.dock.model.group(holding: "file:\(testFile)"))
    #expect(group.active == "file:\(testFile)")
    #expect(bar.review?.fileInFront?.path == testFile)
    // The keyboard goes to the text of the file, as VS Code's.
    let editor = try #require(bar.scene.dock.panel("file:\(testFile)")?.view)
    #expect((bar.window.firstResponder as? NSView)?.isDescendant(of: editor) == true)
}

@MainActor @Test func a922_theBarDoesNotOpenOverASheet() throws {
    let bar = try Bar()
    defer { bar.finish() }
    let sheet = NSView(frame: bar.scene.controller.root.bounds)
    bar.scene.controller.root.addSubview(sheet)
    #expect(!bar.window.performKeyEquivalent(with: try bar.keys.event("p", code: 35, flags: .command)))
    bar.scene.controller.openPalette()
    #expect(!bar.palette.isOpen)
    sheet.removeFromSuperview()
    try bar.keys.commandP()
    #expect(bar.palette.isOpen)
}

@MainActor @Test func a922_aNameMatchRanksAboveAPathMatch() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP()
    try bar.keys.type("app")
    // "App.swift" by its name, then "route.ts" by "app" in its folder, lit there.
    #expect(Array(bar.labels.prefix(2)) == ["App.swift", "route.ts"])
    #expect(bar.palette.items[0].hits == [0, 1, 2] && bar.palette.items[1].hits.isEmpty && bar.palette.items[1].detailHits == [4, 5, 6])
    try bar.keys.type("zzz")
    #expect(bar.palette.items.isEmpty && bar.palette.note == "No file matches. Type > to run a command.")
}

@MainActor @Test func a922_escapeClosesTheBarAndGivesTheKeyboardBack() throws {
    let bar = try Bar()
    defer { bar.finish() }
    let text = try #require(descendant(NSTextView.self, of: bar.scene.dock.panel("chat:chat-tie-rule")?.view))
    #expect(bar.window.makeFirstResponder(text))

    try bar.keys.commandP()
    #expect(bar.fieldHasKeyboard)
    try bar.keys.escape()

    #expect(!bar.palette.isOpen && bar.palette.card?.superview == nil)
    #expect(bar.window.firstResponder === text)
}

@MainActor @Test func a922_aClickOutsideTheBarClosesIt() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP()
    let card = try #require(bar.palette.card)
    // A click on the bar keeps it.
    let inside = card.convert(CGPoint(x: card.cardRect.midX, y: card.cardRect.minY + 20), to: nil)
    bar.palette.clicked(try #require(click(at: inside, in: bar.window)))
    #expect(bar.palette.isOpen)
    // A right click on the title bar, as the window gets it.
    NSApp.sendEvent(try #require(click(at: CGPoint(x: 300, y: bar.window.frame.height - 22), in: bar.window)))
    #expect(!bar.palette.isOpen)
}

@MainActor
private func click(at point: CGPoint, in window: NSWindow) -> NSEvent? {
    NSEvent.mouseEvent(
        with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
}

@MainActor @Test func a922_theCommandsHaveTheirKeysAndNewChatRunsIt() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP(shift: true)
    #expect(bar.palette.text == ">" && bar.fieldHasKeyboard)

    let items = Dictionary(bar.palette.items.map { ($0.label, $0) }, uniquingKeysWith: { first, _ in first })
    #expect(items["Go to file"]?.keys == ["⌘", "P"])
    #expect(items["Preferences: Open settings"]?.keys == ["⌘", ","])
    #expect(items["Chat: New chat"]?.keys == ["⌘", "N"])
    #expect(items["Terminal: New terminal"]?.keys == ["⌘", "T"])
    #expect(items["View: Show or hide the workspaces"]?.keys == ["⇧", "⌘", "L"])
    #expect(items["View: Reset the layout"] != nil && items["Workspace: Switch to another workspace"] != nil)
    #expect(items["Workspace: Archive the workspace…"] != nil)
    // No file is open: the commands on a file are left out, as the web's `when`. The fixture has no app: no usage.
    #expect(items["Go to line"] == nil && items["Go to symbol in file"] == nil && items["Usage: Show the usage"] == nil)
    // Every row of the Settings window, as "Theme: <label>" with its value.
    #expect(items["Theme: Color theme"]?.aside == .text("Graphite"))
    #expect(items["Theme: Depth"]?.aside == .text("70%"))
    #expect(items["Theme: Line under tabs"]?.aside == .toggle(true))
    #expect(items["Theme: Accent"]?.aside == .color(RGB(hex: "#d9c7a5"), "#D9C7A5"))
    #expect(ThemeRow.all.allSatisfy { items["Theme: \($0.label)"]?.gear != nil })
    // With nothing typed, by name.
    #expect(bar.labels == bar.labels.sorted { $0.localizedCompare($1) == .orderedAscending })
    try bar.picture("test-commands-graphite.png")

    try bar.keys.type("new chat")
    #expect(bar.labels.first == "Chat: New chat")
    try bar.keys.enter()
    #expect(!bar.palette.isOpen)
    #expect(bar.scene.dock.panel("chat:chat-new-1") != nil && bar.scene.dock.model.group(holding: "chat:chat-new-1") != nil)

    // Used once, it comes first, under "Recently used".
    try bar.keys.commandP(shift: true)
    #expect(bar.palette.items.first?.label == "Chat: New chat" && bar.palette.items.first?.group == "Recently used")
    #expect(bar.palette.items.dropFirst().allSatisfy { $0.group == "All commands" })
}

@MainActor @Test func a922_aSwitchSettingFlipsAndSaysSo() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP(shift: true)
    try bar.keys.type("line under")
    #expect(bar.labels.first == "Theme: Line under tabs")
    try bar.keys.enter()

    #expect(bar.scene.style.settings.look.tabLine == false)
    #expect(!bar.palette.isOpen)
    #expect(bar.palette.shownToast == "Theme: Line under tabs, Off")
    try bar.picture("test-toast-graphite.png")
    try bar.keys.commandP(shift: true)
    #expect(bar.palette.items.first?.label == "Theme: Line under tabs" && bar.palette.items.first?.aside == .toggle(false))
}

@MainActor @Test func a922_theThemeStepShowsEachThemeLiveAndEscapePutsTheFirstBack() throws {
    let bar = try Bar(theme: "graphite")
    defer { bar.finish() }
    let style = bar.scene.style
    let order = Themes.all.map(\.id)
    let start = try #require(order.firstIndex(of: "graphite"))
    try bar.keys.commandP(shift: true)
    // Every row is "Theme: …" (the web's section), so the query names the row.
    try bar.keys.type("color theme")
    #expect(bar.labels.first == "Theme: Color theme")
    try bar.keys.enter()

    // The list of the themes, at the one in front, checked.
    #expect(bar.palette.isOpen && bar.palette.text.isEmpty && bar.palette.selected == start)
    #expect(bar.labels == Themes.all.map(\.name) && bar.palette.items[start].checked)
    try bar.picture("test-theme-step-graphite.png")
    try bar.keys.down()
    #expect(style.settings.themeID == order[start + 1] && Theme.style == style.tokens)
    try bar.keys.down()
    #expect(style.settings.themeID == order[start + 2])
    try bar.keys.up()
    #expect(style.settings.themeID == order[start + 1])
    try bar.picture("test-theme-preview.png")

    try bar.keys.escape()
    #expect(!bar.palette.isOpen && style.settings.themeID == "graphite")

    // Return keeps the one shown; ⌫ in the empty field goes back to the commands and puts the first back.
    try bar.keys.commandP(shift: true)
    try bar.keys.type("color theme")
    try bar.keys.enter()
    try bar.keys.down()
    try bar.keys.delete()
    #expect(bar.palette.isOpen && bar.palette.text == ">" && style.settings.themeID == "graphite")
    try bar.keys.type("color theme")
    try bar.keys.enter()
    try bar.keys.down()
    try bar.keys.enter()
    #expect(!bar.palette.isOpen && style.settings.themeID == order[start + 1])
    #expect(bar.palette.shownToast == "Theme: Color theme, \(Themes.all[start + 1].name)")
}

@MainActor @Test func a922_aColorAsksForItsValue() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP(shift: true)
    try bar.keys.type("accent")
    try bar.keys.enter()
    #expect(bar.palette.isOpen && bar.palette.text == "#d9c7a5")
    #expect(bar.palette.note == "Press Return to save, or Escape to leave it as it is.")
    try bar.picture("test-color-step-graphite.png")
    // A word that is no color is refused, and the bar stays.
    let editor = try #require(bar.window.firstResponder as? NSTextView)
    editor.selectAll(nil)
    try bar.keys.type("blue")
    try bar.keys.enter()
    #expect(bar.palette.isOpen && bar.palette.shownToast == "“blue” is not a color. Try #7AA2F7 or #7AF.")
    editor.selectAll(nil)
    try bar.keys.type("#7af")
    try bar.keys.enter()
    #expect(!bar.palette.isOpen && bar.scene.style.tokens.accent == RGB(hex: "#77aaff"))
}

@MainActor @Test func a922_colonGoesToALineOfTheFileInFront() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP()
    try bar.keys.type(":12")
    #expect(bar.palette.note?.hasPrefix("Open a file first") == true)
    bar.palette.close()

    let review = try #require(bar.review)
    review.openFile(Fixture.reviewFile, line: nil)
    let lines = Fixture.reviewFileText.components(separatedBy: "\n").count
    try bar.keys.commandP()
    try bar.keys.type(":")
    #expect(bar.palette.note == "Type a line number between 1 and \(lines) in score-fight.ts.")
    try bar.keys.type("999")
    #expect(bar.labels == ["Go to line \(lines)"])
    bar.palette.setText(":12")
    #expect(bar.labels == ["Go to line 12"] && bar.palette.items.first?.detail == "score-fight.ts")
    try bar.picture("test-line-graphite.png")
    try bar.keys.enter()

    #expect(!bar.palette.isOpen)
    let code = try #require(descendant(CodeView.self, of: bar.scene.dock.panel("file:\(Fixture.reviewFile)")?.view))
    #expect(code.cursorLine == 12)
}

@MainActor @Test func a922_atListsTheSymbolsOfTheFileInLineOrder() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try #require(bar.review).openFile(Fixture.reviewFile, line: nil)
    try bar.keys.commandP()
    try bar.keys.type("@")

    #expect(bar.labels == ["ScoreMemberResult", "competitionRank", "scoreFight", "values", "rank", "tiedWith"])
    #expect(bar.palette.items.map(\.detail) == ["type", "function", "function", "const", "const", "const"])
    #expect(bar.palette.items.map(\.aside) == [3, 13, 17, 18, 21, 22].map { .line($0) })
    try bar.picture("test-symbols-graphite.png")
    // The web's words start after a space, "/", ".", "_", ":" or "-": not inside "scoreFight".
    try bar.keys.type("fight")
    #expect(bar.labels == ["scoreFight"] && bar.palette.items.first?.hits == [5, 6, 7, 8, 9])
    try bar.keys.enter()
    let code = try #require(descendant(CodeView.self, of: bar.scene.dock.panel("file:\(Fixture.reviewFile)")?.view))
    #expect(!bar.palette.isOpen && code.cursorLine == 17)
}

@MainActor @Test func a922_questionMarkListsTheFourModes() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP()
    try bar.keys.type("?")
    #expect(bar.labels == ["Go to file", "Show and run commands", "Go to line", "Go to symbol in file"])
    #expect(bar.palette.items.map(\.glyph) == [.mode("…"), .mode(">"), .mode(":"), .mode("@")])
    try bar.picture("test-modes-graphite.png")
    try bar.keys.down()
    try bar.keys.enter()
    #expect(bar.palette.isOpen && bar.palette.text == ">" && bar.labels.contains("Chat: New chat"))
}

@MainActor @Test func a922_switchToAnotherWorkspaceSelectsTheChosenOne() throws {
    let bar = try Bar()
    defer { bar.finish() }
    try bar.keys.commandP(shift: true)
    try bar.keys.type("switch")
    #expect(bar.labels.first == "Workspace: Switch to another workspace")
    try bar.keys.enter()

    #expect(bar.palette.isOpen && bar.palette.text.isEmpty)
    let current = try #require(bar.palette.items.first { $0.checked })
    #expect(current.label == "Standings tie-break" && current.detail == "bern/standings-tie-break")
    try bar.picture("test-workspaces-graphite.png")
    try bar.keys.type("conductor")
    #expect(bar.labels.first == "Conductor IDE rebuild")
    try bar.keys.enter()

    #expect(!bar.palette.isOpen)
    #expect(bar.scene.controller.work?.selected.map { WorkspaceHeader.title($0.workspace) } == "Conductor IDE rebuild")
    #expect(bar.scene.controller.root.title == "Conductor IDE rebuild")
}

// MARK: - The app's own commands

/// No token is kept: nothing reaches the Keychain.
private final class A922Tokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor @Test func a922_theAppGivesTheBarItsCommandsWhenTheyCanRun() throws {
    keepTheMainLoop()
    let root = URL(fileURLWithPath: "/tmp/pw-a922-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "a922-app-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let defaults = try #require(UserDefaults(suiteName: suite))
    let config = AppConfig(
        enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"), hostsFile: root.appendingPathComponent("hosts.json"),
        localRoot: root)
    // The app is not started: no engine, no workspace, no chat.
    let (app, controller) = AppWindow.open(style: StyleModel(defaults: defaults), layouts: root.appendingPathComponent("dock")) {
        AppModel(config: config, tokens: A922Tokens(), defaults: defaults, dock: $0)
    }
    Theme.style = Theme.defaultStyle
    let commands = Dictionary(controller.palette.commands().map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
    #expect(commands["Usage: Show the usage"]?.keys == ["⇧", "⌘", "U"])
    #expect(commands["Agents: Show the agents…"] != nil)
    #expect(commands["Preferences: Open settings"] != nil && commands["View: Reset the layout"] != nil)
    // What needs a workspace, a file in front or a chat that waits is left out.
    for title in ["Go to file", "Go to line", "Chat: New chat", "Workspace: Archive the workspace…", "Chat: Next unread", "Workspace: Switch to another workspace"] {
        #expect(commands[title] == nil, "\(title)")
    }
    // With no workspace, ⌘P says so in one quiet line.
    controller.openPalette(animated: false)
    #expect(controller.palette.items.isEmpty && controller.palette.note == "No workspace is open. Type > to run a command.")
    controller.palette.close()
    withExtendedLifetime(app) {}
}
