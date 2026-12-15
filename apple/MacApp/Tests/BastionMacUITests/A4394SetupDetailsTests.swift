import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4394_getStartedReadsOnlyOnRequestAndForgetsDetailsOnExit() async throws {
    let reads = Shared(0)
    let history = Shared(0)
    let machine = "rec-box"
    try await withFixApp(answer: { command in
        switch command.body {
        case .checkAgent(let check):
            return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedIn })
        case .readMachineHealth:
            return .machineHealth(.with { $0.os = "macos"; $0.keepAwake = .off })
        case .readMachineLoad:
            history.change { $0 += 1 }
            return nil
        case .readMachineFacts:
            reads.change { $0 += 1 }
            guard reads.value == 1 else { return .error(.with { $0.code = .failedPrecondition }) }
            return .machineFacts(.with {
                $0.measuredMs = a959NowMs
                $0.modelIdentifier = "MacBookPro18,2"
                $0.osVersion = "26.1"
                $0.onBattery = true
                $0.batteryPercent = 72
            })
        default: return nil
        }
    }) { app, dock in
        try await a35Until("connected setup host") { app.hosts[machine]?.state.epoch != nil }
        app.hosts[machine]?.welcomeOS = "macos"
        let setup = app.getStarted
        let load = setup.machineDetails
        setup.show()
        setup.send(.choose(machineID: machine))
        try await a35Until("agent check") { setup.model.facts.tools[.claude]?.isReady == true }
        setup.send(.next)
        try await a35Until("ready for an explicit hardware check") { load.detailsState(for: machine) == .closed }
        let view = setup.view
        let first = try #require(find(view, "getStarted.details") as? GSButton)
        let window = try #require(dock.window)
        window.setContentSize(NSSize(width: 1080, height: 720))
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(first.window === window && !first.bounds.isEmpty && !first.isHiddenOrHasHiddenAncestor)
        #expect(first.accessibilityLabel()?.contains("Box") == true)
        #expect(reads.value == 0)
        dock.controller.palette.open(">", animated: false)
        first.press()
        #expect(load.details == .closed)
        dock.controller.palette.close()
        first.press()
        first.press()
        try await a35Until("verified details in setup") {
            if case .report = load.detailsState(for: machine) { return true }
            return false
        }
        let report = try #require(find(view, "getStarted.details.report") as? NSTextField)
        #expect(report.stringValue.contains("MacBookPro18,2") && report.stringValue.contains("macOS 26.1"))
        #expect(report.stringValue.contains("72%") && report.stringValue.contains("Plug it in"))
        #expect(report.stringValue.contains("Measured") && !report.stringValue.contains("Tailscale"))
        let refresh = try #require(find(view, "getStarted.details") as? GSButton)
        first.press()
        #expect(reads.value == 1 && refresh.title == "Refresh" && setup.model.progress.current == .machine)
        refresh.press()
        try await a35Until("failure replaces the previous details") {
            if case .failed = load.detailsState(for: machine) { return true }
            return false
        }
        #expect(find(view, "getStarted.details.report").flatMap { ($0 as? NSTextField)?.stringValue.contains("72%") } == false)
        let retry = try #require(find(view, "getStarted.details") as? GSButton)
        setup.send(.next)
        #expect(load.details == .unavailable && find(view, "getStarted.details") == nil)
        setup.send(.back)
        try await a35Until("a fresh visit") { load.detailsState(for: machine) == .closed }
        retry.press()
        let current = try #require(find(view, "getStarted.details") as? GSButton)
        app.hosts[machine]?.record.deviceID = "another-device"
        current.press()
        #expect(load.detailsState(for: machine) == .unavailable)
        #expect(history.value == 0 && reads.value == 2 && !window.isVisible)
    }
}
