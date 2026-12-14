import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3926Host: Sendable {
    let source = BNIdea.with {
        $0.ideaID = BastionID.make()
        $0.title = "Station map"
        $0.body = "Use coloured routes"
        $0.createdMs = 1_798_000_000_000
        $0.editedMs = $0.createdMs + 200
        $0.source = "voice"
        $0.talkID = BastionID.make()
        $0.photos = [.with { $0.photoID = BastionID.make() }]
    }
    let other = BNIdea.with {
        $0.ideaID = BastionID.make()
        $0.title = "Archive timetable"
        $0.createdMs = 1_797_000_000_000
    }
    let listReads = Shared(0)
    let detailReads = Shared(0)
    let removed = Shared(false)
    let starting = Shared(false)
    let changed = Shared(false)
    let refused = Shared(false)
    let builds = Shared(0)
    let deletes = Shared<[BNDeleteIdea]>([])
    let beforeReply = Shared<(@MainActor @Sendable () -> Void)?>(nil)

    var snapshot: BNHostSnapshot {
        .with {
            $0.supportsIdeaDeletion = true
            $0.projects = [.with {
                $0.projectID = BastionID.make(); $0.name = "Maps"; $0.kind = .git; $0.createdMs = 1
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listXPosts: return .xPosts(BNXPosts())
        case .listIdeas:
            listReads.change { $0 += 1 }
            return .ideas(.with { $0.ideas = removed.value ? [other] : [source, other] })
        case .readIdea(let request):
            detailReads.change { $0 += 1 }
            var detail = request.ideaID == source.ideaID ? source : other
            if changed.value { detail.editedMs += 1; detail.title = "Edited elsewhere" }
            detail.transcript = "Owner: Keep this private"
            return .idea(detail)
        case .readIdeaPhoto:
            return a35Error(.notFound, "Photo unavailable")
        case .readTalk:
            return .talk(.with {
                $0.talkID = source.talkID
                $0.title = "Afternoon talk"
                $0.ideas = removed.value ? [] : [source]
            })
        case .listAsks:
            return .asks(.with {
                $0.asks = [.with {
                    $0.askID = BastionID.make(); $0.door = "idea"; $0.sourceID = source.ideaID
                    $0.sourceTitle = source.title; $0.state = starting.value ? "starting" : "failed"
                }]
            })
        case .startBuild:
            builds.change { $0 += 1 }
            return nil
        case .deleteIdea(let request):
            deletes.change { $0.append(request) }
            if let action = beforeReply.value {
                beforeReply.value = nil
                DispatchQueue.main.async { action() }
            }
            if refused.value { return a35Error(.failedPrecondition, "Private diagnostic") }
            removed.value = true
            return .done(BNDone())
        default: return nil
        }
    }
}

/// A separate wire for the same synthetic Mac. The retired socket's close
/// and outstanding frames must not be delivered to the next handshake.
private struct A3926Replacement: TransportDialer {
    let source: A3926Host

    func dial() async throws -> any Transport {
        Wire(host: FixHost(snapshot: source.snapshot, answer: { source.answer($0) }))
    }

    private struct Wire: Transport {
        let host: FixHost
        func send(_ frame: Data) async throws { await host.received(frame) }
        func receive() async throws -> Data? { await host.next() }
        func close() async { await host.cut() }
    }
}

@MainActor private struct A3926Scene {
    let app: AppModel
    let board: DashboardController
    let host: A3926Host
    var ideas: DashboardIdeas { DashboardIdeas.of(board.model) }
    var asks: DashboardAsks { DashboardAsks.of(board.model) }
    var row: DashboardIdeaRow { .init(id: .init(hostID: "rec-box", id: host.source.ideaID), idea: host.source) }
    var other: DashboardRowKey { .init(hostID: "rec-box", id: host.other.ideaID) }

    func node(_ id: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func label(_ id: String) -> String {
        guard let item = node(id) else { return "" }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?() ?? ""
    }

    func press(_ id: String) throws {
        try #require(node(id)?.accessibilityPerformPress?() == true)
    }

    func ask() async throws -> UUID {
        try await a35Until("verified Mac, visit and saved revision") { ideas.deleteTarget(row) != nil }
        do {
            try await a35Until("the delete action on a verified saved idea") { node("ideas.delete")?.isAccessibilityEnabled?() == true }
        } catch {
            let view = board.view
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3926-action.png")
            throw error
        }
        try press("ideas.delete")
        try await a35Until("the deletion prompt") { node("ideas.delete.cancel")?.isAccessibilityEnabled?() == true }
        return try #require(ideas.deletePrompt?.id)
    }
}

@MainActor private func a3926Scene(_ test: @MainActor (A3926Scene) async throws -> Void) async throws {
    let appKit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = appKit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(set, with: NSNumber(value: before), with: key) }

    let host = A3926Host()
    try await withFixApp(snapshot: host.snapshot, answer: { host.answer($0) }) { app, dock in
        try await a35Until("the verified Mac") { app.hosts["rec-box"]?.work.supportsIdeaDeletion == true }
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        DashboardCommands.register(.controllers(work: app.work, chat: app.chat), for: board.model)
        let scene = A3926Scene(app: app, board: board, host: host)
        scene.asks.defaults = MemoryDefaults()
        scene.ideas.show(kind: .ideas)
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1180))
        dock.controller.openDashboard(page: .ideas, alone: true)
        board.model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        try await a35Until("list and saved detail") { scene.ideas.current(scene.row) != nil && !scene.ideas.lists.isLoading }
        try await test(scene)
    }
}

@MainActor @Test func a3926_renderedPromptCancelThenDeleteOnlyOneRevisionKeepingDraftTalkAndBuildHistory() async throws {
    try await a3926Scene { scene in
        let ideas = scene.ideas, row = scene.row, host = scene.host, asks = scene.asks
        let talks = DashboardTalks.of(scene.board.model), talk = try #require(row.talk)
        talks.read(talk)
        asks.refresh()
        let photo = try #require(ideas.photoKeys(of: row).first)
        try await a35Until("cached photo, ask and originating talk") {
            ideas.photos[photo] != nil && asks.rows.count == 1 && talks.wholes[talk]?.talk.ideas.count == 1
        }
        let history = asks.rows, build = asks.draft(for: .idea(row))
        #expect(build.canStart)
        ideas.quickIdea.edit("Keep my new draft")
        let first = try await scene.ask()
        let title = scene.label("ideas.delete.title"), scope = scene.label("ideas.delete.scope")
        #expect(title.contains(row.title) && title.lowercased().contains("box"))
        #expect(scope.contains("photos") && scope.contains("Talks") && scope.contains("builds") && scope.contains("undo"))
        #expect(!title.contains(row.id.id) && !scope.contains("Keep this private"))
        let view = scene.board.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3926-confirmation.png")
        asks.start(build)
        #expect(!ideas.beginNewIdea() && asks.builds.isEmpty)
        try scene.press("ideas.delete.cancel")
        try await a35Until("the original idea after cancel") { ideas.deletePrompt == nil && scene.node("ideas.delete") != nil }
        #expect(host.deletes.value.isEmpty && ideas.current(row) != nil)
        let second = try await scene.ask()
        ideas.confirmDelete(first)
        #expect(ideas.sendingDelete == nil)
        let listReads = host.listReads.value
        try scene.press("ideas.delete.confirm")
        ideas.confirmDelete(second)
        try await a35Until("Mac acknowledgement and a new list") {
            ideas.deleteNotice == "Idea deleted." && !ideas.lists.isLoading && host.listReads.value > listReads
        }
        let expected = try #require(BNDeleteIdea(savedID: row.id.id, createdMs: row.idea.createdMs, editedMs: row.idea.editedMs))
        #expect(host.deletes.value == [expected] && host.builds.value == 0)
        #expect(ideas.rows.map(\.id) == [scene.other])
        #expect(ideas.wholes[row.id] == nil && ideas.photos[photo] == nil && ideas.quickIdea.text == "Keep my new draft")
        #expect(asks.rows == history && talks.wholes[talk]?.talk.title == "Afternoon talk" && talks.wholes[talk]?.talk.ideas.isEmpty == true)
    }
}

@MainActor @Test func a3926_requiresFreshListAndDetailWithNoPendingWriteOrStartingBuild() async throws {
    try await a3926Scene { scene in
        let ideas = scene.ideas, row = scene.row, host = scene.host
        let target = try #require(ideas.deleteTarget(row))
        scene.board.model.isFixture = true
        #expect(ideas.deleteTarget(row) == nil)
        scene.board.model.isFixture = false
        scene.board.model.titleProject = .init(hostID: "different", projectID: "maps")
        #expect(ideas.deleteTarget(row) == nil)
        scene.board.model.titleProject = nil
        ideas.quickIdea.confirming = true
        #expect(ideas.deleteTarget(row) == nil)
        ideas.quickIdea.confirming = false
        #expect(ideas.beginNewIdea())
        #expect(ideas.deleteTarget(row) == nil)
        let draft = try #require(ideas.newIdea)
        ideas.cancelNewIdea(draft)
        host.changed.value = true
        ideas.read(row.id, again: true)
        #expect(ideas.deleteTarget(row) == nil)
        try await a35Until("a later detail than the list") { ideas.shown(row).title == "Edited elsewhere" }
        #expect(ideas.deleteTarget(row) == nil)
        host.changed.value = false
        ideas.read(row.id, again: true)
        try await a35Until("read the saved revision again") { ideas.deleteTarget(row) != nil }
        let generation = try #require(await target.machine.connection.chatActionGeneration)
        ideas.askToDelete(target, generation: generation)
        #expect(ideas.deletePrompt == nil)
        host.starting.value = true
        scene.asks.refresh()
        try await a35Until("a starting build for the idea") { scene.asks.rows.first?.ask.state == "starting" }
        #expect(ideas.deleteTarget(row) == nil && host.deletes.value.isEmpty)
    }
}

@MainActor @Test func a3926_rechecksTheSessionAndVisitRejectsAmbiguousAndReplacedHosts() async throws {
    try await a3926Scene { scene in
        let app = scene.app, ideas = scene.ideas, row = scene.row, id = row.id.hostID
        let mac = try #require(app.hosts[id])
        let first = try await scene.ask()
        app.hosts["another"] = mac
        ideas.confirmDelete(first)
        #expect(ideas.deletePrompt == nil && ideas.sendingDelete == nil && ideas.deleteTarget(row) == nil)
        app.hosts["another"] = nil
        app.hosts[id]?.connectionState = .disconnected
        #expect(ideas.deleteTarget(row) == nil && ideas.deleteHint(row) == DashboardIdeaDelete.unavailable)
        app.hosts[id] = mac
        app.hosts[id]?.work.supportsIdeaDeletion = false
        #expect(ideas.deleteTarget(row) == nil && ideas.deleteHint(row)?.contains("Update") == true)
        app.hosts[id] = mac
        let visit = try await scene.ask(), lastRead = ideas.lists.read
        scene.board.model.cameForward()
        ideas.confirmDelete(visit)
        #expect(ideas.sendingDelete == nil)
        try await a35Until("the new visit") { ideas.lists.read > lastRead && !ideas.lists.isLoading && ideas.deleteTarget(row) != nil }
        let stale = try await scene.ask()
        let oldReads = scene.host.detailReads.value
        let replacement = A3926Replacement(source: scene.host)
        app.dialer = { _ in replacement }
        try await app.connect(mac.record)
        try await a35Until("a new verified connection") {
            app.hosts[id]?.connection !== mac.connection && app.hosts[id]?.work.supportsIdeaDeletion == true && app.chat.isReady(id)
        }
        ideas.confirmDelete(stale)
        #expect(ideas.sendingDelete == nil && scene.host.deletes.value.isEmpty)
        ideas.refresh(again: true)
        try await a35Until("the replacement Mac's list") { !ideas.lists.isLoading }
        let current = try #require(ideas.deleteMac(id))
        #expect(ideas.listedOn[id] == current)
        try await a35Until("re-read the same revision from the new connection") { scene.host.detailReads.value > oldReads && ideas.reading == nil }
        #expect(ideas.readOn[row.id] == current && ideas.deleteTarget(row) != nil)
        #expect(scene.host.deletes.value.isEmpty)
    }
}

@MainActor @Test func a3926_failureIsLocalAndNeverRetriesOrRemovesTheSavedIdea() async throws {
    try await a3926Scene { scene in
        scene.host.refused.value = true
        let id = try await scene.ask()
        try scene.press("ideas.delete.confirm")
        try await a35Until("a local refusal") { scene.ideas.deleteNotice != nil && scene.ideas.deletePrompt == nil }
        let message = try #require(scene.ideas.deleteNotice)
        #expect(message.contains("Refresh") && !message.contains("Private diagnostic"))
        #expect(scene.ideas.current(scene.row) != nil && !scene.ideas.canAskToDelete(scene.row.id))
        scene.ideas.confirmDelete(id)
        scene.ideas.refresh(again: true)
        try await a35Until("explicit refresh") { scene.ideas.canAskToDelete(scene.row.id) && scene.ideas.deleteTarget(scene.row) != nil }
        #expect(scene.host.deletes.value.count == 1)
    }
}

@MainActor @Test func a3926_lateRepliesDoNotAffectAnotherVisitOrRestoreDeletedDetails() async throws {
    try await a3926Scene { scene in
        let ideas = scene.ideas, row = scene.row
        let commands = try #require(ideas.commands)
        let photo = try #require(ideas.photoKeys(of: row).first)
        try await a35Until("photo ready to retry") {
            if case .failed = ideas.photos[photo] { return true }
            return false
        }
        var delayed: (@MainActor (DashboardCommands.Answer) -> Void)?
        var delayedPhoto: (@MainActor (DashboardCommands.Answer) -> Void)?
        DashboardCommands.register(.init(hosts: commands.hosts, isReady: commands.isReady, send: { host, body, reply in
            switch body {
            case .readIdea: delayed = reply
            case .readIdeaPhoto: delayedPhoto = reply
            default: commands.send(host, body, reply)
            }
        }), for: scene.board.model)
        ideas.refresh(again: true)
        ideas.read(row.id, again: true)
        #expect(ideas.deleteTarget(row) == nil)
        let reply = try #require(delayed)
        let replyPhoto = try #require(delayedPhoto)
        ideas.pick(scene.other)
        ideas.pick(row.id)
        DashboardCommands.register(commands, for: scene.board.model)
        ideas.refresh(again: true)
        _ = try await scene.ask()
        try scene.press("ideas.delete.confirm")
        try await a35Until("deletion acknowledged") { ideas.deleteNotice == "Idea deleted." }
        reply(.success(.idea(row.idea)))
        replyPhoto(.failure(.unexpected))
        #expect(ideas.wholes[row.id] == nil && ideas.photos[photo] == nil && !ideas.rows.contains(row))
    }
    try await a3926Scene { scene in
        let ideas = scene.ideas, other = scene.other
        scene.host.beforeReply.value = { ideas.pick(other) }
        _ = try await scene.ask()
        try scene.press("ideas.delete.confirm")
        try await a35Until("a different selection before the reply") {
            scene.host.deletes.value.count == 1 && ideas.sendingDelete == nil && ideas.selection == .idea(other)
        }
        #expect(ideas.deleteNotice == nil && ideas.current(scene.row) != nil)
        ideas.refresh(again: true)
        try await a35Until("the host's next successful list") { !ideas.lists.isLoading && ideas.rows.map(\.id) == [other] }
    }
}
