import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

@Test func a3176_onlyVisibleTextWithNoLinkTargetsCommandsOrFoldedEvents() throws {
    let hidden: [PhoneChatEntry] = [
        .init(id: "tool", block: .tool(title: "Private tool", status: "done")),
        .init(id: "approval", block: .approval(.init(detail: "Approval", command: "command", machine: .home))),
        .init(id: "end", block: .turnEnd(["Complete"])),
        .init(id: "empty", block: .owner(time: "", text: " \n\t ")),
        .init(id: "wake", block: .authored(PhoneChiefSample.wake)),
    ]
    #expect(PhoneChatTab.preview(in: hidden) == nil)
    var blocks: [PhoneChatEntry] = [.init(id: "owner", block: .owner(time: "", text: " \n Check this  \nthen that"))]
    #expect(PhoneChatTab.preview(in: blocks + hidden) == "Check this")
    let link = try #require(URL(string: "https://example.com/target").flatMap(SafeLink.init))
    blocks.append(.init(id: "answer", block: .agentText([.bold("See "), .link(text: "the guide", link)])))
    #expect(PhoneChatTab.preview(in: blocks + hidden) == "See the guide")
    blocks.append(.init(id: "list", block: .agentList([[.plain("Old")], [.code("Fix"), .plain(" "), .file(name: "main.swift", line: 3)]])))
    #expect(PhoneChatTab.preview(in: blocks) == "Fix main.swift:3")
}

@Test func a3176_agesUseTheMacClockAndMissingDatesStayMissing() {
    var chat = BNChat()
    let clock = PhoneModel.HostClock(recordID: "mac", offset: 120)
    #expect(PhoneChatTab.activity(of: chat, clock: clock) == nil)
    chat.createdMs = 180_000
    #expect(PhoneChatTab.activity(of: chat, clock: clock) == Date(timeIntervalSince1970: 60))
    chat.activeMs = 300_000
    let tab = PhoneChatTab(id: "b", title: "Test", state: .idle, selected: false, activity: PhoneChatTab.activity(of: chat, clock: clock))
    #expect(tab.age(at: Date(timeIntervalSince1970: 60)) == "now")
    #expect(tab.age(at: Date(timeIntervalSince1970: 300)) == "2m")
    #expect(tab.age(at: Date(timeIntervalSince1970: 3780)) == "1h")
}

@MainActor @Test func a3176_chatAndGitFactsStayOnTheirOwnMacWorkspaceAndSequence() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var records: [HostRecord] = []
    for (name, host) in [("Home", home), ("Office", office)] {
        var snapshot = phoneSnapshot()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].originURL = PhoneShipSample.repository
        snapshot.projects[0].organizationID = "org"
        snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
        snapshot.workspaces[0].branch = name
        snapshot.workspaceProgress = [.with {
            $0.workspaceID = "ws-1"
            $0.linesAdded = 0
            if name == "Home" { $0.linesRemoved = 0 }
        }]
        snapshot.chats[0].title = name + " title"
        snapshot.chats[0].activeMs = 5000
        var other = snapshot.chats[0]
        other.chatID = "chat-2"
        other.title = ""
        other.activeMs = 2000
        snapshot.chats.append(other)
        await host.set(snapshot: snapshot)
        await host.set(session: phoneSession(), for: "chat-1")
        let url = try #require(URL(string: "ws://127.0.0.1:\(name == "Home" ? 7433 : 7434)/v1/socket"))
        records.append(try await pairedRecord(id: name, name: name, url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("paired hosts") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    for (name, host) in [("Home", home), ("Office", office)] {
        let key = PhoneGitKey(recordID: name, workspaceID: "ws-1")
        let otherKey = PhoneGitKey(recordID: name == "Home" ? "Office" : "Home", workspaceID: "ws-1")
        model.watchChat("chat-1", on: name)
        func values() -> ChatValues? { PhoneRoot.chatValues(of: model, recordID: name, workspaceID: "ws-1") }
        await phoneEventually("the selected chat is caught up") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
        #expect(values()?.tabs.allSatisfy { $0.preview == nil } == true)
        var event = BNAgentEvent()
        event.seq = 1
        event.itemID = "answer"
        event.itemCompleted.item.itemID = event.itemID
        event.itemCompleted.item.kind = .assistantText
        event.itemCompleted.item.text = name + " response"
        try await host.pushSessionEvent(event, chat: "chat-1")
        await phoneEventually("first event") { model.chat?.state.lastSeq == 1 }
        let chat = try #require(values())
        #expect(chat.workspace.machine.name == name && chat.workspace.branch == name)
        #expect(chat.projectID == "proj-1")
        #expect(chat.tabs.first(where: \.selected)?.title == name + " title")
        #expect(chat.tabs.first(where: \.selected)?.preview == name + " response")
        let other = try #require(chat.tabs.first { !$0.selected })
        #expect(other.preview == nil && other.title == "New chat" && other.state == .idle && other.activity != nil)
        #expect(PhoneRoot.chatValues(of: model, recordID: otherKey.recordID, workspaceID: "ws-1") == nil)
        #expect(PhoneRoot.chatChips(of: model, otherKey, values: chat).ship == nil)
        let chips = PhoneRoot.chatChips(of: model, key, values: chat)
        #expect(chips.counts == (name == "Home" ? .init(added: 0, removed: 0) : nil))
        #expect(await host.activeStreams().filter { $0.hasPrefix("session:") } == ["session:chat-1"])
        #expect(model.gitWatchers.isEmpty)
        let ship = try #require(chips.ship)
        ship.watch(true)
        var git = BNGitState()
        git.branch = "previous"
        git.linesAdded = 23
        git.linesRemoved = 14
        git.pullRequest.number = 5
        git.pullRequest.state = .draft
        model.received(.state(workspaceID: key.workspaceID, git), recordID: key.recordID)
        let stale = PhoneRoot.chatChips(of: model, key, values: chat)
        #expect(stale.counts == nil && stale.ship?.summary.title == "Pull request")
        git.branch = name
        model.received(.state(workspaceID: key.workspaceID, git), recordID: key.recordID)
        let watched = PhoneRoot.chatChips(of: model, key, values: chat)
        #expect(watched.counts == .init(added: 23, removed: 14))
        #expect(watched.ship?.summary.title == "Pull request #5" && watched.ship?.summary.detail == "Draft")
        watched.ship?.watch(false)
        #expect(model.gitWatchers.isEmpty)
        #expect(PhoneRoot.chatChips(of: model, key, values: chat).counts == chips.counts)
        var update = BNHostEvent()
        update.chatUpserted = phoneSnapshot(lastSeq: 2).chats[0]
        try await host.pushHostEvent(update)
        await phoneEventually("a new message is ahead of the visible blocks") { model.chat?.state.chat.lastSeq == 2 }
        #expect(values()?.tabs.allSatisfy { $0.preview == nil } == true)
    }
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Test func a3176_narrowSheetKeepsActionLabelsAndFullCountsAtBothSizes() {
    let key = PhoneGitKey(recordID: "office", workspaceID: "ws")
    let sheet = ChatsSheet(
        workspace: PhoneSample.chatWorkspace,
        tabs: [
            .init(id: "a", title: "Testing", state: .working, selected: true, preview: "Tests running"),
            .init(id: "b", title: "Another chat", state: .idle, selected: false),
        ],
        select: { _ in }, add: {}, openTerminal: {},
        ship: PhoneShipEntry(summary: PhoneShip.summary(git: nil, stage: .inReview), sheet: { AnyView(EmptyView()) }),
        changes: PhoneChangesEntry(id: key, source: { nil }), projectID: "proj", counts: .init(added: 4182, removed: 0)
    ).frame(width: PhoneTheme.Drawer.width)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(view)
        func label(_ id: String) -> String? { nodes.first { $0.id == id }?.object.accessibilityLabel?() ?? nil }
        #expect(label("chats.counts") == "Changes, 4182 added, 0 removed")
        #expect(label("chats.ship") == "Pull request, In review")
        #expect(label("chat.tab.a") == "Working, Testing, Tests running")
        #expect(label("chat.tab.b") == "Idle, Another chat")
        for id in ["chats.changes", "open-terminal", "chat.new"] {
            #expect(nodes.contains { $0.id == id })
        }
    }
}
#endif
