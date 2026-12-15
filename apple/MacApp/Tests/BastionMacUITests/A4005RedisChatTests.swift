import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct Catalog05: Sendable {
    let identity = BastionID.make()
    let organization = BastionID.make()
    let project = BastionID.make()
    let workspace = BastionID.make()
    let source = BastionID.make()
    let chatID = BastionID.make()
    let key = Data("photos:featured".utf8)

    var chat: BNChat {
        .with {
            $0.chatID = chatID; $0.workspaceID = workspace; $0.state = .idle
            $0.title = "Captions"; $0.agent = "fixture"; $0.model = "current"
            $0.createdMs = 1_790_000_020_000; $0.activeMs = $0.createdMs
        }
    }

    var snapshot: BNHostSnapshot {
        .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.createdMs = 1_790_000_000_000
                $0.name = "Journal"; $0.kind = .git; $0.settings.baseBranch = "main"
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.state = .ready
                $0.name = "Summer"; $0.branch = "captions"; $0.createdMs = 1_790_000_010_000
            }]
            state.agents = [.with { $0.agentID = "fixture"; $0.kind = .codex; $0.name = "Review" }]
            state.chats = [chat]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listDataConnections:
            return .dataConnections(.init())
        case .listRedisSources(let list):
            return .redisSources(.with {
                $0.workspaceID = list.workspaceID; $0.workspaceCreatedMs = list.workspaceCreatedMs
                $0.sources = [.with {
                    $0.sourceID = source; $0.source.path = ".env.development"; $0.source.key = "REDIS_URL"
                    $0.host = "127.0.0.1"; $0.port = UInt32(Limits.redisDefaultPort); $0.tag = .local
                }]
            })
        case .scanRedis(let read):
            return .redisBatch(.with { $0.request = read; $0.keys = [key] })
        case .readRedisKey(let read):
            return .redisKey(.with {
                $0.request = read; $0.kind = "string"; $0.ttlMs = -1; $0.memoryBytes = 124
                $0.value = Data("Summer highlights".utf8)
            })
        case .uploadAttachment(let part):
            return .upload(.with {
                $0.received = part.offset + UInt64(part.data.count)
                $0.complete = part.last
                if part.last { $0.path = ".context/attachments/\(part.uploadID)/\(part.name)" }
            })
        default:
            return nil
        }
    }
}

// A35 holds approvals and upload replies in memory. Give that transport a
// protocol 2 welcome and the same idle chat on the host and session streams.
private struct Dialer05: TransportDialer {
    let catalog: Catalog05
    let host = A35Host()

    func dial() async throws -> any Transport { Link(server: self, number: await host.accept()) }

    private struct Link: Transport {
        let server: Dialer05
        let number: Int

        func close() async { await server.host.cut(number) }

        func send(_ frame: Data) async throws {
            try await server.host.received(number, frame)
            if case .message(let client) = try FrameCodec.decodeFromClient(frame),
               case .subscribe(let request) = client.body, request.stream == "session:" + server.catalog.chatID {
                await server.host.resetSession(server.catalog.chat)
            }
        }

        func receive() async throws -> Data? {
            guard let frame = await server.host.next(number) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch message.body {
            case .welcome:
                message.welcome.protocol = 2
                message.welcome.hostID = server.catalog.identity
                message.welcome.features = ["terminals", "workspaces"]
            case .resumeReset(let reset) where reset.reason == .snapshotOnly:
                message.resumeReset.epoch = 1
                message.resumeReset.host.snapshot = server.catalog.snapshot
            default:
                return frame
            }
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor private struct Chat05 {
    let server: Dialer05
    let view: NSView
    let chat: ChatController
    let data: DataController
    let target: DataAgentTarget
    let expected = "photos:featured: string, 17 bytes"

    var chips: [ComposerAttachment] { chat.pane.composer.model.attachments }
    var uploads: [BNUploadAttachment] {
        get async {
            await server.host.commands.compactMap {
                if case .uploadAttachment(let part) = $0.body { part } else { nil }
            }
        }
    }

    func node(_ word: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data." + word { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func words(_ id: String) -> String? {
        guard let item = node("agent." + id) else { return nil }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?()
    }

    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { self.node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }

    func preview() async throws {
        try await press("redis.attach")
        try await a923Until("the attachment preview") { self.node("agent.contents") != nil }
        #expect(words("contents") == expected)
        #expect(words("destination")?.contains(target.title) == true)
        #expect(words("destination")?.contains(target.machine) == true)
        #expect(words("warning")?.contains("provider") == true)
    }
}

@MainActor private func withChat05(_ test: @MainActor (Chat05) async throws -> Void) async throws {
    let application: NSObject = NSApplication.shared
    let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: setting)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: setting) }
    try await withFixApp { app, dock in
        let source = Catalog05()
        let server = Dialer05(catalog: source)
        await server.host.set(answer: source.answer)
        app.dialer = { _ in server }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "redis-chat"
        record.name = "Studio Mac"
        record.shortName = "studio"
        record.firstHostID = source.identity
        try await app.addHost(record)
        try await a35Until("the verified Redis host") { app.hosts[record.id]?.work.chats.first?.chatID == source.chatID }
        let owner = dock.controller
        owner.attachDashboard()
        owner.dashboard?.model.registeredApp = { [weak app] in app }
        app.chat.show(source.chatID, inWorkspace: source.workspace)
        app.work.show(workspaceID: source.workspace, onHost: record.id)
        app.chat.follow()
        try await a35Until("the idle chat on the selected Mac") {
            dock.rootView.layoutSubtreeIfNeeded()
            return app.chat.heldState(ofChat: source.chatID, onHost: record.id)?.sessionState == .idle
                && app.chat.dataTarget()?.chat.chatID == source.chatID
        }
        let data = try #require(owner.data)
        data.follow()
        data.open()
        // A tab behind Data releases its composer. Show both panels as the receipt arrives.
        let tab = "chat:" + source.chatID
        let group = try #require(owner.dock.model.group(holding: tab))
        owner.dock.change { layout in
            layout.restore()
            layout.move(DataController.panelID, to: group.id, edge: .right)
            layout.activate(tab)
        }
        try await a35Until("the live chat beside Data") {
            dock.rootView.layoutSubtreeIfNeeded()
            return app.chat.frontSlot?.chat.chatID == source.chatID && app.chat.pane.window != nil
                && app.chat.heldState(ofChat: source.chatID, onHost: record.id)?.sessionState == .idle
                && app.chat.dataTarget()?.chat.chatID == source.chatID
        }
        let target = try #require(app.chat.dataTarget())
        app.chat.setDraft("Existing draft", of: source.chatID)
        let slot = try #require(owner.dock.panel(DataController.panelID)?.view)
        let view = try #require(slot.subviews.first as? NSHostingView<DataBrowserView>)
        try await a35Until("Data in the current workspace") {
            data.model.workspaceID == source.workspace && !data.model.busy && data.model.attachmentChat() === app.chat
        }
        try #require(view.window != nil && !view.isHiddenOrHasHiddenAncestor)
        let scene = Chat05(server: server, view: view, chat: app.chat, data: data, target: target)
        try await scene.press("redis.open")
        try await a35Until("local Redis discovery") { data.redis?.discovered == true }
        let redis = try #require(data.redis)
        redis.select(source.source, revision: redis.revision)
        try await scene.press("redis.run")
        try await scene.press("redis.folder")
        try await scene.press("redis.key")
        try await a923Until("a verified string key") { redis.detail?.request.key == source.key && !redis.busy }
        #expect(await scene.uploads.isEmpty)
        #expect(scene.chips.isEmpty)
        #expect(scene.node("agent.contents") == nil)
        try await test(scene)
        #expect(app.chat.shown == target.chat && app.chat.draft(of: source.chatID) == "Existing draft")
        var scans = 0, reads = 0
        for command in await server.host.commands {
            switch command.body {
            case .scanRedis: scans += 1
            case .readRedisKey: reads += 1
            case .readRedisEntries, .sendPrompt, .createChat, .runDataQuery:
                Issue.record("Unexpected command while attaching a Redis label")
            default: break
            }
        }
        #expect(scans == 1 && reads == 1)
    }
}

@MainActor @Test func a4005_previewCancelConfirmOnceAndRemoveOnlyTheExactLabel() async throws {
    try await withChat05 { scene in
        try await scene.preview()
        Attachment.record(try Snapshotter.png(of: scene.view, size: scene.view.bounds.size, scale: 1), named: "a4005-preview.png")
        try await scene.press("agent.cancel")
        try await a923Until("the declined preview disappears") { scene.node("agent.contents") == nil }
        #expect(await scene.uploads.isEmpty)
        #expect(scene.chips.isEmpty)
        try await scene.preview()
        #expect(await scene.uploads.isEmpty)
        try await scene.press("agent.confirm")
        try await a923Until("the removable key label") {
            if case .ready = scene.chips.first?.state { true } else { false }
        }
        let parts = await scene.uploads
        try #require(parts.count == 1)
        let part = parts[0]
        #expect(part.name == "redis-key.txt" && part.mediaType == "text/plain")
        #expect(part.data == Data(scene.expected.utf8) && part.totalBytes == UInt64(part.data.count))
        #expect(part.workspaceID == scene.target.chat.workspaceID && part.offset == 0 && part.last)
        let chip = try #require(scene.chips.first)
        #expect(chip.name == "Redis key" && chip.bytes == part.totalBytes)
        #expect(chip.state == .ready(path: ".context/attachments/\(part.uploadID)/redis-key.txt"))
        try await scene.preview()
        try await scene.press("agent.confirm")
        try await a923Until("duplicate denied") { scene.words("status") == DataAgentError.duplicate.rawValue }
        #expect(await scene.uploads.count == 1)
        #expect(scene.chips.count == 1)
        scene.chat.send(.removeAttachment(chip.id))
        #expect(scene.chips.isEmpty)
    }
}

@MainActor @Test func a4005_changedOrOfflineChatCannotReuseAnOpenApproval() async throws {
    try await withChat05 { scene in
        try await scene.preview()
        let reject = scene.chat.dataModelPick("different", in: scene.target.chat)
        reject()
        try #require(scene.chat.dataTarget() != scene.target)
        try await scene.press("agent.confirm")
        try await a923Until("retired chat identity") { scene.words("status") == DataAgentError.changed.rawValue }
        try await scene.preview()
        let ready = scene.chat.isReady
        scene.chat.isReady = { _ in false }
        defer { scene.chat.isReady = ready }
        try await scene.press("agent.confirm")
        try await a923Until("offline chat denied") { scene.words("status") == DataAgentError.changed.rawValue }
        #expect(await scene.uploads.isEmpty)
        #expect(scene.chips.isEmpty)
    }
}

@MainActor @Test func a4005_closingTheKeyBeforeTheUploadReceiptPreventsAReadyChip() async throws {
    try await withChat05 { scene in
        await scene.server.host.hold { if case .uploadAttachment = $0.body { true } else { false } }
        try await scene.preview()
        try await scene.press("agent.confirm")
        try await a923Until("the upload is held") { await scene.uploads.count == 1 }
        try await scene.press("redis.keys")
        try await a923Until("the selected key is closed") { scene.data.redis?.detail == nil }
        await scene.server.host.release()
        try await a923Until("the stale upload is rejected") {
            if case .failed = scene.chips.first?.state { true } else { false }
        }
        #expect(await scene.uploads.count == 1)
        let chip = try #require(scene.chips.first)
        scene.chat.send(.removeAttachment(chip.id))
        #expect(scene.chips.isEmpty)
    }
}
