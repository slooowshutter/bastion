import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private struct A4559Pair {
    let first = A3997Fixture(kind: "string")
    let second = A3997Fixture(kind: "string")

    func reads(_ mac: A3997Fixture) async -> [BNCheckAgent] {
        await mac.wire.commands.compactMap {
            if case .checkAgent(let check) = $0.command.body { return check }
            return nil
        }
    }

    func mount(
        layout: PageLayout,
        _ test: @MainActor (AppModel, DashboardController, DashboardToolsSource, DashboardSetupChecks) async throws -> Void
    ) async throws {
        try await withFixApp { app, dock in
            let order = app.order
            let pasteboard = NSPasteboard.withUniqueName()
            app.chat.pasteboard = pasteboard
            defer { pasteboard.releaseGlobally() }
            for (id, name, mac) in [("home", "Home", first), ("studio", "Studio", second)] {
                await mac.wire.set { command in
                    guard case .checkAgent(let check) = command.body,
                          var status = AgentSamples.statuses[check.agentID] else { return nil }
                    if id == "studio", check.agentID != "codex" { status.found = false }
                    status.loginHint = "private sign-in hint"
                    return .agentStatus(status)
                }
                app.dialer = { _ in mac }
                var record = try #require(app.hosts["rec-box"]?.record)
                record.id = id
                record.name = name
                record.firstHostID = mac.hostID
                try await app.addHost(record)
                try await a35Until("host snapshot and pairing") {
                    app.hosts[id]?.toolSnapshotGeneration != nil &&
                        LiveMachineTarget.resolve(id, in: app)?.welcome == mac.hostID
                }
                app.hosts[id]?.verifiedClockOffset = 0
                app.hosts[id]?.work.agents = AgentSamples.agents
            }
            app.order = ["home", "studio"] + order
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { layout }
            let source = DashboardToolsSource.app(app)
            DashboardToolsSource.register(source, for: model)
            let setup = try #require(source.setup)
            dock.controller.window?.setContentSize(NSSize(width: layout == .classic ? 620 : 1120, height: 1150))
            board.open(page: .tools)
            board.view.layoutSubtreeIfNeeded()
            model.noteNeedsYouWindow(visible: true)
            model.refresh()
            model.objectWillChange.send()
            try await a35Until("both sockets prepared locally") {
                board.view.layoutSubtreeIfNeeded()
                return setup.ready
            }
            #expect(await reads(first).isEmpty)
            #expect(await reads(second).isEmpty)
            try await test(app, board, source, setup)
        }
    }
}

@MainActor @Test func a4559_orderSkipRestoreAndCopyAreExplicitOnTheDestination() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let enabled = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: enabled), with: key) }

    let pair = A4559Pair()
    try await pair.mount(layout: .classic) { app, board, source, setup in
        @MainActor func node(_ key: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [board.view]
            var seen: [ObjectIdentifier: AnyObject] = [:]
            while let item = pending.popLast() {
                guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                if item.accessibilityIdentifier?() == "dashboard.setup." + key { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        @MainActor func press(_ key: String) async throws {
            try await a35Until("visible setup button \(key)") { node(key) != nil }
            try #require(node(key)?.accessibilityPerformPress?() == true)
        }
        try await press("check")
        try await a35Until("explicit paired result") { setup.report != nil }
        let plan = try #require(setup.report)
        #expect(plan.first.name == "Home" && plan.second.name == "Studio")
        #expect(plan.steps.map(\.id) == ["claude", "opencode"])
        #expect(plan.loggedOut == ["Codex"])
        for mac in [pair.first, pair.second] {
            let requests = await pair.reads(mac)
            #expect(requests.map(\.agentID) == ["claude", "codex", "opencode"])
            #expect(requests.allSatisfy { $0.account == "a" })
        }
        try await a35Until("accessible movement buttons") { node("up.opencode") != nil }
        let stale = setup.revision
        #expect(node("up.opencode")?.accessibilityLabel?() == "Move OpenCode up")
        try await press("up.opencode")
        try await a35Until("move one step") { setup.report?.steps.first?.id == "opencode" }
        setup.perform(.copy("claude"), revision: stale)
        #expect(app.chat.pasteboard.string(forType: .string) == nil)
        let reordered = setup.revision
        #expect(!setup.reorder("opencode", key: .upArrow, modifiers: .option, revision: reordered))
        #expect(!setup.reorder("opencode", key: .downArrow, modifiers: [.option, .shift], revision: reordered))
        #expect(!setup.reorder("opencode", key: .downArrow, modifiers: .option, revision: stale))
        #expect(setup.reorder("opencode", key: .downArrow, modifiers: .option, revision: reordered))
        try await a35Until("move by keyboard") { setup.report?.steps == plan.steps }
        try await press("skip.opencode")
        try await a35Until("skip one step") { setup.report?.skipped.map(\.id) == ["opencode"] }
        try await press("restore.opencode")
        try await a35Until("restore last") { setup.report?.steps == plan.steps }
        try await press("copy.claude")
        try await a35Until("copy the single install command") {
            app.chat.pasteboard.string(forType: .string) == AgentInstall.commands["claude"]
        }
        #expect(setup.message?.contains("Studio") == true)
        #expect(setup.report == plan)
        #expect(await pair.reads(pair.second).count == 3)
        try await press("check")
        try await a35Until("a cached report still lists both installs") {
            let count = await pair.reads(pair.second).count
            return count == 6 && setup.report == plan
        }
        #expect(source.checkMacs.first?.checks["claude"] == .unchecked)
    }
}

@MainActor @Test func a4559_oldCheckAndOldActionsCannotFollowAChangedRegistryOrVisit() async throws {
    let pair = A4559Pair()
    try await pair.mount(layout: .notion) { app, board, source, setup in
        await pair.first.wire.hold { if case .checkAgent = $0.body { true } else { false } }
        setup.perform(.check, revision: setup.revision)
        try await a35Until("first check is held") { await pair.reads(pair.first).count == 1 }
        let initial = try #require(app.hosts["studio"])
        app.hosts["studio"]?.work.agents[0].name = "Replaced"
        source.refreshChecks()
        await pair.first.wire.release()
        try await a35Until("new pair ready") { setup.ready && !setup.checking }
        #expect(setup.report == nil)
        #expect(await pair.reads(pair.second).isEmpty)
        app.hosts["studio"] = initial
        source.refreshChecks()
        try await a35Until("original registry ready") { setup.ready }
        await pair.second.wire.set { command in
            guard case .checkAgent(let check) = command.body, var status = AgentSamples.statuses[check.agentID] else { return nil }
            if check.agentID == "claude" { status.account = "other" }
            if check.agentID == "opencode" { status.found = false }
            return .agentStatus(status)
        }
        setup.perform(.check, revision: setup.revision)
        try await a35Until("one invalid check remains unconfirmed") { setup.report != nil }
        #expect(setup.report?.second.checks["claude"] == .unknown)
        #expect(setup.report?.steps.map(\.id) == ["opencode"])
        let prior = setup.revision
        app.hosts["studio"]?.verifiedClockOffset = 1
        setup.perform(.copy("opencode"), revision: prior)
        #expect(setup.report == nil)
        source.refreshChecks()
        try await a35Until("new clock") { setup.ready }
        #expect(setup.report == nil)
        let next = try #require(DashboardCheckPair(source.checkMacs, previous: nil))
        setup.select(next.selecting(next.second, first: true))
        try await a35Until("swap direction") { setup.ready }
        setup.perform(.check, revision: setup.revision)
        try await a35Until("opposite direction") { setup.report?.second.id == "home" }
        #expect(setup.report?.steps.isEmpty == true)
        board.open(page: .overview)
        setup.perform(.copy("opencode"), revision: prior)
        #expect(setup.report == nil)
        #expect(app.chat.pasteboard.string(forType: .string) == nil)
    }
}
