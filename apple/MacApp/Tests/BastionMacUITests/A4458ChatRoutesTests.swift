import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func chat4458(_ id: String, _ created: UInt64, asking: Bool = false) -> BNChat {
    .with {
        $0.workspaceID = "trail"
        $0.chatID = id
        $0.title = id
        $0.createdMs = created
        $0.state = .idle
        $0.lastSeq = 1
        if asking { $0.pendingApprovals = 1 }
    }
}

@MainActor private func hosts4458(
    first: [BNChat], second: [BNChat], _ test: @MainActor (AppModel) async throws -> Void
) async throws {
    let snapshot = BNHostSnapshot.with {
        $0.projects = [.with { $0.projectID = "p"; $0.name = "Trail" }]
        $0.workspaces = [.with { $0.workspaceID = "trail"; $0.projectID = "p"; $0.state = .ready }]
        $0.chats = first
    }
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .createChat? = command.body else { return nil }
        return .chat(chat4458("fresh", 5))
    }) { app, _ in
        try await a35Until("the first workspace") { app.hosts["rec-box"]?.work.workspaces.count == 1 }
        let order = app.order
        var other = try #require(app.hosts["rec-box"])
        other.record.id = "studio"
        other.record.name = "Studio"
        other.work.chats = second
        app.hosts["studio"] = other
        app.order.append("studio")
        defer { app.hosts["studio"] = nil; app.order = order }
        // Both records share an in-memory transport. Follow real selections
        // without subscribing that transport to a second Mac's streams.
        let connection = app.chat.connection
        app.chat.connection = { $0 == "studio" ? nil : connection($0) }
        app.work.changed = { [weak app] in app?.chat.follow() }
        app.chat.changed = { [weak app] in app?.chat.follow() }
        app.chat.windowIsKey = { false }
        try await test(app)
    }
}

@MainActor @Test func a4458_nextUnreadStartsAtTheShownCopyAndSkipsAmbiguousChatsWithoutLosingTheirCounts() async throws {
    try await hosts4458(
        first: [chat4458("first", 1, asking: true), chat4458("shared", 2, asking: true), chat4458("unread", 3)],
        second: [chat4458("before", 1, asking: true), chat4458("shared", 2), chat4458("after", 3, asking: true)]
    ) { app in
        app.chat.show("shared", inWorkspace: "trail")
        app.work.show(workspaceID: "trail", onHost: "studio")
        #expect(app.chat.shown == ShownChat(hostID: "studio", workspaceID: "trail", chatID: "shared"))
        for (host, chat) in [("studio", "after"), ("rec-box", "first"), ("studio", "before")] {
            try #require(app.hasNextUnread)
            app.showNextUnread()
            #expect(app.work.selected?.hostID == host)
            #expect(app.chat.shown == ShownChat(hostID: host, workspaceID: "trail", chatID: chat))
        }
        #expect(NextUnread.count(rail: app.chat.railDots()) == 6)
        app.usage.openChat("after")
        #expect(app.chat.shown == ShownChat(hostID: "studio", workspaceID: "trail", chatID: "after"))
    }
}

@MainActor @Test func a4458_staleClicksStillRaiseTheWindowWithoutOpeningAnotherChat() async throws {
    try await hosts4458(
        first: [chat4458("current", 1), chat4458("shared", 2)],
        second: [chat4458("shared", 1, asking: true), chat4458("unique", 2)]
    ) { app in
        var raised = 0
        app.bringAppForward = { _ in raised += 1 }
        app.showChat("current", inWorkspace: "trail")
        let original = try #require(app.chat.shown)
        let open = try #require(app.notifier.onOpen)
        open("missing", "trail")
        open("shared", "trail")
        open("unique", "other")
        app.usage.openChat("shared")
        app.usage.openChat("unique")
        #expect(raised == 3 && app.chat.shown == original)
        app.hosts["studio"]?.connectionState = .disconnected
        open("unique", "trail")
        #expect(!app.hasNextUnread && app.chat.shown == original)
        #expect(NextUnread.count(rail: app.chat.railDots()) == 4)
        app.hosts["studio"]?.connectionState = .ready
        app.hosts["studio"]?.work.workspaces[0].state = .archived
        open("unique", "trail")
        #expect(!app.hasNextUnread && app.chat.shown == original)
        app.hosts["studio"]?.work.workspaces[0].state = .ready
        app.hosts["studio"]?.work.chats.removeLast()
        app.showChat("unique", inWorkspace: "trail")
        #expect(!app.hasNextUnread && app.chat.shown == original)
        app.hosts["studio"]?.work.chats.append(chat4458("unique", 2))
        try #require(app.hasNextUnread)
        open("unique", "trail")
        #expect(raised == 6 && app.work.selected?.hostID == "studio")
        #expect(app.chat.shown == ShownChat(hostID: "studio", workspaceID: "trail", chatID: "unique"))
        #expect(app.host.window?.isVisible != true)
    }
}

@MainActor @Test func a4458_onlyTheCreatingMacCanListOrReplaceItsPendingChat() async throws {
    try await hosts4458(first: [], second: []) { app in
        let made = await app.chat.newChat(inWorkspace: "trail", onHost: "rec-box")
        try #require(made == "fresh")
        #expect(app.chat.chats(ofWorkspace: "trail", onHost: "studio").isEmpty)
        var other = chat4458("fresh", 2)
        other.title = "Other Mac"
        app.hosts["studio"]?.work.chats = [other]
        #expect(app.chat.chats(ofWorkspace: "trail", onHost: "studio") == [other])
        #expect(app.chat.chats(ofWorkspace: "trail", onHost: "rec-box") == [chat4458("fresh", 5)])
        #expect(!app.hasNextUnread)
        var listed = chat4458("fresh", 5)
        listed.title = "Host updated"
        app.hosts["rec-box"]?.work.chats = [listed]
        #expect(app.chat.chats(ofWorkspace: "trail", onHost: "rec-box") == [listed])
        #expect(!app.hasNextUnread)
    }
}
