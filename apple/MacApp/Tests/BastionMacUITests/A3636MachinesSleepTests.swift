import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private struct A3636Script: Sendable {
    let calls = Shared<[BNKeepAwake?]>([])
    let mode = Shared<BNKeepAwake>(.off)
    let refuse = Shared(false)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        let setting: BNKeepAwake?
        switch command.body {
        case .readMachineHealth: setting = nil
        case .setKeepAwake(let change): setting = change.keepAwake
        default: return nil
        }
        calls.change { $0.append(setting) }
        if refuse.value { return .error(.with { $0.code = .failedPrecondition }) }
        if let setting { mode.value = setting }
        var report = BNMachineHealth()
        report.os = "macos"
        report.keepAwake = mode.value
        report.awakeHeld = mode.value != .off
        report.comeBack = [.with { $0.id = "sleep"; $0.state = .off }]
        return .machineHealth(report)
    }
}

private let host3636 = "rec-box"

@MainActor private func a3636Bench(
    _ script: A3636Script,
    test: @MainActor (AppModel, DashboardModel, DashboardMachinesSource) async throws -> Void
) async throws {
    var sample = try A949AppBench.snapshot()
    sample.chats[0].state = .running
    try await withFixApp(snapshot: sample, answer: { script.answer($0) }) { app, _ in
        try await a35Until("the in-memory Mac's snapshot") { app.hosts[host3636]?.work.chats.count == 1 }
        app.hosts[host3636]?.welcomeOS = "macos"
        let defaults = MemoryDefaults()
        let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
        model.page = .machines
        model.registeredApp = { [weak app] in app }
        model.read = { DashboardState.make(hosts: app.work.hosts(), dots: app.chat.railDots()) }
        model.refresh()
        let source = DashboardMachinesSource.app(app)
        DashboardMachinesSource.register(source, for: model)
        try await test(app, model, source)
    }
}

@MainActor @Test func a3636_runningCountsRequireAnUnambiguousMacAndChat() async throws {
    let script = A3636Script()
    try await a3636Bench(script) { app, _, source in
        #expect(source.verifiedHost(host3636) == nil)
        source.watch(true)
        defer { source.watch(false) }
        try await a35Until("the reported sleep risk") { source.sleepRows[host3636]?.phase == .ready }
        let row = try #require(source.sleepRows[host3636])
        #expect(row.status?.text == "Can sleep while 1 agent works")
        #expect(row.status?.warning == true)
        let host = try #require(app.hosts[host3636])
        app.hosts[host3636]?.work.chats.removeAll()
        source.refreshSleep()
        #expect(row.status?.text == "Can sleep when idle" && row.status?.warning == false)
        app.hosts[host3636] = host
        var ambiguous = host
        ambiguous.work.chats += host.work.chats
        #expect(DashboardMachineSleep.running(on: ambiguous, in: app) == nil)
        ambiguous.work.chats = [.with { $0.chatID = "else"; $0.workspaceID = "absent"; $0.state = .running }]
        #expect(DashboardMachineSleep.running(on: ambiguous, in: app) == nil)
        app.hosts[host3636]?.record.firstHostID = "replacement"
        #expect(source.verifiedHost(host3636) == nil)
        row.change(from: .off, on: true)
        source.refreshSleep()
        #expect(source.sleepRows.isEmpty && row.status == nil)
        app.hosts[host3636] = host
        app.hosts[host3636]?.connectionState = .disconnected
        #expect(source.verifiedHost(host3636) == nil)
        app.hosts[host3636] = host
        #expect(script.calls.value == [nil])
    }
}

@MainActor @Test func a3636_staleHiddenAndReplacedCardsCannotAct() async throws {
    let script = A3636Script()
    try await a3636Bench(script) { app, model, source in
        source.watch(true)
        defer { source.watch(false) }
        try await a35Until("the first report") { source.sleepRows[host3636]?.phase == .ready }
        let original = try #require(app.hosts[host3636])
        let first = try #require(source.sleepRows[host3636])
        source.refreshSleep()
        source.refreshSleep()
        #expect(script.calls.value == [nil])
        model.registeredApp = { nil }
        first.change(from: .off, on: true)
        #expect(first.status == nil)
        model.registeredApp = { [weak app] in app }
        first.change(from: .off, on: true)
        #expect(first.phase == .saving)
        source.watch(false)
        first.change(from: .off, on: true)
        #expect(source.sleepRows.isEmpty)
        let replacement = try await a923Connect(A923Host(version: 1))
        app.hosts[host3636]?.connection = replacement
        source.watch(true)
        try await a35Until("older protocols withhold the switch") { source.sleepRows[host3636]?.phase == .unsupported }
        #expect(first.status == nil && script.calls.value == [nil])
        app.hosts[host3636] = original
        await replacement.stop()
        source.refreshSleep()
        try await a35Until("the new session reads again") { source.sleepRows[host3636]?.phase == .ready }
        first.change(from: .off, on: true)
        #expect(script.calls.value == [nil, nil])
        #expect(source.sleepRows[host3636] !== first)
    }
}

@MainActor @Test func a3636_changesRequireConfirmationAndRetryOnlyReads() async throws {
    let script = A3636Script()
    try await a3636Bench(script) { app, _, source in
        script.refuse.value = true
        source.watch(true)
        defer { source.watch(false) }
        let row = try #require(source.sleepRows[host3636])
        try await a35Until("a refused read") { if case .failed = row.phase { true } else { false } }
        #expect(row.status == nil)
        script.refuse.value = false
        row.read()
        row.read()
        try await a35Until("one retry") { row.phase == .ready }
        script.refuse.value = true
        row.change(from: .off, on: true)
        row.change(from: .off, on: true)
        #expect(row.phase == .saving && row.status?.mode == .off)
        try await a35Until("no optimistic change") { if case .failed = row.phase { true } else { false } }
        #expect(row.status == nil)
        script.mode.value = .always
        script.refuse.value = false
        row.read()
        try await a35Until("the latest setting") { row.phase == .ready }
        #expect(row.status?.mode == .always)
        row.change(from: .always, on: false)
        row.change(from: .whileWorkRuns, on: false)
        var page: SettingsPageID?
        app.openSettings = { page = $0 }
        row.showSettings()
        #expect(page == .machines)
        #expect(row.phase == .ready)
        #expect(script.calls.value == [nil, nil, .whileWorkRuns, nil])
    }
}

@MainActor @Test func a3636_bothLayoutsPressTheHostBoundSwitchAndWaitForTheMac() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let script = A3636Script()
            try await a3636Bench(script) { _, model, source in
                let view = NSHostingView(rootView: DashboardMachinesPage(model: model))
                view.sizingOptions = []
                let width: CGFloat = layout == .classic ? 360 : 1160
                let window = host(view, size: NSSize(width: width, height: 1280))
                defer { window.close() }
                let identifier = "dashboard.machines.awake.\(host3636)"
                try await a35Until("the on-card switch") {
                    view.layoutSubtreeIfNeeded()
                    return find(view, identifier) is ProjectsSwitchButton
                }
                let button = try #require(find(view, identifier) as? ProjectsSwitchButton)
                #expect(button.accessibilityLabel() == "Keep Box awake")
                #expect(!button.isOn)
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3636-\(layout.rawValue).png")
                try #require(button.accessibilityPerformPress())
                try await a35Until("the Mac confirmed the change") {
                    view.layoutSubtreeIfNeeded()
                    return button.isOn && button.isEnabled && source.sleepRows[host3636]?.phase == .saved
                }
                #expect(source.sleepRows[host3636]?.status?.text == "Kept awake while work runs")
                try #require(button.accessibilityPerformPress())
                try await a35Until("the Mac confirmed Off") {
                    view.layoutSubtreeIfNeeded()
                    return !button.isOn && source.sleepRows[host3636]?.phase == .saved
                }
                #expect(script.calls.value == [nil, .whileWorkRuns, .off])
            }
        }
    }
}

@MainActor @Test func a3636_localMacDoesNotNeedARemotePinAndLinuxIsNotQueried() async throws {
    let script = A3636Script()
    try await a3636Bench(script) { app, _, source in
        let host = try #require(app.hosts[host3636])
        defer {
            source.watch(false)
            app.hosts[host3636] = host
        }
        app.hosts[host3636]?.welcomeOS = "linux"
        source.watch(true)
        #expect(source.sleepRows.isEmpty && script.calls.value.isEmpty)
        app.hosts[host3636]?.record.endpoint = .local(socketPath: "fixture")
        app.hosts[host3636]?.record.firstHostID = nil
        app.hosts[host3636]?.welcomeOS = "macos"
        MachinesFeed.of(app).refresh()
        source.refreshSleep()
        try await a35Until("the Local engine's health") { source.sleepRows[host3636]?.phase == .ready }
        #expect(script.calls.value == [nil])
        #expect(source.verifiedHost(host3636)?.record.isLocal == true)
    }
}
