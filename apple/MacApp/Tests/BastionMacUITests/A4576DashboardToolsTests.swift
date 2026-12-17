import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private func item4576(_ id: String, kind: BNToolKind = .execute, name: String = "Bash") -> BNItem {
    BNItem.with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.name = name
        $0.toolKind = kind
        $0.status = .completed
        $0.title = "private title"
        $0.inputJson = #"{"command":"private arguments"}"#
        $0.output = "private output"
    }
}

@MainActor @Test func a4576_loadedCallsUseOnlyTheExactPaneAndMac() async throws {
    try await withFixApp { app, dock in
        let workspace = BastionID.make()
        let chat = BastionID.make()
        let project = BastionID.make()
        let organization = BastionID.make()
        let first = A3997Fixture(kind: "first")
        let second = A3997Fixture(kind: "second")
        for mac in [first, second] {
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = mac.kind
            record.firstHostID = mac.hostID
            try await app.addHost(record)
            try await a35Until("paired Mac with current work") {
                app.hosts[mac.kind]?.toolSnapshotGeneration != nil
                    && LiveMachineTarget.resolve(mac.kind, in: app)?.welcome == mac.hostID
            }
            var host = try #require(app.hosts[mac.kind])
            host.work.agents = AgentSamples.agents
            host.work.organizations = [.with { $0.organizationID = organization; $0.createdMs = 1; $0.name = "Studio" }]
            host.work.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.createdMs = 2; $0.kind = .git; $0.name = "Alpine"
            }]
            host.work.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.createdMs = 3; $0.state = .ready; $0.name = "Ski"
            }]
            host.work.chats = [.with {
                $0.chatID = chat; $0.workspaceID = workspace; $0.createdMs = 4; $0.state = .idle
                $0.title = "private chat title"; $0.nativeSessionID = "original"; $0.lastSeq = 1
                $0.agent = mac.kind == first.kind ? "claude" : "codex"
            }]
            app.hosts[mac.kind] = host
        }

        // The first matching chat ID across the hosts belongs to a different agent.
        app.work.show(workspaceID: workspace, onHost: second.kind)
        app.chat.show(chat, inWorkspace: workspace)
        dock.rootView.layoutSubtreeIfNeeded()
        let pane = try #require(app.chat.frontSlot)
        let model = try #require(pane.model)
        let live = try #require(app.hosts[second.kind])
        let record = try #require(live.work.chats.first)
        model.receive(.reset(chatID: chat, .with { $0.chat = record }))
        model.receive(.event(chatID: chat, .with {
            $0.seq = 1; $0.turnID = "turn"; $0.tsMs = 10; $0.itemID = "call"
            $0.body = .itemCompleted(.with { $0.item = item4576("call") })
        }))
        let source = DashboardToolsSource.app(app)
        let calls = source.calls()
        let call = try #require(calls.first)
        #expect(calls.count == 1 && call.agentID == "codex")
        #expect(call.workspace == "Ski" && call.item.name == "Command")
        for host in source.hosts() where host.chip.id == first.kind || host.chip.id == second.kind {
            let agents = DashboardToolsAgent.make(host, statuses: [:], lists: [], calls: calls)
            if host.chip.id == second.kind {
                #expect(call.belongs(to: host))
                #expect(agents.first(where: { $0.agentID == "codex" })?.calls == 1)
            } else {
                #expect(!call.belongs(to: host))
                #expect(agents.allSatisfy { $0.calls == 0 })
            }
        }

        app.hosts[second.kind]?.work.workspaces[0].name = "/private/path"
        app.hosts[second.kind]?.work.workspaces[0].title = "private@example.test"
        #expect(source.calls().first?.workspace == nil)
        app.hosts[second.kind]?.work.chats[0].createdMs += 1
        #expect(source.calls().isEmpty)
        app.hosts[second.kind] = live
        app.hosts[second.kind]?.work.chats[0].nativeSessionID = "different"
        #expect(source.calls().isEmpty)
        app.hosts[second.kind] = live
        app.hosts[second.kind]?.work.chats.append(record)
        #expect(source.calls().isEmpty)
        app.hosts[second.kind] = live
        app.hosts[second.kind]?.toolSnapshotGeneration = nil
        #expect(source.calls().isEmpty)
        app.hosts[second.kind] = live
        app.hosts[second.kind]?.connectionState = .disconnected
        #expect(source.calls().isEmpty)
        app.hosts[second.kind] = live
        #expect(source.calls() == calls)

        // A host upsert can overwrite the pane record without replacing its entries.
        var other = record
        other.nativeSessionID = "replacement"
        model.receive(BNHostMessage.with { $0.hostEvent.chatUpserted = other })
        app.hosts[second.kind]?.work.chats = [other]
        #expect(source.calls().isEmpty)
        for mac in [first, second] {
            let reads = await mac.wire.commands.filter {
                switch $0.command.body {
                case .readRecentTools, .readEvents, .listChatTools: true
                default: false
                }
            }
            #expect(reads.isEmpty)
        }
    }
}

@MainActor @Test func a4576_summaryOmitsArgumentsAndKeepsOnlyTrustworthyTimestamps() throws {
    var state = ChatState()
    state.chat.createdMs = 1
    let earlier = item4576("earlier")
    let later = item4576("later")
    let hub = item4576("hub", kind: .mcp, name: "mcp__bastion__books__search")
    var failed = item4576("failed", kind: .read, name: "private name")
    failed.status = .failed
    var running = item4576("active")
    running.status = .running
    var hidden = item4576("hidden")
    hidden.redacted = true
    let duplicate = item4576("duplicate")
    func entry(_ item: BNItem, _ time: UInt64) -> ChatEntry {
        .init(id: item.itemID, turnID: "turn", tsMs: time, body: .item(item))
    }
    state.entries = [
        entry(later, 200), entry(earlier, 100), entry(hub, 0), entry(failed, .max),
        entry(running, 300), entry(hidden, 400), entry(duplicate, 500), entry(duplicate, 600)
    ]
    let calls = DashboardToolsSource.summaries(in: state, hostID: "home", workspace: "Ski")
    #expect(calls.allSatisfy { $0.item.inputJson.isEmpty && $0.item.output.isEmpty && $0.item.title.isEmpty })
    let uses = DashboardToolsUse.make(calls)
    #expect(uses.map(\.name) == ["Command", "File read", "books · search"])
    #expect(uses.map(\.calls) == [2, 1, 1])
    #expect(uses.map(\.lastMs) == [200, 0, 0])
    let zone = try #require(TimeZone(secondsFromGMT: 0))
    let locale = Locale(identifier: "en_US")
    let details = uses.map { $0.detail(zone: zone, locale: locale) }
    #expect(details.first?.hasPrefix("In Ski · Last recorded") == true)
    #expect(details.last == "In Ski")
    #expect(DashboardToolsWords.callsNote.contains("loaded"))
}
