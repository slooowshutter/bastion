import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class Readers4440 {
    let shell: DockChatHost
    let dock: DockView
    let chat: ChatController
    var hosts: [WorkHost]
    var selected = 0
    var key = false

    init(_ defaults: UserDefaults) {
        _ = NSApplication.shared
        let style = StyleModel(defaults: MemoryDefaults())
        shell = DockChatHost(chats: [("shared", "Shared")], style: style)
        let panels = shell.panels
        let layout = DockLayout.standard(left: [], middle: panels.map(\.id), right: [], bottom: [])
        dock = DockView(panels: panels, layout: layout, style: style)
        chat = ChatController(shell: shell, defaults: defaults)
        hosts = ["first", "second"].map { id in
            var work = WorkState()
            work.projects = [.with { $0.projectID = "repo"; $0.name = "Trail" }]
            work.workspaces = [.with { $0.workspaceID = "slope"; $0.projectID = "repo"; $0.name = id; $0.state = .ready; $0.createdMs = 2 }]
            work.chats = [.with {
                $0.workspaceID = "slope"
                $0.chatID = "shared"
                $0.createdMs = 3
                $0.state = .idle
                $0.lastSeq = id == "first" ? 19 : 4
            }]
            return WorkHost(chip: HostChip(id: id, name: id, shortName: id, colorHex: ""), work: work)
        }
        shell.join(dock, chat: chat)
        chat.hosts = { [weak self] in self?.hosts ?? [] }
        chat.windowIsKey = { [weak self] in self?.key ?? false }
        chat.selection = { [weak self] in
            guard let self, self.hosts.indices.contains(self.selected) else { return nil }
            let host = self.hosts[self.selected]
            return WorkSelection(hostID: host.chip.id, workspace: host.work.workspaces[0], project: host.work.projects[0])
        }
    }

    func show(_ index: Int, key: Bool = true) {
        selected = index
        self.key = key
        chat.follow()
    }

    var dots: [AgentDot] { chat.railDots().map(\.dot) }

    var mark: AgentDot? {
        shell.setHeaderCenter(nil, width: 0)
        return dock.panel(DockChatHost.panelID("shared"))?.mark
    }

    func removeSource(workspace: Bool) {
        var event = BNHostMessage()
        let removed = BNRemoved.with { $0.id = workspace ? "slope" : "shared" }
        event.hostEvent.event = workspace ? .workspaceRemoved(removed) : .chatRemoved(removed)
        chat.receive(event, from: "first")
    }
}

@MainActor @Test func a4440_onlyTheKeyWindowReadsItsPanesAndDotsUseTheOwningStream() throws {
    let suite = "a4440-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let page = Readers4440(defaults)
    page.show(0, key: false)
    #expect(page.dots == [.unread, .unread])
    let selection = try #require(page.chat.selection())
    #expect(page.chat.unreadPositions(in: selection).isEmpty)
    page.key = true
    page.chat.markSeen()
    #expect(page.dots == [.idle, .unread] && page.mark == nil)
    #expect(page.chat.dot(of: page.hosts[0].work.chats[0]) == .idle)
    #expect(page.chat.dot(of: page.hosts[1].work.chats[0]) == .unread)
    #expect(page.chat.dot(ofWorkspace: "slope", onHost: "second") == .unread)
    var stream = ChatState()
    stream.chat = page.hosts[0].work.chats[0]
    stream.chat.state = .running
    stream.lastSeq = 25
    page.chat.sampleState = { _ in stream }
    #expect(page.dots == [.working, .unread] && page.mark == .working)
    page.chat.sampleState = { _ in nil }
    page.show(1, key: false)
    #expect(page.mark == .unread && page.dots == [.idle, .unread])
    page.show(1)
    #expect(page.mark == nil && page.dots == [.idle, .idle])
    #expect(page.dock.window == nil)
}

@MainActor @Test func a4440_deferredReadsFlushBothHostsAndSurviveReversedSnapshots() throws {
    let suite = "a4440-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let page = Readers4440(defaults)
    for index in [1, 0] {
        page.show(index)
        page.hosts[index].work.chats[0].lastSeq += 1
        page.chat.markSeen()
    }
    let before = Readers4440(defaults)
    before.hosts = page.hosts
    #expect(before.dots == [.unread, .unread])
    page.chat.saveSeen()
    let restored = Readers4440(defaults)
    restored.hosts = Array(page.hosts.reversed())
    #expect(restored.dots == [.idle, .idle])
    restored.hosts[0].work.chats[0].lastSeq += 1
    #expect(restored.dots == [.unread, .idle])
    restored.hosts[1].work.chats[0].lastSeq += 1
    #expect(restored.dots == [.unread, .unread])
}

@MainActor @Test func a4440_removalDropsOnlyThatHostsDeferredPosition() throws {
    for workspace in [true, false] {
        let suite = "a4440-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let page = Readers4440(defaults)
        page.show(1)
        page.show(0)
        page.hosts[0].work.chats[0].lastSeq += 1
        page.chat.markSeen()
        page.removeSource(workspace: workspace)
        page.chat.saveSeen()
        #expect(page.dots == [.unread, .idle])
        #expect(defaults.integer(forKey: "bastion.chat.seen.shared") == 4)
        #expect(Readers4440(defaults).dots == [.unread, .idle])
    }
}

@MainActor @Test func a4440_legacyPositionRequiresOneOwnerAndCannotFollowAHostChange() throws {
    for ambiguous in [false, true] {
        let suite = "a4440-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = "bastion.chat.seen.shared"
        defaults.set(19, forKey: legacy)
        let page = Readers4440(defaults)
        if !ambiguous { page.hosts.removeLast() }
        #expect(page.dots == (ambiguous ? [.unread, .unread] : [.idle]))
        let later = Readers4440(defaults)
        later.hosts.removeFirst()
        #expect(later.dots == [.unread])
        later.show(0)
        #expect(defaults.integer(forKey: legacy) == 4)
        let both = Readers4440(defaults)
        #expect(both.dots == (ambiguous ? [.unread, .idle] : [.idle, .idle]))
    }
}

@MainActor @Test func a4440_onlyACompletedMoveCarriesReadsToMatchingRows() throws {
    let suite = "a4440-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let page = Readers4440(defaults)
    page.show(0)
    page.hosts[1].work.chats[0].createdMs += 1
    page.chat.moveReadPositions(in: "slope", from: "first", to: "second")
    #expect(page.dots == [.idle, .unread])
    page.hosts[1].work.chats = page.hosts[0].work.chats
    #expect(page.dots == [.idle, .unread])
    page.chat.moveReadPositions(in: "slope", from: "first", to: "second")
    page.removeSource(workspace: true)
    #expect(page.dots == [.unread, .idle])
    page.hosts[1].work.chats[0].lastSeq += 1
    #expect(page.dots == [.unread, .unread])
}

@MainActor @Test(arguments: [true, false])
func a4440_legacyReadWaitsForEveryPairedHostSnapshot(_ collision: Bool) throws {
    let suite = "a4440-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(19, forKey: "bastion.chat.seen.shared")
    let page = Readers4440(defaults)
    let delayed = page.hosts[1].work
    page.hosts[1].work = WorkState()
    page.chat.isReady = { $0 != "second" }
    #expect(page.dots == [.unread])
    page.chat.isReady = { _ in true }
    page.chat.hasHostSnapshot = { $0 != "second" }
    #expect(page.dots == [.unread])
    #expect(defaults.object(forKey: "bastion.chat.seenByHost.shared") == nil)
    page.chat.hasHostSnapshot = { _ in true }
    if collision { page.hosts[1].work = delayed }
    #expect(page.dots == (collision ? [.unread, .unread] : [.idle]))
    let restored = Readers4440(defaults)
    #expect(restored.dots == (collision ? [.unread, .unread] : [.idle, .unread]))
}

@MainActor @Test(arguments: ["absent", "missingChat", "missingWorkspace", "duplicateChat", "duplicateWorkspace", "differentWorkspace"])
func a4440_moveCannotSeedAnUnverifiedDestination(_ change: String) throws {
    let suite = "a4440-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let page = Readers4440(defaults)
    page.show(0)
    var target = page.hosts[1].work
    switch change {
    case "absent": target = WorkState()
    case "missingChat": target.chats = []
    case "missingWorkspace": target.workspaces = []
    case "duplicateChat": target.chats += target.chats
    case "duplicateWorkspace": target.workspaces += target.workspaces
    default: target.workspaces[0].createdMs += 1
    }
    page.hosts[1].work = target
    page.chat.moveReadPositions(in: "slope", from: "first", to: "second")
    page.chat.saveSeen()
    let restored = Readers4440(defaults)
    restored.hosts[1].work.chats[0].createdMs += 1
    page.hosts = restored.hosts
    #expect(page.dots == [.idle, .unread])
    #expect(restored.dots == [.idle, .unread])
}
