import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3845Host: Sendable {
    let reads = Shared(0)
    let probes = Shared(0)
    let refuse = Shared(false)
    let empty = Shared(false)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .readTailnet:
            reads.change { $0 += 1 }
            if refuse.value { return .error(.with { $0.code = .failedPrecondition; $0.message = "private host detail" }) }
            return .tailnet(.with {
                $0.host = "box"
                if !empty.value {
                    $0.devices = [
                        peer("desk", "100.64.0.1"), peer("studio", "100.64.0.2", online: false),
                        peer("ambiguous", "100.64.0.3"), peer("alias", "100.64.0.3"),
                        peer("mini", "100.64.0.4"), peer("ipv6", "fd7a:115c:a1e0::3"),
                    ]
                }
            })
        case .testLink:
            probes.change { $0 += 1 }
            return nil
        case .checkAgent(let check):
            return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedIn })
        case .readMachineHealth:
            return .machineHealth(.with { $0.os = "macos"; $0.keepAwake = .off })
        default:
            return nil
        }
    }

    private func peer(_ name: String, _ address: String, online: Bool = true) -> BNTailnetDevice {
        .with { $0.name = name; $0.address = address; $0.online = online; $0.os = "macOS" }
    }
}

private let host3845 = "rec-box"

@MainActor private func a3845Scene(
    _ host: A3845Host, _ test: @MainActor (AppModel, DockAppHost, GetStartedController) async throws -> Void
) async throws {
    try await withFixApp(answer: host.answer) { app, dock in
        try await a35Until("the in-memory Mac") { app.hosts[host3845]?.state.epoch != nil }
        app.hosts[host3845]?.welcomeOS = "macos"
        app.hosts[host3845]?.record.endpoint = .local(socketPath: "fixture")
        app.hosts[host3845]?.record.firstHostID = nil
        let setup = app.getStarted
        setup.show()
        dock.openGetStarted(setup.panel, alone: true)
        setup.send(.choose(machineID: host3845))
        try await a35Until("the setup tools") {
            setup.model.facts.tools[.claude]?.isReady == true && setup.model.facts.tools[.codex]?.isReady == true
        }
        setup.send(.next)
        try await a35Until("the existing sleep setting") { setup.sleepRow?.phase == .ready }
        #expect(setup.model.progress.current == .machine && host.reads.value == 0)
        try await test(app, dock, setup)
        #expect(host.probes.value == 0 && app.order == [host3845])
    }
}

@MainActor private func a3845Read(_ setup: GetStartedController) async throws {
    let findMacs = try #require(find(setup.view, "getStarted.tailnet.read") as? GSButton)
    #expect(findMacs.accessibilityPerformPress())
    findMacs.press()
    #expect((find(setup.view, "getStarted.tailnet.read") as? GSButton)?.isOff == true)
    try await a35Until("the explicit list finishes") {
        (find(setup.view, "getStarted.tailnet.read") as? GSButton)?.isOff == false
    }
}

@MainActor @Test func a3845_explicitReadHasUnambiguousRadiosAndOnlyPrefillsTheEditableSheet() async throws {
    let host = A3845Host()
    try await a3845Scene(host) { app, dock, setup in
        let window = try #require(dock.window)
        window.setContentSize(NSSize(width: 780, height: 660))
        dock.rootView.layoutSubtreeIfNeeded()
        let progress = setup.model.progress
        try await a3845Read(setup)
        setup.refresh()
        #expect(host.reads.value == 1 && app.addMachine == nil)
        let first = try #require(find(setup.view, "getStarted.tailnet.peer.0") as? NSButton)
        let offline = try #require(find(setup.view, "getStarted.tailnet.peer.1") as? NSButton)
        let mini = try #require(find(setup.view, "getStarted.tailnet.peer.2") as? NSButton)
        let v6 = try #require(find(setup.view, "getStarted.tailnet.peer.3") as? NSButton)
        let next = try #require(find(setup.view, "getStarted.tailnet.continue") as? GSButton)
        #expect(first.accessibilityRole() == .radioButton && first.accessibilityLabel() == "desk, 100.64.0.1")
        #expect(!offline.isEnabled && offline.accessibilityLabel()?.contains("Offline") == true)
        #expect(mini.accessibilityLabel() == "mini, 100.64.0.4" && !v6.isEnabled)
        #expect(find(setup.view, "getStarted.tailnet.peer.4") == nil)
        #expect(first.state == .off && mini.state == .off && next.isOff)
        first.performClick(nil)
        #expect(first.state == .on && mini.state == .off && !next.isOff)
        mini.performClick(nil)
        #expect(first.state == .off && mini.state == .on && app.addMachine == nil)
        dock.rootView.layoutSubtreeIfNeeded()
        next.scrollToVisible(next.bounds)
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(next.bounds.width >= next.width && !next.visibleRect.isEmpty)
        #expect(!first.bounds.isEmpty && first.frame.maxX < (first.superview?.bounds.width ?? 0))
        Attachment.record(try Snapshotter.png(of: dock.rootView, size: dock.rootView.bounds.size, scale: 1), named: "a3845-tailnet.png")
        dock.setSheet(NSView(frame: dock.rootView.bounds))
        next.press()
        dock.setSheet(nil)
        #expect(app.addMachine == nil)
        next.press()
        try await a35Until("the editable sheet") { app.addMachine != nil }
        let sheet = try #require(app.addMachine)
        let field = try #require(find(sheet.view, AddMachineID.name) as? NSTextField)
        #expect(field.stringValue == "100.64.0.4" && field.isEditable)
        let model = sheet.controller.model
        #expect(model.phase == .editing && model.canCheck && !model.canInstall)
        #expect(model.checks.isEmpty && model.steps.isEmpty && model.record == nil)
        #expect(setup.model.progress == progress && host.reads.value == 1)
        app.closeAddMachine()
    }
}

@MainActor @Test func a3845_refreshPageAndHostChangesForgetChoicesAndKeepManualAddAvailable() async throws {
    let host = A3845Host()
    try await a3845Scene(host) { app, _, setup in
        try await a3845Read(setup)
        let first = try #require(find(setup.view, "getStarted.tailnet.peer.0") as? NSButton)
        first.performClick(nil)
        let retained = try #require(find(setup.view, "getStarted.tailnet.continue") as? GSButton)
        setup.send(.back)
        setup.send(.next)
        retained.press()
        #expect(find(setup.view, "getStarted.tailnet.peer.0") == nil && host.reads.value == 1)
        try await a3845Read(setup)
        let pick = try #require(find(setup.view, "getStarted.tailnet.peer.0") as? NSButton)
        pick.performClick(nil)
        let next = try #require(find(setup.view, "getStarted.tailnet.continue") as? GSButton)
        app.hosts[host3845]?.welcomeHostID = "another-host"
        setup.refresh()
        next.press()
        #expect(find(setup.view, "getStarted.tailnet.peer.0") == nil && app.addMachine == nil)
        host.empty.change { $0 = true }
        app.hosts[host3845]?.welcomeHostID = "host-box"
        setup.refresh()
        try await a3845Read(setup)
        #expect((find(setup.view, "getStarted.tailnet.status") as? NSTextField)?.stringValue == "No other Macs found.")
        host.refuse.change { $0 = true }
        try await a3845Read(setup)
        let status = try #require(find(setup.view, "getStarted.tailnet.status") as? NSTextField)
        #expect(status.stringValue.contains("manually") && !status.stringValue.contains("private host detail"))
        app.hosts[host3845]?.connectionState = .disconnected
        setup.refresh()
        let read = try #require(find(setup.view, "getStarted.tailnet.read") as? GSButton)
        #expect(!read.isEnabled && read.isOff && host.reads.value == 4 && app.addMachine == nil)
        let add = try #require(find(setup.view, GetStartedID.addMachine) as? GSButton)
        add.press()
        #expect(app.addMachine?.controller.model.sshName == "" && app.addMachine?.controller.model.phase == .editing)
        app.closeAddMachine()
    }
}
