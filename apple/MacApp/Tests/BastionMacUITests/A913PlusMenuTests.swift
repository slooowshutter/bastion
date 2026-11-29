import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A913: the "+" of each tab bar of the dock offers a new chat,
// a new terminal, the closed tabs and the reset. An NSMenu cannot be opened
// in a test, so these read the items that the group builds and perform their
// actions as AppKit does when the person picks one.

private let tieRule = "chat:chat-tie-rule"
private let reviewChat = "chat:chat-review"

/// What an item of the menu says, one line each: a separator "-", an item
/// its title, the kind at its right after a tab, a submenu with an arrow.
@MainActor
private func lines(_ menu: NSMenu) -> [String] {
    menu.items.map { item in
        if item.isSeparatorItem { return "-" }
        let text = (item.attributedTitle?.string ?? item.title).replacingOccurrences(of: "\t", with: " | ")
        return item.hasSubmenu ? text + " >" : text
    }
}

@MainActor
private func item(_ menu: NSMenu, _ title: String) throws -> NSMenuItem {
    try #require(menu.items.first { $0.title == title }, "no item \(title) in \(lines(menu))")
}

/// Picks an item as a click does: the action of its target.
@MainActor
private func pick(_ item: NSMenuItem) throws {
    let target = try #require(item.target)
    let action = try #require(item.action)
    #expect(item.isEnabled)
    _ = target.perform(action, with: item)
}

@MainActor
private func menu(of scene: A905Scene, group panel: String) throws -> NSMenu {
    let id = try scene.groupID(holding: panel)
    return try #require(scene.dock.groupView(id)).plusMenu()
}

@MainActor @Test func a913_thePlusOfTheChatsGroupListsNewChatNewTerminalTheClosedTabsAndReset() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    // Two tabs closed: a chat and a terminal.
    scene.dock.change { $0.close(reviewChat) }
    scene.dock.change { $0.close("term:t-zsh") }
    scene.root.layoutSubtreeIfNeeded()

    let plus = try menu(of: scene, group: tieRule)
    #expect(lines(plus) == ["New chat >", "New terminal >", "-", "Open again", "Review before merge | Chat", "zsh | Terminal", "-", "Reset the layout"])
    #expect(plus.items.map(\.isEnabled) == [true, true, false, false, true, true, false, true])
    // The header and the kinds are quiet: the soft color of the theme, not the text color.
    let tokens = scene.dock.tokens
    let header = try #require(plus.items[3].attributedTitle)
    let quiet = try #require(header.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
    #expect(quiet == tokens.faint.color())
    let reopened = try #require(plus.items[4].attributedTitle)
    #expect(reopened.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == tokens.text.color())
    #expect(reopened.attribute(.foregroundColor, at: reopened.length - 1, effectiveRange: nil) as? NSColor == tokens.faint.color())

    // A closed tab opens again in this group, in front.
    try pick(plus.items[4])
    let group = try #require(scene.dock.model.group(holding: tieRule))
    #expect(group.tabs.last == reviewChat && group.active == reviewChat)
    // With every tab open, there is no "Open again".
    scene.dock.change { $0.add("term:t-zsh", to: group.id) }
    let all = try menu(of: scene, group: tieRule)
    #expect(lines(all) == ["New chat >", "New terminal >", "-", "Reset the layout"])
    // Reset the layout goes back to the first layout.
    scene.dock.change { $0.close("files") }
    try pick(try item(all, "Reset the layout"))
    #expect(scene.dock.model == scene.dock.standard)
}

@MainActor @Test func a913_newChatFromThePlusOfTheToolsGroupOpensAChatThereInFrontWithItsEmptyState() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let tools = try scene.groupID(holding: "changes")
    let before = try #require(scene.dock.model.group(tools)).tabs
    let chatsBefore = try #require(scene.dock.model.group(holding: tieRule)).tabs

    let plus = try menu(of: scene, group: "changes")
    let chat = try item(plus, "New chat")
    // The fixture has several agents: "New chat" lists them, the first one makes the chat.
    let agents = try #require(chat.submenu)
    #expect(agents.items.count > 1)
    try pick(try #require(agents.items.first))
    scene.root.layoutSubtreeIfNeeded()

    let group = try #require(scene.dock.model.group(tools))
    #expect(group.tabs == before + ["chat:chat-new-1"])
    #expect(group.active == "chat:chat-new-1", "in front")
    #expect(scene.dock.model.group(holding: tieRule)?.tabs == chatsBefore, "the chats' group did not change")
    let panel = try #require(scene.dock.panel("chat:chat-new-1"))
    #expect(panel.title == "New chat")
    let tab = try #require(panel.view as? DockChatView)
    let chatController = try #require(scene.controller.chat)
    #expect(chatController.shown?.chatID == "chat-new-1")
    #expect(tab.pane === chatController.pane && tab.window === scene.window, "the chat's pane is in the new tab")
    #expect(shownText(tab).contains("What should we change?"), "the empty state: \(shownText(tab))")
    // The next tab that comes has no group asked for: nothing is kept.
    #expect(scene.dock.takeExpectedGroup() == nil)
}

@MainActor @Test func a913_newTerminalFromThePlusOfTheChatsGroupOpensATerminalThereInFront() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chats = try scene.groupID(holding: tieRule)
    let before = try #require(scene.dock.model.group(chats)).tabs

    let plus = try menu(of: scene, group: tieRule)
    let machines = try #require(try item(plus, "New terminal").submenu)
    try pick(machines.items[0])
    scene.root.layoutSubtreeIfNeeded()

    let group = try #require(scene.dock.model.group(chats))
    #expect(group.tabs == before + ["term:t-new-1"])
    #expect(group.active == "term:t-new-1")
    let panel = try #require(scene.dock.panel("term:t-new-1"))
    #expect(panel.monospaced && panel.view.window === scene.window)
    #expect(scene.dock.model.group(holding: "term:t-tests")?.tabs == ["term:t-tests", "term:t-zsh"], "the terminals' group did not change")
}

@MainActor @Test func a913_twoMachinesGiveNewTerminalASubmenuOfBothAndOneGivesNone() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let two = try menu(of: scene, group: tieRule)
    let submenu = try #require(try item(two, "New terminal").submenu)
    #expect(submenu.items.map(\.title) == ["Home Mac", "This Mac"])
    // Each has the dot of its color, and picking one opens a terminal on it.
    #expect(submenu.items.allSatisfy { $0.image != nil && $0.isEnabled })
    try pick(submenu.items[1])
    #expect(scene.dock.panel("term:t-new-1")?.aside == "This Mac")

    var opened: [String] = []
    let machine = DockPlusSource.Machine(id: "local", name: "This Mac", colorHex: "#74d39a")
    let other = try A905Scene(theme: "graphite")
    defer { other.finish() }
    other.dock.plusSource = DockPlusSource(agents: { [.init(id: "claude", name: "Claude Code")] }, newChat: { _ in }, machines: { [machine] }, newTerminal: { opened.append($0) })
    let one = try menu(of: other, group: tieRule)
    let terminal = try item(one, "New terminal")
    #expect(terminal.submenu == nil)
    try pick(terminal)
    #expect(opened == ["local"])
    // One agent: "New chat" makes the chat, with no list either.
    #expect(try item(one, "New chat").submenu == nil)

    // A machine that is not connected is shown off, with why.
    var off = machine
    off.isConnected = false
    off.reason = "Not connected: no route"
    other.dock.plusSource?.machines = { [off, machine] }
    let list = try #require(try item(try menu(of: other, group: tieRule), "New terminal").submenu)
    #expect(list.items.map(\.isEnabled) == [false, true] && list.items[0].toolTip == "Not connected: no route")
}

@MainActor @Test func a913_withNoWorkspaceNewChatAndNewTerminalAreShownOff() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.dock.plusSource = DockPlusSource(agents: { nil }, newChat: { _ in }, machines: { nil }, newTerminal: { _ in })
    let plus = try menu(of: scene, group: tieRule)
    #expect(try item(plus, "New chat").isEnabled == false)
    #expect(try item(plus, "New terminal").isEnabled == false)
    #expect(try item(plus, "Reset the layout").isEnabled)
    // A dock with no source at all is the same.
    scene.dock.plusSource = nil
    let bare = try menu(of: scene, group: tieRule)
    #expect(try item(bare, "New chat").isEnabled == false && (try item(bare, "New terminal").isEnabled == false))
}

@MainActor @Test func a913_theGroupAskedForIsUsedOnceAndForgottenAfterAFewSeconds() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let chats = try scene.groupID(holding: tieRule)
    var clock = Date(timeIntervalSince1970: 1000)
    scene.dock.now = { clock }

    scene.dock.expectTab(in: chats)
    #expect(scene.dock.takeExpectedGroup() == chats)
    #expect(scene.dock.takeExpectedGroup() == nil, "used once")

    scene.dock.expectTab(in: chats)
    clock += DockView.expectedTabWait + 1
    #expect(scene.dock.takeExpectedGroup() == nil, "forgotten when no tab came")

    // A group that went in the meantime is no target.
    scene.dock.expectTab(in: "gone")
    #expect(scene.dock.takeExpectedGroup() == nil)
}

// MARK: On a real engine (as `a911_`)

private final class A913Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private func a913Run(_ program: String, _ arguments: [String], in folder: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "\(program) \(arguments.joined(separator: " ")): \(text)")
}

@MainActor
private func a913Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 90, every: .milliseconds(20), condition)
}

/// An app on its own Local engine in /tmp, with the dock as its window and
/// the replay agent `codex` (the one that `a42_` and `a911_` use).
@MainActor
private final class PlusRig {
    let app: AppModel
    let dock: DockAppHost
    let scratch: URL
    let repo: URL
    private let suites: [String]

    init() throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("bastiond")
        let tool = bin.appendingPathComponent("bastion")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
        scratch = URL(fileURLWithPath: "/private/tmp/pw-a913-\(UUID().uuidString.prefix(8).lowercased())")
        repo = scratch.appendingPathComponent("repo")
        let root = scratch.appendingPathComponent("e")
        for folder in [repo, root.appendingPathComponent("state")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        try a913Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a913Run("/usr/bin/git", ["add", "."], in: repo)
        try a913Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
        let program = scratch.appendingPathComponent("codex")
        let replay = repoRoot.appendingPathComponent("tests/codex-stream/replay_agent.py").path
        let wrapper = """
            #!/bin/sh
            for arg in "$@"; do
                if [ "$arg" = "features.multi_agent=false" ]; then
                    exec python3 '\(replay)' --fixture text --hub-ready --only-hub
                fi
            done
            exec python3 '\(replay)' --fixture config-read-two

            """
        try Data(wrapper.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try JSONSerialization.data(withJSONObject: ["agent_paths": ["codex": program.path]]).write(to: root.appendingPathComponent("state/settings.json"))
        setenv("SHELL", "/bin/sh", 1)
        let suite = "bastion.test.a913.\(UUID().uuidString)"
        suites = [suite, suite + ".style"]
        let defaults = try #require(UserDefaults(suiteName: suite))
        let styleDefaults = try #require(UserDefaults(suiteName: suite + ".style"))
        let style = StyleModel(defaults: styleDefaults)
        dock = DockAppHost(style: style, store: DockStore(directory: scratch.appendingPathComponent("dock")))
        Theme.style = Theme.defaultStyle
        let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        app = AppModel(config: config, tokens: A913Tokens(), defaults: defaults, dock: dock)
        app.chat.windowIsKey = { true }
        app.appIsActive = { true }
        layout()
    }

    var view: DockView { dock.controller.dock }
    var hostID: String { app.host.model.hosts.first?.id ?? "" }

    func layout() {
        dock.controller.root.layoutSubtreeIfNeeded()
    }

    func stop() async {
        await app.stop()
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: scratch)
    }

    /// The "+" menu of the group that holds the panel `panel`.
    func plus(of panel: String) throws -> NSMenu {
        let group = try #require(view.model.group(holding: panel))
        return try #require(view.groupView(group.id)).plusMenu()
    }
}

@MainActor
@Test func a913_onARealEngineNewTerminalOpensARealTerminalWithItsPromptAndNewChatMakesAChat() async throws {
    let rig = try PlusRig()
    do {
        try await rig.app.start()
        try await a913Eventually("the host sent its organizations") { !rig.app.work.sections.isEmpty }

        // With no workspace, no chat can be made: "New chat" is off. The
        // machine of the Local engine is there for a terminal, as for ⌘T.
        let bare = try rig.plus(of: "changes")
        #expect(try item(bare, "New chat").isEnabled == false)

        let projectID = try await rig.app.work.openProject(atPath: rig.repo.path, onHost: rig.hostID)
        let workspaceID = try #require(await rig.app.work.newWorkspace(projectID: projectID, onHost: rig.hostID))
        try await a913Eventually("the workspace is ready and selected") {
            rig.app.work.selected?.workspace.workspaceID == workspaceID && rig.app.work.selected?.workspace.state == .ready
        }
        rig.layout()
        let tools = try #require(rig.view.model.group(holding: "changes")).id
        // CONTRACTS-17.md 3.3 and 4.3 rule 4: the workspace's Setup terminal takes the middle, as a terminal with no chat does.
        let setup = try #require(rig.app.host.model.tabs.first { $0.title == "Setup" }?.id)
        #expect(rig.view.model.groups.map(\.tabs) == [["workspaces"], ["term:\(setup)"], ["changes", "files", "checks", "search"]])

        // New terminal, from the "+" of the tools' group: one machine, so the item opens it.
        let menu = try rig.plus(of: "changes")
        let terminalItem = try item(menu, "New terminal")
        #expect(terminalItem.submenu == nil && terminalItem.isEnabled)
        try pick(terminalItem)
        // CONTRACTS-17.md 3.3: the new terminal is the tab that is not the Setup one.
        try await a913Eventually("a terminal's tab is in the dock") {
            rig.app.host.model.tabs.contains { $0.id != setup && rig.view.model.group(holding: "term:\($0.id)") != nil }
        }
        let terminalID = try #require(rig.app.host.model.tabs.first { $0.id != setup }?.id)
        rig.layout()
        let group = try #require(rig.view.model.group(holding: "term:\(terminalID)"))
        #expect(group.id == tools && group.active == "term:\(terminalID)", "in the group of the \"+\", in front")
        #expect(rig.app.selectedTerminalID == terminalID)
        let surface = try #require(rig.app.surface(of: terminalID))
        try await a913Eventually("the screen shows the prompt of the shell") { surface.screenLines().joined(separator: "\n").contains("$") }

        // New chat, from the "+" of the workspaces' group: the engine has more than one agent.
        let chats = try rig.plus(of: "workspaces")
        let agents = try #require(try item(chats, "New chat").submenu)
        let codex = try #require(agents.items.first { $0.identifier == DockPlusID.agent("codex") })
        try pick(codex)
        try await a913Eventually("the workspace has a chat") { !rig.app.chat.chats(ofWorkspace: workspaceID, onHost: rig.hostID).isEmpty }
        let chatID = try #require(rig.app.chat.chats(ofWorkspace: workspaceID, onHost: rig.hostID).first?.chatID)
        try await a913Eventually("the chat's tab is in the dock") { rig.view.model.group(holding: "chat:\(chatID)") != nil }
        rig.layout()
        let home = try #require(rig.view.model.group(holding: "workspaces"))
        #expect(home.tabs.last == "chat:\(chatID)" && home.active == "chat:\(chatID)", "in the group of the \"+\", in front")
        #expect(rig.app.chat.shown?.chatID == chatID)
        let tab = try #require(rig.view.panel("chat:\(chatID)")?.view as? DockChatView)
        #expect(tab.pane === rig.app.chat.pane)
    } catch {
        await rig.stop()
        throw error
    }
    await rig.stop()
}

// MARK: The picture

/// The menu as the web's `PopMenu` draws it, over the picture of the window:
/// an NSMenu cannot be drawn offscreen, so this paints the items that the
/// group built (their text, kind, off state and arrow) with the theme's tokens.
@MainActor
private final class MenuPicture: NSView {
    let background: NSImage
    let popup: NSMenu
    let tokens: StyleTokens
    let anchor: CGPoint

    init(background: NSImage, menu: NSMenu, tokens: StyleTokens, anchor: CGPoint) {
        self.background = background
        self.popup = menu
        self.tokens = tokens
        self.anchor = anchor
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        background.draw(in: bounds)
        let width: CGFloat = 244
        let row: CGFloat = 30
        let pad: CGFloat = 6
        let heights = popup.items.map { $0.isSeparatorItem ? 9 : row }
        let panel = CGRect(x: anchor.x, y: anchor.y, width: width, height: heights.reduce(0, +) + pad * 2)
        let shape = NSBezierPath(roundedRect: panel, xRadius: 12, yRadius: 12)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()
        tokens.raised.color().setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        tokens.lineColor.setStroke()
        shape.lineWidth = 1
        shape.stroke()

        var y = panel.minY + pad
        for (item, height) in zip(popup.items, heights) {
            defer { y += height }
            if item.isSeparatorItem {
                tokens.lineColor.setFill()
                CGRect(x: panel.minX + 10, y: y + 4, width: width - 20, height: 1).fill()
                continue
            }
            let color = item.isEnabled ? tokens.text.color() : tokens.faint.color()
            let title = NSMutableAttributedString(attributedString: item.attributedTitle ?? NSAttributedString(string: item.title, attributes: [.font: tokens.font(13), .foregroundColor: color]))
            let kind = title.string.components(separatedBy: "\t")
            let text = CGRect(x: panel.minX + 18, y: y + (row - 17) / 2, width: width - 36, height: 17)
            if kind.count == 2 {
                let split = (kind[0] as NSString).length
                title.deleteCharacters(in: NSRange(location: split, length: title.length - split))
                title.draw(at: text.origin)
                let right = NSAttributedString(string: kind[1], attributes: [.font: tokens.font(12), .foregroundColor: tokens.faint.color()])
                right.draw(at: CGPoint(x: text.maxX - right.size().width, y: text.minY))
            } else {
                title.draw(at: text.origin)
            }
            if item.hasSubmenu {
                let arrow = NSAttributedString(string: "›", attributes: [.font: tokens.font(15), .foregroundColor: tokens.faint.color()])
                arrow.draw(at: CGPoint(x: text.maxX - arrow.size().width, y: text.minY - 2))
            }
        }
    }
}

@MainActor @Test func a913_aPictureOfTheMenuOpenInGraphite() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.dock.change { $0.close(reviewChat) }
    scene.dock.change { $0.close("term:t-zsh") }
    scene.root.layoutSubtreeIfNeeded()
    let size = scene.root.bounds.size
    let window = try Snapshotter.png(of: scene.root, size: size)
    let background = try #require(NSImage(data: window))
    background.size = size

    let id = try scene.groupID(holding: tieRule)
    let group = try #require(scene.dock.groupView(id))
    let plusRect = group.convert(group.plusRect, to: scene.root)
    let plus = group.plusMenu()
    let picture = MenuPicture(background: background, menu: plus, tokens: scene.dock.tokens, anchor: CGPoint(x: plusRect.minX - 4, y: plusRect.maxY + 6))
    let png = try Snapshotter.png(of: picture, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a913-plus-menu-graphite.png"))
    #expect(png.count > 10_000)
}
