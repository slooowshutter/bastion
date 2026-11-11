import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A8: the same tab title on two machines, and the menu
// when no machine is connected. The acceptance tests are in `A08TabsTests.swift`.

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

@MainActor @Test func a08_theSameTitleOnTwoMachinesGivesTwoTabs() {
    let tabs = TerminalTabs.tabs(for: [
        input(home, local: false, .ready, [terminal("a", title: "zsh", created: 1)]),
        input(this, local: true, .ready, [terminal("b", title: "zsh", created: 2)]),
    ])
    #expect(tabs.map(\.title) == ["zsh", "zsh"])
    #expect(tabs.map(\.hostID) == ["home", "this"], "the same title does not merge two machines")
    #expect(Set(tabs.map(\.id)) == ["a", "b"])
}

@MainActor @Test func a08_theMenuWithNoHostsHasOneDisabledLine() throws {
    _ = NSApplication.shared
    let menu = TerminalTabs.newTerminalMenu(hosts: [], onPick: { _ in })
    #expect(menu.items.count == 1)
    let item = try #require(menu.items.first)
    #expect(item.title == "No machine is connected")
    #expect(item.isEnabled == false)
    #expect(menu.autoenablesItems == false)
}
