import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4016Dialer: TransportDialer {
    let timed: Bool
    let host = A35Host()
    let welcome = UInt64(Date().addingTimeInterval(600).timeIntervalSince1970 * 1000)
    let id = BastionID.make()
    let workspace = BastionID.make()

    var snapshot: BNHostSnapshot {
        let project = BastionID.make()
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .git
                $0.name = "Scores"; $0.createdMs = welcome - 100_000
            }]
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.name = "Standings"
                $0.state = .ready; $0.createdMs = welcome - 90_000
            }]
            state.chats = [.with {
                $0.workspaceID = workspace; $0.chatID = id; $0.agent = "claude"; $0.state = .running
                $0.title = "Check standings"; $0.createdMs = welcome - 60_000
            }]
        }
    }

    func dial() async throws -> any Transport {
        Wire(source: self, link: await host.accept())
    }

    private struct Wire: Transport {
        let source: A4016Dialer
        let link: Int
        func send(_ frame: Data) async throws { try await source.host.received(link, frame) }
        func close() async { await source.host.cut(link) }
        func receive() async throws -> Data? {
            guard let frame = await source.host.next(link) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch message.body {
            case .welcome:
                message.welcome.protocol = 2
                message.welcome.hostID = "clock-host"
                if source.timed { message.welcome.hostTimeMs = source.welcome }
            case .resumeReset(let reset):
                guard case .host = reset.state else { return frame }
                message.resumeReset.epoch = 1
                message.resumeReset.host.snapshot = source.snapshot
            default: return frame
            }
            return try FrameCodec.encode(message)
        }
    }

    func event(_ seq: UInt64, _ time: UInt64, _ status: BNToolStatus? = nil) -> BNAgentEvent {
        var event = BNAgentEvent()
        event.seq = seq
        event.tsMs = time
        event.turnID = "turn"
        if let status {
            event.itemID = "read"
            event.itemCompleted.item = .with {
                $0.itemID = "read"; $0.kind = .toolCall; $0.name = "Read"
                $0.toolKind = .read; $0.status = status; $0.title = "Standings.swift"
            }
        } else {
            event.turnStarted = .init()
        }
        return event
    }
}

@MainActor private func a4016Node(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "dashboard.agents." + id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4016_visibleStepsAndInspectorUseOnlyTheWatchedHostTime() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }

    for timed in [true, false] {
        try await withFixApp { app, dock in
            let wire = A4016Dialer(timed: timed)
            app.dialer = { _ in wire }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = "lab"
            record.name = "Clock Mac"
            record.firstHostID = "clock-host"
            try await app.addHost(record)
            try await a35Until("the timed chat") { app.hosts["lab"]?.work.chats.first?.chatID == wire.id }
            let chat = try #require(app.hosts["lab"]?.work.chats.first)
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            dock.controller.window?.setContentSize(NSSize(width: 1512, height: 3000))
            dock.controller.openDashboard(page: .agents)
            model.refresh()
            let agent = try #require(AgentsData.agent(wire.id, in: model.state))
            DashboardController.openChat(agent, in: dock.controller)
            let dockView = dock.controller.dock
            try await a35Until("the chat subscription") { await wire.host.subscribed.contains("session:" + wire.id) }
            let group = try #require(dockView.model.group(holding: DockChatHost.panelID(agent.id)))
            dockView.change { $0.move(DashboardController.panelID, to: group.id, edge: .bottom) }
            dock.controller.openDashboard(page: .agents)
            let link = AgentsLink.of(model)
            link.pin(agent.id)
            await wire.host.resetSession(chat)
            await wire.host.sendSession(wire.event(1, wire.welcome - 20_000), of: wire.id)
            await wire.host.sendSession(wire.event(2, wire.welcome - 10_000, .running), of: wire.id)
            try await a35Until("the exact held pane") { app.chat.slots[wire.id]?.model?.state.lastSeq == 2 }
            model.refresh()
            let view = board.view
            try await a923Until("the pinned running tool") {
                guard a4016Node("step.0", in: view) != nil, let source = link.toolSource(agent) else { return false }
                return AgentsToolClock(source, in: model) != nil
            }
            let source = try #require(link.toolSource(agent))
            let clock = try #require(AgentsToolClock(source, in: model))
            let watches = await wire.host.subscribed
            @MainActor func step() -> String? { a4016Node("step.0", in: view)?.accessibilityLabel?() }
            @MainActor func status() -> String? {
                guard let item = a4016Node("step.status", in: view) else { return nil }
                let value: (() -> Any?)? = item.accessibilityValue
                return value?() as? String ?? item.accessibilityLabel?()
            }
            @MainActor func inspect() async throws {
                try #require(a4016Node("step.0", in: view)?.accessibilityPerformPress?() == true)
                try await a923Until("the step inspector") { status() != nil && a4016Node("step.back", in: view) != nil }
            }
            @MainActor func back() async throws {
                try #require(a4016Node("step.back", in: view)?.accessibilityPerformPress?() == true)
                try await a923Until("the loaded list") { step() != nil && status() == nil }
            }
            if !timed {
                #expect(await clock.read(in: model) == nil)
                #expect(step()?.contains("Running") == true && step()?.contains("elapsed") == false)
                try await inspect()
                #expect(status() == "Running")
                try await back()
                #expect(await wire.host.subscribed == watches)
                return
            }
            let reading = try #require(await clock.read(in: model))
            #expect(reading.time >= wire.welcome)
            #expect(await clock.read(in: model, generation: reading.generation + 1) == nil)
            try await a923Until("a live reading in the visible step") { step()?.contains("Running · ") == true && step()?.contains("elapsed") == true }
            let first = try #require(step())
            try await a923Until("the host clock advances") { step()?.contains("elapsed") == true && step() != first }
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4016-visible-step.png")
            model.needsYou.windowHidden = true
            model.objectWillChange.send()
            try await a923Until("inactive card has no live time") { step()?.contains("elapsed") == false }
            #expect(await clock.read(in: model) == nil)
            model.needsYou.windowHidden = false
            model.objectWillChange.send()
            try await a923Until("visible again") { step()?.contains("elapsed") == true }
            try await inspect()
            try await a923Until("the inspected running call") { status()?.contains("elapsed") == true }
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4016-step-inspector.png")
            try await back()
            link.pin("another-chat")
            #expect(await clock.read(in: model) == nil)
            link.pin(agent.id)
            try await a923Until("the original chat is selected again") { step()?.contains("elapsed") == true }
            await wire.host.sendSession(wire.event(3, wire.welcome, .completed), of: wire.id)
            try await a35Until("the stored terminal event") { app.chat.slots[wire.id]?.model?.state.lastSeq == 3 }
            model.refresh()
            try await a923Until("the measured duration") { step()?.contains("Done · 10s") == true }
            #expect(step()?.contains("elapsed") == false)
            try await inspect()
            #expect(status() == "Done · 10s")
            try await back()
            #expect(await wire.host.subscribed == watches)
        }
    }
}
