import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A955c, the state that the app holds of a moved chat (CONTRACTS-8.md 7.11): both hosts list the workspace and
// its chats under the same IDs, the source's copy `MOVED`. A pane on one copy holds that copy's stream only: the dot
// of the other copy, the rail and its count, Needs you, "Next Unread" and the notifications read the other copy's
// own. Both orders of the hosts. The real `AppModel` with no engine; each host a scripted host in memory
// (`A929Host`), whose chat streams the test gives as the app does (`ChatController.receive`).

private let heldSource = "host-source"
private let heldTarget = "host-target"
private let heldChat = "c-moved"

private final class A955cHeldTokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A955cHeldPoster: NotificationPoster {
    var posted: [ChatNotification] = []
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) { posted.append(notification) }
}

/// The record of the chat on one host: on the source, idle at the move; on the target, `waits` with one approval.
private func a955cHeldRecord(waits: Bool) -> PWChat {
    var chat = a959Chat(heldChat, "w-moved", state: waits ? .requiresAction : .idle, minutesAgo: waits ? 1 : 5)
    chat.lastSeq = waits ? 6 : 4
    return chat
}

/// The work of one host: the workspace "w-moved" with its chat; on the source, moved to the target.
private func a955cHeldWork(onHost hostID: String, targetWaits: Bool) -> WorkState {
    var work = WorkState()
    var project = PWProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    var workspace = a959Workspace("w-moved", "Moved")
    if hostID == heldSource {
        workspace.state = .moved
        workspace.movedToHostID = heldTarget
    }
    work.workspaces = [workspace]
    work.chats = [a955cHeldRecord(waits: hostID == heldTarget && targetWaits)]
    return work
}

/// The first event of a reset: an approval that waits.
private func a955cHeldAsk(_ requestID: String) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = 6
    event.turnID = "t1"
    event.itemID = "tool-\(requestID)"
    event.tsMs = a959NowMs - 60_000
    event.body = .approvalRequested(a959Request(requestID))
    return event
}

/// The app with the source and the target in `order`, each joined to its scripted host. The owner looks at the
/// window, and the app is the active one.
@MainActor
private final class A955cHeldRig {
    let app: AppModel
    let poster = A955cHeldPoster()
    let links: [String: A929Host]
    let order: [String]
    var targetWaits: Bool
    private let suite = "a955c-held-\(UUID().uuidString)"

    init(_ order: [String], targetWaits: Bool) async throws {
        self.order = order
        self.targetWaits = targetWaits
        let root = URL(fileURLWithPath: "/tmp/pw-a955c-held-\(UUID().uuidString.prefix(8))")
        let defaults = try #require(UserDefaults(suiteName: suite))
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A955cHeldTokens(), defaults: defaults, dock: dockHost())
        let poster = poster
        app.notifier = Notifier(bundleIdentifier: "dev.pitwall.test", makePoster: { poster })
        app.bringAppForward = { _ in }
        app.appIsActive = { true }
        app.chat.windowIsKey = { true }
        app.chat.isReady = { _ in true }
        var links: [String: A929Host] = [:]
        for id in order { links[id] = try await A929Host() }
        self.links = links
        app.chat.connection = { links[$0]?.connection }
        // Weak: a late task of the app (a stream that the end of the test closed) may still ask.
        let hosts: @MainActor () -> [WorkHost] = { [weak self] in self?.hosts() ?? [] }
        app.work.hosts = hosts
        app.chat.hosts = hosts
        app.review.hosts = hosts
    }

    func hosts() -> [WorkHost] {
        order.map { id in
            WorkHost(
                chip: HostChip(id: id, name: id, shortName: id, colorHex: "#4ade80"), work: a955cHeldWork(onHost: id, targetWaits: targetWaits))
        }
    }

    /// The copy of the chat on `hostID` comes in front, with its pane, and its stream starts.
    func open(onHost hostID: String, approvals: [PWAgentEvent]) async throws {
        app.showChat(heldChat, inWorkspace: "w-moved", onHost: hostID)
        let slot = try #require(app.chat.slots[heldChat])
        #expect(slot.chat.hostID == hostID && slot.model != nil, "a pane on \(hostID), \(order)")
        try await watched(onHost: hostID)
        reset(onHost: hostID, approvals: approvals)
    }

    func watched(onHost hostID: String) async throws {
        let link = try #require(links[hostID])
        try await a35Until("the chat is watched on \(hostID)") { await link.host.subscribed.contains("session:\(heldChat)") }
    }

    /// A reset of the copy's stream, then its end of catching up, as a connection gives them.
    func reset(onHost hostID: String, approvals: [PWAgentEvent]) {
        var reset = PWSessionReset()
        reset.seq = approvals.isEmpty ? 4 : 6
        reset.chat = a955cHeldRecord(waits: !approvals.isEmpty)
        reset.pendingApprovals = approvals
        app.chat.receive(.reset(chatID: heldChat, reset), from: hostID)
        app.chat.receive(.catchingUp(chatID: heldChat, false), from: hostID)
        app.render()
    }

    /// The rail's entry of the chat on `hostID`: the rail lists the hosts in their order, one chat each here.
    func railEntry(onHost hostID: String) throws -> ChatDotInfo {
        let copies = app.chat.railDots().filter { $0.id == heldChat }
        #expect(copies.count == 2, "the rail lists both copies, \(order)")
        let index = try #require(order.firstIndex(of: hostID))
        return try #require(index < copies.count ? copies[index] : nil)
    }

    func finish() async {
        for link in links.values { await link.stop() }
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

@MainActor @Test func a955c_withAPaneOnTheMovedSourceTheLiveCopysApprovalShowsInItsDotTheRailNeedsYouNextUnreadAndANotification() async throws {
    for order in [[heldSource, heldTarget], [heldTarget, heldSource]] {
        let rig = try await A955cHeldRig(order, targetWaits: false)
        do {
            let app = rig.app
            // The owner reads the source's copy: its pane holds its stream, which waits on nothing.
            try await rig.open(onHost: heldSource, approvals: [])
            #expect(app.chat.dot(of: a955cHeldRecord(waits: false), onHost: heldSource) == .idle, "\(order)")
            #expect(rig.poster.posted.isEmpty)

            // The live agent asks: the target's record waits, and the app follows that copy's stream in the
            // background.
            rig.targetWaits = true
            app.render()
            #expect(app.chat.followedChats == [ShownChat(hostID: heldTarget, workspaceID: "w-moved", chatID: heldChat)], "\(order)")
            try await rig.watched(onHost: heldTarget)
            rig.reset(onHost: heldTarget, approvals: [a955cHeldAsk("r1")])

            // Its dot, its rail entry and the rail's count show it; the source's pane keeps its own dot.
            #expect(app.chat.dot(of: a955cHeldRecord(waits: true), onHost: heldTarget) == .needsYou, "\(order)")
            #expect(app.chat.dot(of: a955cHeldRecord(waits: false), onHost: heldSource) == .idle, "\(order)")
            let live = try rig.railEntry(onHost: heldTarget)
            #expect(live.dot == .needsYou && live.workspaceID == "w-moved", "\(order)")
            #expect(try rig.railEntry(onHost: heldSource).dot == .idle, "\(order)")
            #expect(NextUnread.count(rail: app.chat.railDots()) == 1, "\(order)")

            // Needs you lists it on the target, with the approval its stream holds.
            let state = DashboardController.read(work: app.work, chat: app.chat)
            #expect(state.asks.map(\.agent.hostID) == [heldTarget], "\(order)")
            #expect(state.asks.first?.approval?.requestID == "r1", "\(order)")

            // A notification says it, though the source's copy of the chat is on the screen.
            #expect(rig.poster.posted.map(\.kind) == [.needsYou], "\(order): \(rig.poster.posted.map(\.title))")

            // "Next Unread" goes to it, on the target.
            #expect(app.hasNextUnread, "\(order)")
            app.showNextUnread()
            #expect(app.work.selected?.hostID == heldTarget, "\(order)")
        } catch {
            await rig.finish()
            throw error
        }
        await rig.finish()
    }
}

@MainActor @Test func a955c_aPaneOnTheLiveCopyLendsItsApprovalToNeitherTheMovedSourcesDotNorTheRail() async throws {
    for order in [[heldSource, heldTarget], [heldTarget, heldSource]] {
        let rig = try await A955cHeldRig(order, targetWaits: true)
        do {
            let app = rig.app
            // The owner reads the live copy, whose stream has one approval that waits.
            try await rig.open(onHost: heldTarget, approvals: [a955cHeldAsk("r1")])
            #expect(app.chat.state.approvals.map(\.id) == ["r1"], "\(order)")

            // The source's copy keeps its own dot: it waits on nothing.
            #expect(app.chat.dot(of: a955cHeldRecord(waits: true), onHost: heldTarget) == .needsYou, "\(order)")
            #expect(app.chat.dot(of: a955cHeldRecord(waits: false), onHost: heldSource) == .idle, "\(order)")
            #expect(try rig.railEntry(onHost: heldSource).dot == .idle, "\(order)")
            #expect(try rig.railEntry(onHost: heldTarget).dot == .needsYou, "\(order)")
            #expect(app.chat.railDots().filter { $0.dot == .needsYou }.count == 1, "\(order)")
            #expect(app.chat.dot(ofWorkspace: "w-moved", onHost: heldSource) == .idle, "\(order)")

            // Needs you lists the live copy once.
            let state = DashboardController.read(work: app.work, chat: app.chat)
            #expect(state.asks.map(\.agent.hostID) == [heldTarget], "\(order)")
            #expect(state.asks.first?.approval?.requestID == "r1", "\(order)")
        } catch {
            await rig.finish()
            throw error
        }
        await rig.finish()
    }
}
