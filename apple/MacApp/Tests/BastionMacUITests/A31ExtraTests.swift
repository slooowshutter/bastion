import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A31 for the app part, beyond the acceptance tests.

@MainActor
private final class FakePoster: NotificationPoster {
    var onOpen: (@MainActor (String, String) -> Void)?
    var permissionAsks = 0
    var posted: [(id: String, notification: ChatNotification)] = []
    var calls: [String] = []

    func requestPermission() {
        permissionAsks += 1
        calls.append("permission")
    }

    func post(id: String, notification: ChatNotification) {
        posted.append((id, notification))
        calls.append("post \(id)")
    }
}

private func chat(_ id: String, _ dot: AgentDot, tool: String = "") -> ChatDotInfo {
    ChatDotInfo(id: id, workspaceID: "w1", workspaceName: "Standings tie-break", chatTitle: "Chat \(id)", dot: dot, approvalTool: tool)
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor @Test func a31_twoChatsChangeInOneUpdateAndBothArePosted() {
    let poster = FakePoster()
    let notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.mac") { poster }
    _ = notifier.update(current: [chat("c1", .working), chat("c2", .working)], onScreenChatID: nil, appActive: false, now: t0)
    // Both change in one update: both are posted, in the order of `current`.
    let out = notifier.update(current: [chat("c2", .needsYou), chat("c1", .needsYou)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(1))
    #expect(out.map(\.chatID) == ["c2", "c1"])
    #expect(poster.posted.map(\.id) == ["chat.c2", "chat.c1"])
    #expect(poster.permissionAsks == 1)
}

@MainActor @Test func a31_theBadgeReads99At99() {
    // Card A920: the count after the title of the dock's tab Workspaces.
    let dock = dockHost()
    dock.unreadCount = 99
    #expect(dock.dockView.panel(DockWorkShell.panelID)?.aside == "99")
}
