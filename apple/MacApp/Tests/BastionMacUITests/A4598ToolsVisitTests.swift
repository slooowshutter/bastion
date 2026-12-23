import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func reply4598(_ command: BNCommand, wrong: Bool = false) -> BNCommandResult.OneOf_Result? {
    guard case .listChatTools(let read) = command.body else { return nil }
    return .chatTools(.with {
        $0.chatID = wrong ? BastionID.make() : read.chatID
        $0.builtinKnown = true
    })
}

@MainActor private struct Tools4598 {
    let mac = A3997Fixture(kind: "inventory")
    let id = BastionID.make()
    let owner = BastionID.make()
    let project = BastionID.make()
    let space = BastionID.make()
    let app: AppModel
    let source: DashboardToolsSource

    init(_ app: AppModel) {
        self.app = app
        source = .app(app)
    }

    func connect() async throws {
        app.dialer = { [mac] _ in mac }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = mac.kind
        record.firstHostID = mac.hostID
        await mac.wire.set { reply4598($0) }
        try await app.addHost(record)
        try await a35Until("current inventory host") {
            self.app.hosts[self.mac.kind]?.toolSnapshotGeneration != nil
                && LiveMachineTarget.resolve(self.mac.kind, in: self.app)?.welcome == self.mac.hostID
        }
        var host = try #require(app.hosts[mac.kind])
        host.work.organizations = [.with { $0.organizationID = owner; $0.createdMs = 1; $0.name = "Studio" }]
        host.work.projects = [.with {
            $0.projectID = project; $0.organizationID = owner; $0.createdMs = 2; $0.kind = .git; $0.name = "Glacier"
        }]
        host.work.workspaces = [.with {
            $0.workspaceID = space; $0.projectID = project; $0.createdMs = 3; $0.state = .ready; $0.name = "Lake"
        }]
        host.work.chats = [.with {
            $0.chatID = id; $0.workspaceID = space; $0.createdMs = 4; $0.state = .idle; $0.title = "Trip"
            $0.lastSeq = 1; $0.agent = "claude"
        }]
        host.work.agents = AgentSamples.agents
        app.hosts[mac.kind] = host
        source.chosenHost = mac.kind
    }

    var requests: [String] {
        get async {
            await mac.wire.commands.compactMap {
                guard case .listChatTools(let request) = $0.command.body else { return nil }
                return request.chatID
            }
        }
    }

    func read() async throws {
        source.read(host: mac.kind)
        try await finished()
    }

    func finished() async throws {
        try await a35Until("explicit tools read finished") { !self.source.isReading(self.mac.kind) }
    }
}

@MainActor @Test func a4598_listsFollowTheCheckedIncarnationsAndRequireAnExplicitRetry() async throws {
    try await withFixApp { app, _ in
        let scene = Tools4598(app)
        try await scene.connect()
        let source = scene.source
        let host = scene.mac.kind
        let saved = try #require(app.hosts[host])
        try await scene.read()
        let row = try #require(source.lists[host]?.first)
        #expect(row.organizationID == scene.owner && row.agentID == "claude" && row.tools.chatID == scene.id)
        #expect(await scene.requests == [scene.id])

        @MainActor func stale(_ mutate: (inout AppModel.Host) -> Void) async throws {
            try #require(source.lists[host] == [row])
            var next = saved
            mutate(&next)
            app.hosts[host] = next
            #expect(source.lists.isEmpty)
            app.hosts[host] = saved
            #expect(source.lists.isEmpty)
            try await scene.read()
        }
        try await stale { $0.welcomeHostID = BastionID.make() }
        try await stale { $0.toolSnapshotGeneration = nil }
        try await stale { $0.work.organizations[0].createdMs += 1 }
        try await stale { $0.work.projects[0].createdMs += 1 }
        try await stale { $0.work.workspaces[0].createdMs += 1 }
        try await stale { $0.work.chats[0].createdMs += 1 }
        try await stale { $0.work.chats[0].nativeSessionID = "another" }
        try await stale { $0.work.chats += saved.work.chats }
        #expect(await scene.requests.count == 9)

        await scene.mac.wire.set { reply4598($0, wrong: true) }
        try await scene.read()
        #expect(source.lists.isEmpty)
        await scene.mac.wire.set { reply4598($0) }
        try await scene.read()
        #expect(source.lists[host] == [row])
        source.stopReading()
        #expect(source.lists.isEmpty)
        #expect(await scene.requests.count == 11)
    }
}

@MainActor @Test func a4598_replacementDuringReadOrReconnectCannotSupplyAnInventory() async throws {
    try await withFixApp { app, _ in
        let scene = Tools4598(app)
        try await scene.connect()
        let source = scene.source
        let host = scene.mac.kind
        let wire = scene.mac.wire
        await wire.hold { if case .listChatTools = $0.body { true } else { false } }
        source.read(host: host)
        try await a35Until("project read held") { await scene.requests.count == 1 }
        app.hosts[host]?.work.projects[0].createdMs += 1
        await wire.release()
        try await scene.finished()
        #expect(source.lists.isEmpty)

        let previous = try #require(app.dashboardGeneration(host))
        let work = try #require(app.hosts[host]?.work)
        await wire.hold { if case .listChatTools = $0.body { true } else { false } }
        source.read(host: host)
        try await a35Until("second read held") { await scene.requests.count == 2 }
        await wire.cut(1)
        try await a35Until("new host generation and snapshot") {
            guard let generation = app.dashboardGeneration(host) else { return false }
            return generation != previous && app.hosts[host]?.toolSnapshotGeneration == generation
        }
        app.hosts[host]?.work = work
        await wire.release()
        try await scene.finished()
        #expect(source.lists.isEmpty)
        #expect(await scene.requests.count == 2)
        try await scene.read()
        #expect(source.lists[host]?.first?.tools.chatID == scene.id)
        #expect(await scene.requests.count == 3)
    }
}

@MainActor @Test func a4598_activeStreamFailureRetiresHistoryAndComposerToolsUntilReset() async throws {
    try await withFixApp { app, dock in
        let scene = Tools4598(app)
        try await scene.connect()
        let host = scene.mac.kind
        let record = try #require(app.hosts[host]?.work.chats.first)
        dock.controller.feed.attach(app)
        dock.window?.setContentSize(NSSize(width: 1440, height: 900))
        app.work.show(workspaceID: scene.space, onHost: host)
        app.chat.show(scene.id, inWorkspace: scene.space)
        dock.controller.home.leave()
        app.render()
        try await a35Until("the pane subscribes") { app.chat.isBehind(ofChat: scene.id, onHost: host) }
        @MainActor func replay() {
            app.chat.receive(.reset(chatID: scene.id, .with { $0.chat = record }), from: host)
            app.chat.receive(.event(chatID: scene.id, .with {
                $0.seq = 1; $0.turnID = "turn"; $0.tsMs = 10; $0.itemID = "call"
                $0.body = .itemCompleted(.with {
                    $0.item.itemID = "call"; $0.item.kind = .toolCall
                    $0.item.toolKind = .execute; $0.item.status = .completed
                })
            }), from: host)
            app.chat.receive(.catchingUp(chatID: scene.id, false), from: host)
            dock.rootView.layoutSubtreeIfNeeded()
        }
        replay()
        let slot = try #require(app.chat.frontSlot)
        let composer = slot.pane.composer
        let button = try #require(find(composer, ComposerID.tools) as? NSButton)
        try #require(scene.source.calls().count == 1)
        app.chat.receive(.streamFailed(chatID: scene.id, code: .notFound, message: "Gone"), from: host)
        app.chat.receive(.catchingUp(chatID: scene.id, false), from: host)
        app.render()
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(scene.source.calls().isEmpty)
        #expect(find(composer, ComposerID.tools) == nil)
        button.performClick(nil)
        #expect(!dock.shownDrawers.contains(.tools))
        replay()
        #expect(scene.source.calls().count == 1)
        let next = try #require(find(composer, ComposerID.tools) as? NSButton)
        #expect(next !== button)
        button.performClick(nil)
        #expect(!dock.shownDrawers.contains(.tools))
        #expect(await scene.requests.isEmpty)
    }
}
