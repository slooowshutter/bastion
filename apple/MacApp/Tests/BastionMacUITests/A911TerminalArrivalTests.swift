import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a911WithSetup(
    _ check: @MainActor (A962bApp, String, BNTerminalInfo) async throws -> Void
) async throws {
    try await withA962bApp { bench in
        try await bench.connect()
        try await bench.addWorkspace(chats: [])
        let app = bench.app
        let workspace = "w1"
        app.work.show(workspaceID: workspace, onHost: A962bApp.hostID)
        bench.dock.controller.home.leave()
        let setup = BNTerminalInfo.with {
            $0.workspaceID = workspace
            $0.terminalID = BastionID.make()
            $0.name = "Setup"
            $0.state = .running
            $0.epoch = 1
            $0.cols = 80
            $0.rows = 24
            $0.createdMs = 1
        }
        await bench.host.sendHost(.terminalUpserted(setup))
        try await a35Until("Setup is selected") { app.selectedTerminalID == setup.terminalID }
        let shell = BNTerminalInfo.with {
            $0 = setup
            $0.name = ""
            $0.terminalID = BastionID.make()
            $0.createdMs += 1
        }
        await bench.host.hold { if case .openTerminal = $0.body { true } else { false } }
        await bench.host.set { if case .openTerminal = $0.body { .terminal(shell) } else { nil } }
        try await check(bench, setup.terminalID, shell)
    }
}

@MainActor @Test func a911_aNewTabAppearsSelectedEvenWhenTheTerminalListWinsTheRace() async throws {
    try await a911WithSetup { bench, setup, shell in
        let app = bench.app
        let id = shell.terminalID
        app.addTab()
        try await a35Until("New Terminal was sent") { await bench.sent().contains("open_terminal") }
        await bench.host.sendHost(.terminalUpserted(shell))
        try await a35Until("the terminal stream is being followed") { app.surface(of: id) != nil }
        // A list event alone cannot identify which client opened this shell.
        #expect(app.host.model.tabs.map(\.id) == [setup])
        #expect(app.selectedTerminalID == setup)
        await bench.host.release()
        try await a35Until("the new tab is visible") { app.host.model.tabs.contains { $0.id == id } }
        let panel = DockAppHost.terminalPanelID(id)
        #expect(app.selectedTerminalID == id)
        #expect(bench.dock.dockView.model.group(holding: panel)?.active == panel)
        #expect(app.surface(of: id)?.window === bench.dock.window)
    }
}

@MainActor @Test func a911_failedOpenReleasesOtherClientsTabsWithoutTakingFocus() async throws {
    for disconnect in [false, true] {
        try await a911WithSetup { bench, setup, shell in
            let app = bench.app
            app.addTab()
            try await a35Until("New Terminal was sent") { await bench.sent().contains("open_terminal") }
            await bench.host.sendHost(.terminalUpserted(shell))
            var run = shell
            run.name = "Run"
            run.terminalID = BastionID.make()
            run.createdMs += 1
            await bench.host.sendHost(.terminalUpserted(run))
            try await a35Until("Run is independent of New Terminal") { app.host.model.tabs.contains { $0.id == run.terminalID } }
            #expect(app.host.model.tabs.map(\.id) == [setup, run.terminalID])
            if disconnect {
                let connection = try #require(app.hosts[A962bApp.hostID]?.connection)
                await connection.stop()
            } else {
                await bench.host.set { if case .openTerminal = $0.body { a35Error(.spawnFailed, "Unavailable") } else { nil } }
                await bench.host.release()
            }
            try await a35Until("no tab was lost") { app.host.model.tabs.contains { $0.id == shell.terminalID } }
            #expect(app.selectedTerminalID == setup)
        }
    }
}

@MainActor @Test func a911_aLateReplyCannotStealFocusFromTheNewerTerminal() async throws {
    try await a911WithSetup { bench, _, first in
        let app = bench.app
        let older = Task { try await app.newTerminal(onHost: A962bApp.hostID, workspaceID: first.workspaceID) }
        try await a35Until("first request") { await bench.sent().contains("open_terminal") }
        let second = BNTerminalInfo.with {
            $0 = first
            $0.terminalID = BastionID.make()
            $0.createdMs += 1
        }
        await bench.host.hold { _ in false }
        await bench.host.set { if case .openTerminal = $0.body { .terminal(second) } else { nil } }
        try await app.newTerminal(onHost: A962bApp.hostID, workspaceID: second.workspaceID)
        await bench.host.sendHost(.terminalUpserted(second))
        try await a35Until("newer tab selected") { app.selectedTerminalID == second.terminalID }
        await bench.host.sendHost(.terminalUpserted(first))
        await bench.host.set { if case .openTerminal = $0.body { .terminal(first) } else { nil } }
        await bench.host.release()
        let id = try await older.value
        try await a35Until("older terminal remains available") { app.host.model.tabs.contains { $0.id == id } }
        #expect(app.selectedTerminalID == second.terminalID)
    }
}

@MainActor @Test func a911_openDuringWelcomeDoesNotHideExistingShellsInTheFirstSnapshot() async throws {
    try await withFixApp { app, _ in
        let record = try #require(app.hosts["rec-box"]?.record)
        let existing = BNTerminalInfo.with {
            $0.terminalID = BastionID.make()
            $0.state = .running
            $0.epoch = 1
            $0.cols = 80
            $0.rows = 24
        }
        var newShell = existing
        newShell.terminalID = BastionID.make()
        let wire = WaitingForSnapshotHost(snapshot: .with { $0.terminals = [existing] }, terminal: newShell)
        app.dialer = { _ in wire }
        try await app.addHost(record)
        try await a35Until("welcome without the list") {
            guard await wire.waiting else { return false }
            return app.hosts[record.id]?.connectionState == .ready
        }
        let opening = Task { try await app.newTerminal(onHost: record.id) }
        try await a35Until("a request before the snapshot") { await wire.openingTerminal }
        try await wire.deliverSnapshot()
        try await a35Until("the host sent its first list") { app.surface(of: existing.terminalID) != nil }
        #expect(app.host.model.tabs.map(\.id) == [existing.terminalID])
        try await wire.deliverTerminal()
        let opened = try await opening.value
        #expect(opened == newShell.terminalID)
        #expect(app.host.model.tabs.map(\.id) == [existing.terminalID])
    }
}
