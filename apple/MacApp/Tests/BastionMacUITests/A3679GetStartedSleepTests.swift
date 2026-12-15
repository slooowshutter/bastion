import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3679Host: Sendable {
    let calls = Shared<[BNKeepAwake?]>([])
    let mode = Shared<BNKeepAwake>(.off)
    let refuse = Shared(false)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        let value: BNKeepAwake?
        switch command.body {
        case .readMachineHealth: value = nil
        case .setKeepAwake(let change): value = change.keepAwake
        case .checkAgent(let check):
            return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedIn })
        default: return nil
        }
        calls.change { $0.append(value) }
        if refuse.value { return .error(.with { $0.code = .failedPrecondition }) }
        if let value { mode.value = value }
        return .machineHealth(.with {
            $0.os = "macos"
            $0.keepAwake = mode.value
            $0.awakeHeld = mode.value != .off
            $0.comeBack = [.with { $0.id = "sleep"; $0.state = .off }]
        })
    }
}

private let host3679 = "rec-box"

@MainActor private func a3679CheckVisibility(_ control: NSView, in panel: GetStartedView) {
    #expect(control.window != nil && !control.isHiddenOrHasHiddenAncestor && !control.bounds.isEmpty)
    var ancestor = control.superview
    while let view = ancestor {
        let frame = control.convert(control.bounds, to: view)
        #expect(view.bounds.contains(frame))
        if view === panel { return }
        ancestor = view.superview
    }
    Issue.record("The control must belong to the visible setup panel")
}

@MainActor private func a3679Scene(
    _ host: A3679Host, firstRun: Bool = false,
    _ body: @MainActor (AppModel, DockAppHost, GetStartedController) async throws -> Void
) async throws {
    try await withFixApp(answer: { host.answer($0) }) { app, dock in
        try await a35Until("setup receives a machine") { app.hosts[host3679]?.state.epoch != nil }
        app.hosts[host3679]?.welcomeOS = "macos"
        let setup = app.getStarted
        setup.show()
        if firstRun { dock.openGetStarted(setup.panel, alone: true) }
        setup.send(.choose(machineID: host3679))
        try await a35Until("the chosen Mac's tools arrive") {
            setup.model.facts.tools[.claude]?.isReady == true && setup.model.facts.tools[.codex]?.isReady == true
        }
        #expect(setup.model.progress.current == .welcome && setup.sleepRow == nil && host.calls.value.isEmpty)
        setup.send(.next)
        #expect(setup.model.progress.current == .machine && setup.model.canContinue)
        try await body(app, dock, setup)
    }
}

@MainActor @Test func a3679_visibleSetupReadsOnceAndUsesOnlyConfirmedSwitchStates() async throws {
    let host = A3679Host()
    try await a3679Scene(host, firstRun: true) { _, dock, setup in
        try await a35Until("the owner's sleep setting") { setup.sleepRow?.phase == .ready }
        let row = try #require(setup.sleepRow)
        setup.refresh()
        setup.refresh()
        #expect(host.calls.value == [nil] && row.status?.text == "Can sleep when idle")
        let window = try #require(dock.window)
        let button = try #require(find(setup.view, "getStarted.sleep.switch") as? ProjectsSwitchButton)
        window.setContentSize(NSSize(width: 1080, height: 720))
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(button.window === window && button.isEnabled && !button.isOn)
        a3679CheckVisibility(button, in: setup.view)
        #expect(button.accessibilityLabel() == "Keep Box awake while agents work")
        #expect(button.accessibilitySubrole() == .switch)
        dock.setSheet(NSView(frame: dock.rootView.bounds))
        setup.refresh()
        _ = button.accessibilityPerformPress()
        #expect(setup.sleepRow === row && row.phase == .ready && row.status?.mode == .off)
        dock.setSheet(nil)
        #expect(host.calls.value == [nil])
        #expect(button.accessibilityPerformPress())
        #expect(!button.accessibilityPerformPress() && row.phase == .saving && row.status?.mode == .off)
        try await a35Until("the confirmed work-only setting") { row.phase == .saved }
        #expect(row.status?.text == "Kept awake while work runs")
        let changed = try #require(find(setup.view, "getStarted.sleep.switch") as? ProjectsSwitchButton)
        #expect(changed.isOn && host.calls.value == [nil, .whileWorkRuns])
        dock.rootView.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: dock.rootView, size: dock.rootView.bounds.size, scale: 1), named: "a3679-setup.png")
        #expect(window.makeFirstResponder(changed))
        changed.keyDown(with: try #require(keyEvent(" ", code: 49)))
        #expect(row.phase == .saving)
        try await a35Until("the confirmed off setting") { row.phase == .saved && row.status?.mode == .off }
        #expect(host.calls.value == [nil, .whileWorkRuns, .off])
        #expect(setup.model.progress.current == .machine && setup.model.canContinue)
    }
}

@MainActor @Test func a3679_refusalRetryAndAlwaysUseTheSelectedMachinesSettings() async throws {
    let host = A3679Host()
    try await a3679Scene(host, firstRun: true) { app, dock, setup in
        try await a35Until("the live switch") { setup.sleepRow?.phase == .ready }
        let row = try #require(setup.sleepRow)
        host.refuse.value = true
        row.change(from: .off, on: true)
        row.change(from: .off, on: true)
        try await a35Until("the Mac's refusal") { if case .failed = row.phase { true } else { false } }
        #expect(row.status == nil && find(setup.view, "getStarted.sleep.switch") == nil)
        host.refuse.value = false
        host.mode.value = .always
        let retry = try #require(find(setup.view, "getStarted.sleep.retry") as? GSButton)
        retry.press()
        retry.press()
        try await a35Until("the newly reported Always mode") { row.status?.mode == .always }
        #expect(find(setup.view, "getStarted.sleep.switch") == nil)
        var page: SettingsPageID?
        app.openSettings = { page = $0 }
        let settings = try #require(find(setup.view, "getStarted.sleep.settings") as? GSButton)
        settings.press()
        #expect(page == .machines)
        row.change(from: .always, on: false)
        #expect(row.phase == .ready && host.calls.value == [nil, .whileWorkRuns, nil])
        dock.window?.setContentSize(NSSize(width: 940, height: 680))
        dock.rootView.layoutSubtreeIfNeeded()
        a3679CheckVisibility(settings, in: setup.view)
        Attachment.record(try Snapshotter.png(of: dock.rootView, size: dock.rootView.bounds.size, scale: 1), named: "a3679-always.png")
    }
}

@MainActor @Test func a3679_leavingTheStepOrHidingTheTabCancelsTheOldControl() async throws {
    let host = A3679Host()
    try await a3679Scene(host) { _, dock, setup in
        try await a35Until("a live setting") { setup.sleepRow?.phase == .ready }
        let row = try #require(setup.sleepRow)
        let button = try #require(find(setup.view, "getStarted.sleep.switch") as? ProjectsSwitchButton)
        row.change(from: .off, on: true)
        setup.send(.next)
        #expect(row.status == nil && setup.sleepRow == nil)
        _ = button.accessibilityPerformPress()
        setup.send(.back)
        try await a35Until("a fresh setting") { setup.sleepRow?.phase == .ready }
        let fresh = try #require(setup.sleepRow)
        #expect(row !== fresh && host.calls.value == [nil, nil])
        let target = try #require(dock.dockView.model.group(holding: GetStartedController.panelID)?.id)
        dock.dockView.change { $0.move(DockAppHost.searchID, to: target, at: 0) }
        #expect(setup.view.window == nil && setup.sleepRow == nil)
        fresh.change(from: .off, on: true)
        setup.show()
        try await a35Until("reopening the setup rereads the report") { setup.sleepRow?.phase == .ready }
        dock.closeGetStarted()
        #expect(setup.sleepRow == nil && host.calls.value == [nil, nil, nil])
    }
}

@MainActor @Test func a3679_selectingAnotherRecordNeverTransfersTheSwitch() async throws {
    let host = A3679Host()
    try await a3679Scene(host) { app, _, setup in
        try await a35Until("the original Mac") { setup.sleepRow?.phase == .ready }
        let row = try #require(setup.sleepRow)
        let button = try #require(find(setup.view, "getStarted.sleep.switch") as? ProjectsSwitchButton)
        let order = app.order
        defer { app.hosts["other"] = nil; app.order = order }
        var alias = try #require(app.hosts[host3679])
        alias.record.id = "other"
        alias.record.name = "Other"
        app.hosts["other"] = alias
        app.order.append("other")
        setup.refresh()
        setup.send(.choose(machineID: "other"))
        #expect(setup.model.chosen?.id == "other" && setup.sleepRow == nil)
        _ = button.accessibilityPerformPress()
        row.change(from: .off, on: true)
        #expect(row.status == nil && host.calls.value == [nil])
        app.hosts["other"] = nil
        app.order = order
        setup.refresh()
        setup.send(.choose(machineID: host3679))
        try await a35Until("the original Mac rechecked") { setup.sleepRow?.phase == .ready }
        #expect(setup.sleepRow !== row && host.calls.value == [nil, nil])
    }
}

@MainActor @Test func a3679_untrustedOrOfflineMachinesAndChangedIdentitiesCannotUseTheOldMode() async throws {
    let host = A3679Host()
    try await a3679Scene(host) { app, _, setup in
        try await a35Until("a trusted Mac") { setup.sleepRow?.phase == .ready }
        let row = try #require(setup.sleepRow)
        let original = try #require(app.hosts[host3679])
        app.hosts[host3679]?.record.firstHostID = "another-host"
        row.change(from: .off, on: true)
        setup.refresh()
        #expect(setup.sleepRow == nil && row.status == nil)
        app.hosts[host3679] = original
        app.hosts[host3679]?.connectionState = .disconnected
        setup.refresh()
        #expect(setup.sleepRow == nil && find(setup.view, "getStarted.sleep.switch") == nil)
        app.hosts[host3679] = original
        app.hosts[host3679]?.welcomeOS = "linux"
        setup.refresh()
        #expect(setup.sleepRow == nil)
        app.hosts[host3679] = original
        setup.refresh()
        try await a35Until("the original Mac again") { setup.sleepRow?.phase == .ready }
        let fresh = try #require(setup.sleepRow)
        app.hosts[host3679]?.record.deviceID = "another-device"
        fresh.change(from: .off, on: true)
        row.change(from: .off, on: true)
        #expect(fresh.status == nil && host.calls.value == [nil, nil])
    }
}
