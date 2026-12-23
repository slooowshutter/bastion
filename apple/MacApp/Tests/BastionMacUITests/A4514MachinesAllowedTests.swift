import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4514MachinesAllowedTests {
    private let id = "rec-box"
    private func file(_ app: AppModel) -> URL {
        app.config.hostsFile.deletingLastPathComponent().appendingPathComponent("device-allow.json")
    }

    private func mount(_ app: AppModel, _ dock: DockAppHost, layout: PageLayout) async throws
        -> (DashboardController, DashboardMachinesSource, DashboardWorkspaceChoice)
    {
        try await a35Until("Box has a snapshot") { WorkspaceMachineDefault(app).machine(for: id) != nil }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        board.model.layout = { layout }
        let source = DashboardMachinesSource.app(app, room: { nil })
        DashboardMachinesSource.register(source, for: board.model)
        dock.controller.home.show(page: .machines)
        board.view.frame = NSRect(x: 0, y: 0, width: layout == .classic ? 1160 : 360, height: 2300)
        try await a35Until("Box is in front") {
            board.view.layoutSubtreeIfNeeded()
            return source.load.state(for: id) == .closed
        }
        board.model.noteNeedsYouWindow(visible: true)
        let choice = try #require(DashboardWorkspaceChoice(id, preference: WorkspaceMachineDefault(app), source: source))
        return (board, source, choice)
    }

    private func node(_ view: NSView, _ key: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let next = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == "dashboard.machines.allowed." + key { return next }
            nodes += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    @Test func a4514_bothLayoutsRemoveOnlyTheSafeLocalEntryAndFollowSettings() async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
        for layout in PageLayout.allCases {
            let sent = Shared(0)
            try await withFixApp(answer: { command in
                switch command.body {
                case .runDeviceCommand, .answerDeviceRun, .registerDevice: sent.change { $0 += 1 }
                default: break
                }
                return nil
            }) { app, dock in
                var store = try DeviceAllowList(file: file(app))
                for (command, cwd) in [("swift test", "/work"), ("cat .env", ""), ("echo\u{202E}ok", ""), ("ls", "/é"), ("ls", "/e\u{301}"), ("whoami", "")] {
                    try store.add(hostRecord: id, command: command, cwd: cwd, now: Date())
                }
                app.startDeviceRequests()
                let (board, _, choice) = try await mount(app, dock, layout: layout)
                let list = try #require(DashboardAllowedCommands(app, for: choice.record))
                #expect(list.count == 6 && list.disabled != nil)
                #expect(list.rows.map(\.label) == ["swift test", "whoami"])
                let view = board.view
                try await a35Until("the second safe entry") { node(view, "remove.1") != nil }
                #expect(node(view, "remove.2") == nil)
                let button = try #require(node(view, "remove.0"))
                #expect(button.accessibilityLabel?() == "Remove swift test in /work from this Mac’s Always list")
                try #require(button.accessibilityPerformPress?() == true)
                try await a35Until("confirmed after removal") { node(view, "result") != nil && node(view, "remove.1") == nil }
                let updated = try DeviceAllowList(file: file(app))
                #expect(updated.entries(hostRecord: id).map(\.command) == ["cat .env", "echo\u{202E}ok", "ls", "ls", "whoami"])
                let remaining = try #require(app.alwaysAllow?.first?.entries.last)
                ApprovalsFeed.of(app).remove(remaining)
                try await a35Until("Settings removed the other visible command") { node(view, "remove.0") == nil }
                #expect(app.alwaysAllow?.first?.entries.count == 4 && sent.value == 0)
            }
        }
    }

    @Test func a4514_duplicateTriplesAndUnreadListsNeverOfferRemoval() async throws {
        try await withFixApp { app, _ in
            let record = try #require(app.hosts[id]?.record)
            #expect(DashboardAllowedCommands(app, for: record) == nil)
            let entries: [[String: Any]] = [1, 2].map { ["host_record": id, "command": "whoami", "cwd": "", "added_ms": $0] }
            let data: [String: Any] = ["version": 1, "entries": entries]
            try JSONSerialization.data(withJSONObject: data).write(to: file(app))
            app.startDeviceRequests()
            let list = try #require(DashboardAllowedCommands(app, for: record))
            #expect(list.count == 2 && list.rows.isEmpty)
        }
    }

    @Test func a4514_retainedControlCannotRemoveAnotherPairOrNewGrant() async throws {
        let lab = A3997Fixture(kind: "string")
        try await withFixApp { app, dock in
            var store = try DeviceAllowList(file: file(app))
            try store.add(hostRecord: id, command: "whoami", cwd: "", now: Date(timeIntervalSince1970: 1))
            try store.add(hostRecord: "rec-lab", command: "whoami", cwd: "/lab", now: Date())
            app.startDeviceRequests()
            app.dialer = { _ in lab }
            var record = try #require(app.hosts[id]?.record)
            record.id = "rec-lab"
            record.firstHostID = lab.hostID
            try await app.addHost(record)
            try await a35Until("the other Box has paired") { WorkspaceMachineDefault(app).choices.count == 3 }
            let (board, source, choice) = try await mount(app, dock, layout: .classic)
            let row = try #require(DashboardAllowedCommands(app, for: choice.record)?.rows.first)
            let other = try #require(DashboardAllowedCommands(app, for: record)?.rows.first)
            #expect(!DashboardAllowedCommands.remove(other, for: choice, in: source))
            board.model.noteNeedsYouWindow(visible: false)
            #expect(!DashboardAllowedCommands.remove(row, for: choice, in: source))
            board.model.noteNeedsYouWindow(visible: true)
            app.hosts[id]?.record.deviceID = BastionID.make()
            #expect(!DashboardAllowedCommands.remove(row, for: choice, in: source))
            app.hosts[id]?.record = choice.record
            try #require(app.removeAllowed(row.entry) == nil)
            var changed = try DeviceAllowList(file: file(app))
            try changed.add(hostRecord: id, command: "whoami", cwd: "", now: Date())
            app.devices = nil
            app.startDeviceRequests()
            #expect(!DashboardAllowedCommands.remove(row, for: choice, in: source))
            let replacement = try #require(DashboardAllowedCommands(app, for: choice.record)?.rows.first)
            source.load.show(record.id, from: source)
            #expect(!DashboardAllowedCommands.remove(replacement, for: choice, in: source))
            #expect(app.alwaysAllow?.flatMap(\.entries).count == 2)
        }
    }
}
