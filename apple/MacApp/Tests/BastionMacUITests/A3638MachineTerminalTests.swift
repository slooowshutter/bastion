import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3638Dialer: TransportDialer {
    let host: A35Host
    func dial() async throws -> any Transport { Link(host: host, id: await host.accept()) }

    struct Link: Transport {
        let host: A35Host
        let id: Int
        func close() async { await host.cut(id) }
        func send(_ frame: Data) async throws { try await host.received(id, frame) }
        func receive() async throws -> Data? {
            guard let frame = await host.next(id) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .welcome = message.body else { return frame }
            message.welcome.protocol = Limits.protocolVersion
            message.welcome.features = ["terminals"]
            message.welcome.hostID = "host-lab"
            message.welcome.os = "macos"
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor private func a3638Button(_ view: NSView, label: String = "Open a terminal on Lab Mac") -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityLabel?() == label { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private final class A3638Scene {
    let lab = A35Host()
    let app: AppModel
    let dock: DockAppHost
    let board: DashboardController
    let shell = BNTerminalInfo.with {
        $0.terminalID = BastionID.make()
        $0.state = .running
        $0.title = "Shell"
        $0.cols = 94
        $0.rows = 31
        $0.createdMs = 5
        $0.epoch = 1
    }
    var action: DashboardMachineTerminal { app.work.machineTerminal }

    init(_ app: AppModel, workspace: Bool = true, width: CGFloat = 1100) async throws {
        self.app = app
        dock = try #require(app.host as? DockAppHost)
        board = try #require(dock.controller.dashboard)
        let lab = lab
        app.makeConnection = nil
        app.dialer = { _ in A3638Dialer(host: lab) }
        var record = try #require(app.hosts["rec-home"]?.record)
        record.id = "lab"
        record.name = "Lab Mac"
        record.firstHostID = nil
        let reply = shell
        await lab.set { if case .openTerminal = $0.body { .terminal(reply) } else { nil } }
        try await app.addHost(record)
        try await a35Until("a second in-memory host") { app.hosts["lab"]?.state.epoch != nil }
        if workspace { app.work.show(workspaceID: "w-o2", onHost: "rec-home") }
        let model = board.model
        model.registeredApp = { [weak app] in app }
        // Machines opens at the Mac with current activity, distinct from the workspace.
        model.read = { DashboardState(leads: [
            DashboardAgent(id: "build", hostID: "lab", workspaceID: "job", name: "Build", model: "Agent", task: "Compile", status: .running)
        ]) }
        DashboardMachinesSource.register(.app(app), for: model)
        dock.controller.home.show(page: .machines)
        let view = board.view
        view.frame = NSRect(x: 0, y: 0, width: width, height: 1450)
        view.layoutSubtreeIfNeeded()
        try await a35Until("the in-depth machine is verified") {
            view.layoutSubtreeIfNeeded()
            return app.work.machineTerminal.canOpen("lab")
        }
    }

    func begin() async throws {
        await lab.hold { if case .openTerminal = $0.body { true } else { false } }
        let visit = action.visit
        action.open("lab", visit: visit)
        try #require(action.busy)
        try await a35Until("a home shell request") { await !self.requests().isEmpty }
    }

    func requests() async -> [BNOpenTerminal] {
        await lab.commands.compactMap { if case .openTerminal(let request) = $0.body { request } else { nil } }
    }
}

@MainActor @Test func a3638_openInDepthTargetsTheOtherHostAndShowsItsTabOnlyAfterTheReplyAndList() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await withA949App { bench in
                let app = bench.app
                let scene = try await A3638Scene(app, width: layout == .classic ? 360 : 1160)
                let view = scene.board.view
                try await a35Until("the accessible terminal action") { a3638Button(view) != nil }
                let button = try #require(a3638Button(view))
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3638-\(layout.rawValue).png")
                await scene.lab.hold { if case .openTerminal = $0.body { true } else { false } }
                try #require(button.accessibilityPerformPress?() == true)
                try await a35Until("one terminal on Lab Mac") { await scene.requests().count == 1 }
                scene.action.open("lab", visit: scene.action.visit)
                let id = scene.shell.terminalID
                if layout == .classic {
                    await scene.lab.sendHost(.terminalUpserted(scene.shell))
                    try await a35Until("terminal metadata first") { app.hosts["lab"]?.state.terminals.first?.id == id }
                    #expect(app.work.selected?.hostID == "rec-home" && app.selectedTerminalID != id)
                    await scene.lab.release()
                } else {
                    await scene.lab.release()
                    try await a35Until("command result first") { scene.action.message == "Waiting for the terminal list." }
                    try await a35Until("Stop waiting is keyboard and VoiceOver accessible") {
                        a3638Button(view, label: "Stop waiting") != nil
                    }
                    #expect(app.work.selected?.hostID == "rec-home" && app.selectedTerminalID != id)
                    await scene.lab.sendHost(.terminalUpserted(scene.shell))
                }
                try await a35Until("the exact terminal tab") { app.selectedTerminalID == id }
                #expect(app.work.selected == nil && app.work.currentHostID == "lab")
                #expect(!scene.dock.controller.home.isOn && !scene.action.busy)
                let panel = DockAppHost.terminalPanelID(id)
                #expect(scene.dock.dockView.model.group(holding: panel)?.active == panel)
                let surface = try #require(app.surface(of: id))
                #expect(scene.dock.window?.firstResponder === surface)
                #expect(await scene.requests() == [BNOpenTerminal()])
                let elsewhere: [BNOpenTerminal] = await bench.sent { if case .openTerminal(let request) = $0 { request } else { nil } }
                #expect(elsewhere.isEmpty)
            }
        }
    }
}

@MainActor @Test func a3638_firstShellCannotStealFocusBeforeReplyOrAfterNavigation() async throws {
    try await withA949App { bench in
        let app = bench.app
        let scene = try await A3638Scene(app, workspace: false)
        try await scene.begin()
        await scene.lab.sendHost(.terminalUpserted(scene.shell))
        try await a35Until("the list arrived") { app.hosts["lab"]?.state.terminals.first?.id == scene.shell.terminalID }
        #expect(app.selectedTerminalID == nil && scene.dock.controller.home.isOn)
        app.work.show(workspaceID: "w-o1", onHost: "rec-home")
        await scene.lab.release()
        try await a35Until("the late result") { !scene.action.busy }
        #expect(app.work.selectedWorkspaceID == "w-o1" && app.selectedTerminalID == nil)
        #expect(await scene.requests().count == 1)
    }
}

@MainActor @Test func a3638_staleUnverifiedFixtureAndUnsupportedMachinesSendNothingAndRefusalsAreVisible() async throws {
    try await withA949App { bench in
        let app = bench.app
        let scene = try await A3638Scene(app)
        let action = scene.action
        let visit = action.visit
        let original = try #require(app.hosts["lab"])
        app.hosts["lab"]?.record.firstHostID = nil
        action.open("lab", visit: visit)
        #expect(!action.busy)
        app.hosts["lab"] = original
        scene.board.model.isFixture = true
        action.open("lab", visit: visit)
        #expect(!action.busy)
        scene.board.model.isFixture = false
        app.hosts["lab"]?.features = []
        app.render()
        #expect(!action.canOpen("lab"))
        app.hosts["lab"] = original
        app.render()
        try await a35Until("terminals are supported again") { action.canOpen("lab") }
        action.open("lab", visit: visit)
        #expect(!action.busy)
        #expect(await scene.requests().isEmpty)
        await scene.lab.set { if case .openTerminal = $0.body { a35Error(.spawnFailed, "Unavailable") } else { nil } }
        action.open("lab", visit: action.visit)
        try await a35Until("a failed opening") { !action.busy && action.message != nil }
        #expect(action.message?.contains("refused") == true)
        #expect(app.work.selectedWorkspaceID == "w-o2")
    }
}

@MainActor @Test func a3638_disconnectAndWrongWorkspaceMetadataDoNotActivateATab() async throws {
    for drop in [false, true] {
        try await withA949App { bench in
            let scene = try await A3638Scene(bench.app)
            try await scene.begin()
            if drop {
                await scene.lab.cut(1)
            } else {
                var other = scene.shell
                other.workspaceID = "other"
                await scene.lab.sendHost(.terminalUpserted(other))
                await scene.lab.release()
            }
            try await a35Until("an unconfirmed opening") { !scene.action.busy }
            #expect(scene.action.message?.contains("could not be confirmed") == true)
            #expect(bench.app.work.selectedWorkspaceID == "w-o2")
            #expect(await scene.requests().count == 1)
        }
    }
}

@MainActor @Test func a3638_stopWaitingLeavesTheShellAloneAndItsLaterTabIsSelectable() async throws {
    try await withA949App { bench in
        let scene = try await A3638Scene(bench.app, workspace: false)
        let app = bench.app
        try await scene.begin()
        await scene.lab.release()
        try await a35Until("the host confirmed the command, not the list") { scene.action.waiting }
        scene.action.stopWaiting(visit: scene.action.visit)
        #expect(!scene.action.busy && !scene.action.waiting)
        let id = scene.shell.terminalID
        await scene.lab.sendHost(.terminalUpserted(scene.shell))
        try await a35Until("the background terminal has a tab") { app.surface(of: id) != nil }
        app.render()
        #expect(app.selectedTerminalID == nil && scene.dock.controller.home.isOn)
        scene.dock.controller.home.leave()
        app.select(id)
        scene.dock.rootView.layoutSubtreeIfNeeded()
        let surface = try #require(app.surface(of: id))
        #expect(app.selectedTerminalID == id)
        #expect(scene.dock.window?.firstResponder === surface)
        #expect(await scene.requests().count == 1)
        let closed = await scene.lab.commands.contains { if case .closeTerminal = $0.body { true } else { false } }
        #expect(!closed)
    }
}

@MainActor @Test func a3638_onlyTheMatchingRemovalEndsTheWaitBeforeOrAfterTheReply() async throws {
    for replyFirst in [true, false] {
        try await withA949App { bench in
            let scene = try await A3638Scene(bench.app)
            try await scene.begin()
            let id = scene.shell.terminalID
            let other = try #require(bench.app.hosts["rec-home"]?.connection)
            scene.action.removed(id, hostID: "rec-home", connection: other)
            if replyFirst {
                await scene.lab.release()
                try await a35Until("a matching terminal has not arrived") { scene.action.waiting }
            }
            await scene.lab.sendHost(.terminalRemoved(.with { $0.terminalID = id }))
            try await a35Until("the closing event") { (bench.app.hosts["lab"]?.state.seq ?? 0) > 0 }
            if !replyFirst { await scene.lab.release() }
            try await a35Until("the host removed the terminal") { !scene.action.busy }
            #expect(scene.action.message?.contains("closed") == true)
            #expect(bench.app.work.selectedWorkspaceID == "w-o2")
            #expect(await scene.requests().count == 1)
        }
    }
}

@MainActor @Test func a3638_goingBackToTheOriginalWorkspaceCannotResumeAnOldAction() async throws {
    try await withA949App { bench in
        let scene = try await A3638Scene(bench.app)
        try await scene.begin()
        bench.app.work.show(workspaceID: "w-o1", onHost: "rec-home")
        bench.app.work.show(workspaceID: "w-o2", onHost: "rec-home")
        await scene.lab.sendHost(.terminalUpserted(scene.shell))
        await scene.lab.release()
        try await a35Until("the previous opening has settled") { !scene.action.busy }
        #expect(bench.app.work.selectedWorkspaceID == "w-o2" && bench.app.selectedTerminalID == nil)
        #expect(await scene.requests().count == 1)
    }
}

@MainActor @Test func a3638_anInterveningSheetRetiresThePendingFocus() async throws {
    try await withA949App { bench in
        let scene = try await A3638Scene(bench.app)
        try await scene.begin()
        bench.app.archive.open()
        try #require(bench.app.archive.hasSheet)
        await scene.lab.sendHost(.terminalUpserted(scene.shell))
        await scene.lab.release()
        try await a35Until("the sheet kept its workspace") { !scene.action.busy }
        #expect(bench.app.archive.hasSheet)
        #expect(bench.app.work.selectedWorkspaceID == "w-o2")
        #expect(bench.app.selectedTerminalID == nil)
    }
}
