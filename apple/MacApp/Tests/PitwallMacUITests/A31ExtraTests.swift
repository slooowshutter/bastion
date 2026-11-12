import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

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
    let notifier = Notifier(bundleIdentifier: "com.pitwall.app") { poster }
    _ = notifier.update(current: [chat("c1", .working), chat("c2", .working)], onScreenChatID: nil, appActive: false, now: t0)
    // Both change in one update: both are posted, in the order of `current`.
    let out = notifier.update(current: [chat("c2", .needsYou), chat("c1", .needsYou)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(1))
    #expect(out.map(\.chatID) == ["c2", "c1"])
    #expect(poster.posted.map(\.id) == ["chat.c2", "chat.c1"])
    #expect(poster.permissionAsks == 1)
}

@MainActor @Test func a31_theBadgeReads99At99() {
    let badge = UnreadBadgeView(count: 99)
    #expect(text(badge, UnreadID.badgeText) == "99")
    #expect(badge.count == 99 && !badge.isHidden)
    #expect(badge.intrinsicContentSize.height == Theme.Review.countBadge)
    #expect(badge.intrinsicContentSize.width > Theme.Review.countBadge)
}
