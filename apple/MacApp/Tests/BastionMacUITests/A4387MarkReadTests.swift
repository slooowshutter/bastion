import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class ReadScene4387 {
    let scene: A905Scene
    let hosts = A1802Hosts()
    let chat: ChatController
    let work: WorkController
    var palette: PaletteController { scene.controller.palette }
    var changes = 0

    init() throws {
        let scene = try A905Scene(theme: "graphite")
        self.scene = scene
        let owner = scene.controller
        owner.palette = PaletteController(owner: owner, style: scene.style, defaults: UserDefaults(suiteName: scene.suite))
        owner.attachDashboardSample()
        chat = try #require(owner.chat)
        work = try #require(owner.work)
        var data = WorkState()
        data.projects = [BNProject.with { $0.projectID = "project"; $0.name = "Slopes"; $0.createdMs = 4 }]
        data.workspaces = ["base", "lift"].map { name in
            BNWorkspace.with {
                $0.projectID = "project"
                $0.workspaceID = name
                $0.createdMs = 9
                $0.name = name
                $0.state = .ready
            }
        }
        data.chats = ["first", "second", "elsewhere", "pending", "busy", "failed"].map { id in
            BNChat.with {
                $0.chatID = id
                $0.workspaceID = id == "elsewhere" ? "lift" : "base"
                $0.createdMs = 10
                $0.state = id == "busy" ? .running : .idle
                $0.lastSeq = 11
                if id == "pending" { $0.pendingApprovals = 1 }
                if id == "failed" { $0.lastTurn.status = .failed }
            }
        }
        hosts.works["home"] = data
        let commands = hosts.commands
        work.hosts = commands.hosts
        work.isConnected = commands.isReady
        chat.hosts = commands.hosts
        chat.isReady = commands.isReady
        chat.selection = { [weak work] in work?.selected }
        chat.sampleState = { _ in nil }
        work.changed = {}
        work.show(workspaceID: "base", onHost: "home")
        chat.changed = { [weak self] in self?.changes += 1 }
    }

    func finish() {
        palette.close()
        scene.finish()
    }

    func open() throws -> PaletteItem {
        palette.open(">mark as read", animated: false)
        scene.root.layoutSubtreeIfNeeded()
        return try #require(palette.items.first { $0.key == "workspace.markRead" })
    }
}

@MainActor @Test func a4387_markReadClearsOnlyTheOfferedDotsAndLeavesNewerMessagesUnread() throws {
    let bench = try ReadScene4387()
    defer { bench.finish() }
    let row = try bench.open()
    #expect(row.label == "Workspace: Mark as read")
    let chats = try #require(bench.hosts.works["home"]?.chats)
    #expect(bench.chat.dot(of: chats[0]) == .unread && bench.changes == 0)
    bench.palette.runSelected()
    #expect(!bench.palette.isOpen && bench.changes == 1)
    #expect(chats.prefix(2).allSatisfy { bench.chat.dot(of: $0) == .idle })
    #expect(bench.chat.dot(of: chats[2]) == .unread)
    #expect(bench.chat.dot(of: chats[3]) == .needsYou)
    #expect(bench.chat.dot(of: chats[4]) == .working)
    for var chat in chats.suffix(3) {
        chat.pendingApprovals = 0
        chat.state = .idle
        chat.clearLastTurn()
        #expect(bench.chat.dot(of: chat) == .unread)
    }
    bench.palette.open(">mark as read", animated: false)
    #expect(!bench.palette.items.contains { $0.key == row.key })
    var later = chats[0]
    later.lastSeq += 1
    bench.hosts.works["home"]?.chats[0] = later
    row.run()
    #expect(bench.chat.dot(of: later) == .unread && bench.changes == 1)
    #expect(bench.hosts.sent.isEmpty && !bench.scene.window.isVisible)
}

@MainActor @Test func a4387_rejectsStaleCursorsReplacedChatsOtherWorkspacesOfflineAndAmbiguousDots() throws {
    let bench = try ReadScene4387()
    defer { bench.finish() }
    let data = try #require(bench.hosts.works["home"])
    let first = try bench.open()
    bench.hosts.works["home"]?.chats[0].lastSeq += 1
    first.run()
    #expect(bench.changes == 0 && bench.chat.dot(of: data.chats[1]) == .unread)
    bench.palette.close()
    let replaced = try bench.open()
    bench.hosts.works["home"]?.chats[0].createdMs += 1
    replaced.run()
    bench.palette.close()
    let moved = try bench.open()
    bench.work.show(workspaceID: "lift", onHost: "home")
    moved.run()
    bench.palette.close()
    bench.work.show(workspaceID: "base", onHost: "home")
    let disconnected = try bench.open()
    bench.hosts.ready.remove("home")
    disconnected.run()
    #expect(bench.palette.markReadCommand == nil)
    bench.hosts.ready.insert("home")
    bench.hosts.works["work"] = data
    #expect(bench.palette.markReadCommand == nil)
    bench.hosts.works["work"] = nil
    bench.scene.controller.home.show(page: .overview)
    #expect(bench.palette.markReadCommand == nil)
    disconnected.run()
    #expect(bench.changes == 0 && bench.hosts.sent.isEmpty)
    #expect(data.chats.prefix(2).allSatisfy { bench.chat.dot(of: $0) == .unread })
    #expect(!bench.scene.window.isVisible)
}
