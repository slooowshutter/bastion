import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private func withUnread4574(_ body: @MainActor (AppModel, AppStatusReader, AppStatusActions, [BNChat]) throws -> Void) async throws {
    let project = BastionID.make(), space = BastionID.make()
    let snapshot = BNHostSnapshot.with { state in
        state.projects = [.with { $0.projectID = project; $0.name = "Trail"; $0.kind = .folder; $0.createdMs = 1 }]
        state.workspaces = [.with {
            $0.projectID = project; $0.workspaceID = space; $0.name = "Guide"; $0.state = .ready; $0.createdMs = 2
        }]
        state.chats = ["Changes", "Review", "Design"].enumerated().map { index, title in
            .with {
                $0.chatID = BastionID.make(); $0.workspaceID = space; $0.title = title; $0.agent = "claude"
                $0.createdMs = UInt64(index + 3); $0.activeMs = UInt64(9 - index)
                $0.state = .idle; $0.lastSeq = 1
            }
        }
    }
    try await withFixApp(snapshot: snapshot) { app, dock in
        try await a35Until("paired Mac with chats") {
            LiveMachineTarget.resolve("rec-box", in: app) != nil && app.hosts["rec-box"]?.work.chats == snapshot.chats
        }
        app.chat.windowIsKey = { false }
        // FixHost serves the host snapshot only. Keep the waiting dot on that stream.
        app.chat.followsInBackground = false
        app.hosts["rec-box"]?.work.chats[2].pendingApprovals = 1
        app.showChat(snapshot.chats[0].chatID, inWorkspace: space)
        let reader = AppStatusReader(app: app, dock: dock)
        let actions = reader.actions(style: StyleModel(defaults: .standard))
        try body(app, reader, actions, snapshot.chats)
    }
}

@MainActor @Test func a4574_liveMenuShowsTheCurrentChatWithoutReadingAndNavigatesToTheChosenChat() async throws {
    try await withUnread4574 { app, reader, actions, chats in
        let dots = app.chat.railDots()
        app.chat.windowIsKey = { true }
        let item = try #require(AppStatusWords.notifications(reader.read(), actions))
        let menu = try #require(item.menu)
        #expect(item.text == "3" && item.detail == "to read" && item.click == nil)
        #expect(menu.rows.map(\.text) == ["Changes", "Review", "Design"])
        #expect(menu.rows.map(\.selected) == [true, false, false])
        #expect(menu.rows.last?.detail == "Needs you · Guide · Box")
        #expect(menu.rows.last?.tone == .warn)
        let rows = StatusBarView.lines(of: menu).compactMap { line -> StatusBarMenuRow? in
            guard case .row(let spec) = line else { return nil }
            return StatusBarMenuRow(spec: spec)
        }
        try #require(rows.count == 3)
        #expect(rows[1].accessibilityLabel() == "Review, Unread · Guide · Box")
        #expect(app.chat.railDots() == dots)
        app.chat.windowIsKey = { false }
        #expect(rows[1].accessibilityPerformPress())
        #expect(app.chat.shown?.chatID == chats[1].chatID)
        let next = try #require(AppStatusWords.notifications(reader.read(), actions)?.menu?.footer)
        #expect(next.text == "Next unread")
        next.run()
        #expect(app.chat.shown?.chatID == chats[2].chatID)
    }
}

@MainActor @Test func a4574_staleMenuCannotNavigateAfterAReconnectDuplicateOrRevisedUnreadPosition() async throws {
    try await withUnread4574 { app, reader, actions, _ in
        let id = "rec-box"
        let original = try #require(app.hosts[id])
        let front = try #require(app.chat.shown)
        let menu = try #require(AppStatusWords.notifications(reader.read(), actions)?.menu)
        let open = try #require(menu.rows.first(where: { $0.text == "Review" })?.run)
        let footer = try #require(menu.footer)
        @MainActor func stillHere() {
            open()
            #expect(app.chat.shown == front)
            footer.run()
            #expect(app.chat.shown == front)
        }
        app.hosts[id]?.work.chats[1].lastSeq += 1
        stillHere()
        app.hosts[id] = original
        app.hosts[id]?.work.chats[1].createdMs += 1
        stillHere()
        app.hosts[id] = original
        app.hosts[id]?.state.epoch = 2
        stillHere()
        app.hosts[id] = original
        app.hosts[id]?.connectionState = .disconnected
        stillHere()
        app.hosts[id] = original
        app.hosts[id]?.record.firstHostID = "other"
        stillHere()
        app.hosts[id] = original
        var duplicate = original
        duplicate.record.id = "alias"
        app.hosts["alias"] = duplicate
        app.order.append("alias")
        defer { app.hosts["alias"] = nil; app.order.removeAll { $0 == "alias" } }
        stillHere()
        let fallback = try #require(AppStatusWords.notifications(reader.read(), actions))
        #expect(fallback.text == "6" && fallback.menu == nil && fallback.click != nil)
    }
}

@MainActor @Test func a4574_unsafeLabelsAreHiddenAndASingleDotKeepsItsOriginalClick() async throws {
    try await withUnread4574 { app, reader, actions, chats in
        let id = "rec-box"
        app.hosts[id]?.record.name = "Box\nOther"
        app.hosts[id]?.work.workspaces[0].name = "/private/folder"
        app.hosts[id]?.work.chats[1].title = "Contact office@example.invalid"
        let menu = try #require(AppStatusWords.notifications(reader.read(), actions)?.menu)
        #expect(menu.rows.first(where: { $0.text == "Chat" })?.detail == "Unread · Workspace · Mac")
        app.hosts[id]?.work.chats[0].lastSeq = 0
        app.hosts[id]?.work.chats[1].lastSeq = 0
        let item = try #require(AppStatusWords.notifications(reader.read(), actions))
        #expect(item.menu == nil && item.tooltip == "1 chat to read. Click for it")
        item.click?(NSView())
        #expect(app.chat.shown?.chatID == chats[2].chatID)
    }
}
