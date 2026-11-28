import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A8: terminal tabs. A8 needs A2, A3 and A5.

private let home = HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80")
private let this = HostChip(id: "this", name: "This Mac", shortName: "This", colorHex: "#60a5fa")

private func terminal(_ id: String, title: String = "zsh", folder: String = "~/code", state: TerminalRunState = .running, created: UInt64) -> TerminalRecord {
    TerminalRecord(id: id, title: title, folder: folder, state: state, epoch: 1, cols: 100, rows: 30, createdMs: created, restarts: 0)
}

private func input(_ chip: HostChip, local: Bool, _ connection: ConnectionState, _ terminals: [TerminalRecord], catchingUp: Set<String> = []) -> HostTabsInput {
    var state = HostState()
    state.epoch = 1
    state.terminals = terminals
    return HostTabsInput(chip: chip, isLocal: local, connection: connection, state: state, catchingUp: catchingUp)
}

@Test func a08_tabsFollowTheHostsAndTheirTerminals() {
    let tabs = TerminalTabs.tabs(for: [
        input(home, local: false, .ready, [terminal("a", title: "vim", created: 1), terminal("b", title: "npm test", created: 2)]),
        input(this, local: true, .ready, [terminal("c", created: 3)]),
    ])
    #expect(
        tabs == [
            TerminalTab(id: "a", title: "vim", hostID: "home", status: .live),
            TerminalTab(id: "b", title: "npm test", hostID: "home", status: .live),
            TerminalTab(id: "c", title: "zsh", hostID: "this", status: .live),
        ])
    #expect(TerminalTabs.tabs(for: []).isEmpty)
}

@Test func a08_theTitleFallsBackToTheFolder() {
    let tabs = TerminalTabs.tabs(for: [
        input(
            home, local: false, .ready,
            [
                terminal("a", title: "", folder: "~/Documents/Code/ide", created: 1),
                terminal("b", title: "", folder: "~/Documents/Code/ide/", created: 2),
                terminal("c", title: "", folder: "", created: 3),
                terminal("d", title: "", folder: "~", created: 4),
                terminal("e", title: "", folder: "/", created: 5),
            ])
    ])
    #expect(tabs.map(\.title) == ["ide", "ide", "shell", "~", "/"])
}

@Test func a08_theStatusOfATab() {
    let ended = terminal("x", state: .exited(.code(0)), created: 1)
    let live = terminal("y", created: 2)

    // Ended wins over everything.
    #expect(TerminalTabs.tabs(for: [input(home, local: false, .disconnected, [ended], catchingUp: ["x"])]).map(\.status) == [.ended])
    // A Local terminal while its connection is down is paused.
    for state in [ConnectionState.disconnected, .connecting, .handshaking, .rejected(.unknownDevice)] {
        #expect(TerminalTabs.tabs(for: [input(this, local: true, state, [live])]).map(\.status) == [.paused], "\(state)")
        #expect(TerminalTabs.tabs(for: [input(home, local: false, state, [live])]).map(\.status) == [.offline], "\(state)")
    }
    // Connected and behind.
    #expect(TerminalTabs.tabs(for: [input(home, local: false, .ready, [live], catchingUp: ["y"])]).map(\.status) == [.catchingUp])
    // Not connected wins over catching up.
    #expect(TerminalTabs.tabs(for: [input(home, local: false, .disconnected, [live], catchingUp: ["y"])]).map(\.status) == [.offline])
    #expect(TerminalTabs.tabs(for: [input(home, local: false, .ready, [live])]).map(\.status) == [.live])
}

@MainActor @Test func a08_thePlusMenuListsTheTargets() throws {
    _ = NSApplication.shared
    var picked: [String] = []
    let menu = TerminalTabs.newTerminalMenu(
        hosts: [input(this, local: true, .ready, []), input(home, local: false, .disconnected, [])],
        onPick: { picked.append($0) })
    #expect(menu.items.map(\.title) == ["New terminal on This Mac", "New terminal on Home Mac"])
    #expect(menu.items.map { $0.representedObject as? String } == ["this", "home"])
    #expect(menu.items.map(\.isEnabled) == [true, false], "a host that is not connected cannot take a new terminal")
    #expect(menu.items.allSatisfy { $0.image != nil }, "each item has the dot of its machine")
    #expect(menu.autoenablesItems == false)

    menu.performActionForItem(at: 0)
    #expect(picked == ["this"])
    menu.performActionForItem(at: 1)
    #expect(picked == ["this"], "a disabled item picks nothing")

    // The dot has the color of the machine.
    let image = try #require(menu.items[0].image)
    let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    let center = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)
    #expect(close(center, try #require(NSColor(hexString: this.colorHex)), tolerance: 6))
}

@MainActor @Test func a08_eachTabKeepsItsOwnTerminalView() {
    _ = NSApplication.shared
    let views = TerminalViews()
    #expect(views.terminalIDs.isEmpty)
    let a = views.surface(for: "a")
    let b = views.surface(for: "b")
    #expect(a !== b)
    #expect(views.surface(for: "a") === a, "the same tab gives the same view")
    #expect(views.terminalIDs == ["a", "b"])

    // A tab keeps its screen and its scrollback while another tab is shown.
    a.reset(cols: 40, rows: 5)
    a.feed(Data((1...20).map { "line \($0)\r\n" }.joined().utf8))
    let before = a.screenLines()
    _ = views.surface(for: "b")
    #expect(views.surface(for: "a").screenLines() == before)
    #expect(a.scrollbackLineCount >= 15, "the lines that left the screen are in the scrollback")

    views.keep(only: ["b", "c"])
    #expect(views.terminalIDs == ["b"], "the view of a closed terminal is dropped")
    #expect(views.surface(for: "a") !== a, "a new view for a new terminal with an old ID")
}

@MainActor @Test func a08_theShellShowsTheTabsOfTheStores() throws {
    // The tabs of `TerminalTabs.tabs` go into the model of the window as they
    // are. Card A920: the window is the dock, a tab for each terminal with its
    // title, and its machine and status word after it.
    var model = try Fixture.shellModel()
    model.hosts = [home, this]
    model.tabs = TerminalTabs.tabs(for: [
        input(home, local: false, .ready, [terminal("a", title: "vim", created: 1)], catchingUp: ["a"]),
        input(this, local: true, .disconnected, [terminal("c", created: 3)]),
    ])
    model.selectedTabID = "a"
    let dock = dockHost()
    dock.model = model
    dock.rootView.layoutSubtreeIfNeeded()
    let vim = try #require(dock.dockView.panel("term:a"))
    #expect(vim.title == "vim" && vim.aside == "Home Mac · catching up")
    #expect(dock.dockView.panel("term:c")?.aside == "This Mac · paused")
    try Snapshotter.png(of: dock.rootView, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a08-tabs.png"))
}
