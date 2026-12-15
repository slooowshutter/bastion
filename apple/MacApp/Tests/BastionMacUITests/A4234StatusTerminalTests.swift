import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4234_runningTerminalFollowsOnlyTheVerifiedWorkspaceSample() async throws {
    let project = BastionID.make(), space = BastionID.make(), other = BastionID.make()
    let created: UInt64 = 1_787_400_000_000
    let snapshot = BNHostSnapshot.with { state in
        state.projects = [.with { $0.projectID = project; $0.name = "Notes"; $0.kind = .folder }]
        state.workspaces = [space, other].map { id in
            .with {
                $0.workspaceID = id; $0.projectID = project; $0.name = "Reports"
                $0.state = .ready; $0.createdMs = created
            }
        }
    }
    try await withFixApp(snapshot: snapshot) { app, dock in
        let box = "rec-box"
        try await a35Until("the live host and its workspaces") {
            LiveMachineTarget.resolve(box, in: app) != nil && app.hosts[box]?.work.workspaces.count == 2
        }
        app.work.show(workspaceID: space, onHost: box)
        let reader = AppStatusReader(app: app, dock: dock)
        let original = try #require(app.hosts[box])
        defer { app.hosts[box] = original }
        func terminal(_ workspace: String, _ order: UInt64, _ name: String) -> TerminalRecord {
            TerminalRecord(id: BastionID.make(), title: "build --verbose", folder: "", state: .running,
                           epoch: 1, cols: 80, rows: 24, createdMs: created + order, restarts: 0,
                           workspaceID: workspace, name: name)
        }
        let first = terminal(space, 1, "shell")
        var second = terminal(space, 2, "web")
        var elsewhere = terminal(other, 3, "other")
        elsewhere.foregroundCommand = true
        @MainActor func item(_ rows: [TerminalRecord]) throws -> StatusBarItem {
            app.hosts[box]?.state.terminals = rows
            return try #require(AppStatusWords.terminals(reader.read(), .none))
        }
        let plain = try item([first, second, elsewhere])
        #expect(plain.text == "2 terminals" && plain.detail == nil && plain.tone == .plain)
        #expect(plain.tooltip == "2 terminals in this workspace: shell and web")
        second.foregroundCommand = true
        let checked = try item([first, second, elsewhere])
        #expect(checked.text == "2 terminals" && checked.detail == "web running" && checked.tone == .accent)
        #expect(checked.tooltip == "2 terminals in this workspace: shell and web (running at last check)")
        second.foregroundCommand = false
        #expect(try item([first, second]).detail == nil)
        second.foregroundCommand = true
        for name in ["", "build --verbose", "shell", "source/scripts"] {
            second.name = name
            let neutral = try item([first, second])
            #expect(neutral.detail == "Terminal 2 running")
            #expect(neutral.tooltip == "2 terminals in this workspace: shell and Terminal 2 (running at last check)")
        }
        var invalid = second
        invalid.epoch = 0
        #expect(try item([first, invalid]).detail == nil)
        invalid = second
        invalid.createdMs = created - 1
        #expect(try item([first, invalid]).detail == nil)
        #expect(try item([first, second, second]).detail == nil)
        app.hosts[box]?.connectionState = .disconnected
        #expect(try item([first, second]).tone == .plain)
        app.hosts[box] = original
        app.hosts[box]?.welcomeHostID = "another-host"
        #expect(try item([first, second]).detail == nil)
        #expect(dock.rootView.window?.isVisible != true)
    }
}

@MainActor @Test func a4234_narrowBarUpdatesTheSampleAndStillOpensTheFirstTerminal() throws {
    let suite = "a4234-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = StatusBarSettings(defaults: defaults)
    settings.style = "hairline"
    for id in StatusBarItem.ID.allCases { settings.set(id, on: id == .terminals) }
    var opened = [String]()
    var actions = AppStatusActions.none
    actions.showTerminal = { opened.append($0) }
    final class Sample { var state = AppStatusState() }
    let sample = Sample()
    sample.state.terminals = [.init(id: "first", title: "shell"), .init(id: "second", title: "web", runningAtLastCheck: true)]
    let source = AppStatusSource(settings: settings, actions: actions) { sample.state }
    let bar = StatusBarView(source: source)
    let size = NSSize(width: 255, height: bar.height)
    let window = host(bar, size: size)
    defer { window.close() }
    let button = try #require(bar.shown.first { $0.item.id == .terminals })
    #expect(button.accessibilityLabel() == "2 terminals in this workspace: shell and web (running at last check)")
    #expect(button.accessibilityPerformPress() && opened == ["first"])
    let image = try Snapshotter.png(of: bar, size: size, scale: 1)
    #expect(!image.isEmpty)
    Attachment.record(image, named: "a4234-terminal.png")
    sample.state.terminals[1].runningAtLastCheck = false
    source.refresh()
    #expect(button.item.detail == nil && button.item.tone == .plain)
    #expect(button.toolTip == "2 terminals in this workspace: shell and web")
    #expect(!window.isVisible)
}
