import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@Test func a3994_directFoldersKeepRawByteIdentityThroughEmptyAndBinaryNames() {
    let raw = Data([0, 0xff])
    let composed = Data("é".utf8), split = Data("e\u{301}".utf8)
    let top = Data("library:photos:".utf8)
    let keys = [Data(), top + raw, top + composed, top + split, top, top, Data("library".utf8)]
    let tree = RedisKeyTree(keys: keys, prefix: Data())
    #expect(tree.rows == [.key(Data()), .key(Data("library".utf8)), .folder(top, count: 4)])
    let children = RedisKeyTree(keys: keys, prefix: top)
    #expect(children.rows == [.key(top), .key(top + raw), .key(top + split), .key(top + composed)])
}

private struct A3994Dialer: TransportDialer {
    let identity = BastionID.make()
    let host: FixHost

    func dial() async throws -> any Transport { Link(dialer: self) }

    private struct Link: Transport {
        let dialer: A3994Dialer

        func send(_ frame: Data) async throws { await dialer.host.received(frame) }
        func close() async { await dialer.host.cut() }
        func receive() async throws -> Data? {
            guard let frame = await dialer.host.next() else { return nil }
            if case .message(var message) = try FrameCodec.decodeFromHost(frame), case .welcome = message.body {
                message.welcome.hostID = dialer.identity
                return try FrameCodec.encode(message)
            }
            return frame
        }
    }
}

private struct A3994Catalog: Sendable {
    let workspace = BastionID.make()
    let other = BastionID.make()
    let source = BastionID.make()
    let scans = Shared<[BNScanRedis]>([])
    let opens = Shared<[BNReadRedisKey]>([])
    var snapshot: BNHostSnapshot {
        let organization = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.createdMs = 1_790_000_000_000
                $0.name = "Journal"; $0.kind = .git; $0.settings.baseBranch = "main"
            }]
            state.workspaces = [workspace, other].map { id in
                .with {
                    $0.projectID = project; $0.workspaceID = id; $0.state = .ready
                    $0.name = id == workspace ? "Captions" : "Folders"
                    $0.branch = "captions"; $0.createdMs = 1_790_000_010_000
                }
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listDataConnections: return .dataConnections(.init())
        case .listRedisSources(let list):
            var connection = BNRedisSource()
            connection.sourceID = source
            connection.host = "127.0.0.1"
            connection.port = UInt32(Limits.redisDefaultPort)
            connection.tag = .local
            connection.source.path = ".env.development"
            connection.source.key = "REDIS_URL"
            return .redisSources(.with {
                $0.workspaceID = list.workspaceID; $0.workspaceCreatedMs = list.workspaceCreatedMs
                $0.sources = [connection]
            })
        case .scanRedis(let query):
            scans.change { $0.append(query) }
            return .redisBatch(.with {
                $0.request = query
                if query.cursor == 0 {
                    $0.databaseSize = 284
                    $0.keys = [Data("photos:featured".utf8)]
                    $0.nextCursor = 84
                } else {
                    $0.keys = [Data("photos:featured".utf8), Data("photos:new".utf8)]
                }
            })
        case .readRedisKey(let read):
            opens.change { $0.append(read) }
            return .redisKey(.with {
                $0.request = read; $0.kind = "string"; $0.memoryBytes = 124
                $0.ttlMs = 120_000; $0.value = Data("Summer highlights".utf8)
            })
        default: return nil
        }
    }
}

@MainActor @Test func a3994_dataOpensRedisWithoutSQLAndReadsOnlyOnTheRequestedMac() async throws {
    let source = A3994Catalog()
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }

    try await withFixApp { app, host in
        let box = "redis-lab"
        let wire = A3994Dialer(host: FixHost(snapshot: source.snapshot, answer: { source.answer($0) }))
        app.dialer = { _ in wire }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = box
        record.name = "Redis Mac"
        record.firstHostID = wire.identity
        try await app.addHost(record)
        try await a35Until("the test host") { app.hosts[box]?.work.workspaces.contains(where: { $0.workspaceID == source.workspace }) == true }
        let owner = host.controller
        owner.attachDashboard()
        owner.dashboard?.model.registeredApp = { [weak app] in app }
        app.work.show(workspaceID: source.workspace, onHost: box)
        let data = try #require(owner.data)
        data.follow()
        data.open()
        host.rootView.layoutSubtreeIfNeeded()
        let slot = try #require(owner.dock.panel(DataController.panelID)?.view)
        let view = try #require(slot.subviews.first as? NSHostingView<DataBrowserView>)
        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ name: String) async throws {
            let id = "data.redis." + name
            try await a35Until(id) { node(id) != nil }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }
        try await a35Until("SQL home without SQL sources") {
            data.model.workspaceID == source.workspace && !data.model.busy && data.model.connections.isEmpty
        }
        try #require(view.rootView.openRedis != nil)
        try #require(view.window != nil && !view.isHiddenOrHasHiddenAncestor)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3994-home.png")
        try await press("open")
        try await a35Until("local discovery") { data.redis?.discovered == true }
        let model = try #require(data.redis)
        model.select(source.source, revision: model.revision)
        model.setPattern("photo", revision: model.revision)
        try await a35Until("target") { node("data.redis.target") != nil }
        #expect(source.scans.value.isEmpty && source.opens.value.isEmpty)
        try await press("run")
        try await a35Until("first batch") { model.canNext }
        #expect(source.scans.value.first?.pattern == "*photo*")
        try await press("next")
        try await a35Until("last batch") { !model.busy && !model.canNext }
        #expect(source.scans.value.map(\.cursor) == [0, 84])
        #expect(model.keys.count == 2 && source.opens.value.isEmpty)
        try await press("folder")
        try await a35Until("folder contents") { node("data.redis.key") != nil }
        view.frame.size = NSSize(width: 350, height: 618)
        view.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3994-folder.png")
        try await press("key")
        try await a35Until("key detail") { node("data.redis.keys") != nil }
        try #require(source.opens.value.count == 1)
        #expect(source.opens.value.first?.target.sourceID == source.source)
        #expect(source.opens.value.first?.target.workspaceID == source.workspace)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3994-string.png")
        try await press("keys")
        try await press("back")
        #expect(data.redis == nil && model.keys.isEmpty && model.detail == nil)
        try await press("open")
        try await a35Until("new visit") { data.redis?.discovered == true }
        let next = try #require(data.redis)
        next.select(source.source, revision: next.revision)
        let stale = next.revision
        app.work.show(workspaceID: source.other, onHost: box)
        data.follow()
        next.run(revision: stale)
        #expect(source.scans.value.count == 2 && data.redis == nil && next.sources.isEmpty)
    }
}
