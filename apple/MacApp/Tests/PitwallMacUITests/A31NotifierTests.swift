import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A31, the part in the app: the notifier, the
// badge of the rail and the menu item. The rules are in the doc comments
// of `Notify/Notifier.swift`. No test here makes a call to the
// notification center of macOS.

@MainActor
private final class FakePoster: NotificationPoster {
    var onOpen: (@MainActor (String, String) -> Void)?
    var permissionAsks = 0
    var posted: [(id: String, notification: ChatNotification)] = []
    /// What was called, in order.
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

@MainActor @Test func a31_theNotifierPostsWhatTheRuleGives() {
    let poster = FakePoster()
    var made = 0
    let notifier = Notifier(bundleIdentifier: "com.pitwall.app") {
        made += 1
        return poster
    }
    #expect(notifier.isOn && made == 0, "the poster is made only for a first notification")

    // The first snapshot notifies nothing, whatever it holds.
    #expect(notifier.update(current: [chat("c1", .needsYou), chat("c2", .working)], onScreenChatID: nil, appActive: true, now: t0).isEmpty)
    #expect(made == 0 && poster.calls.isEmpty)

    // A change seen live.
    let out = notifier.update(current: [chat("c1", .needsYou), chat("c2", .unread)], onScreenChatID: "c1", appActive: true, now: t0.addingTimeInterval(5))
    #expect(out.map(\.chatID) == ["c2"] && out.first?.kind == .finished)
    #expect(made == 1 && poster.calls == ["permission", "post chat.c2"])
    #expect(poster.posted.first?.notification.title == "Standings tie-break · Chat c2 finished")

    // The same dots again: nothing. The permission is asked one time only.
    #expect(notifier.update(current: [chat("c1", .needsYou), chat("c2", .unread)], onScreenChatID: "c1", appActive: true, now: t0.addingTimeInterval(6)).isEmpty)
    _ = notifier.update(current: [chat("c1", .working), chat("c2", .unread)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(7))
    let again = notifier.update(current: [chat("c1", .needsYou, tool: "Bash"), chat("c2", .unread)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(8))
    #expect(again.map(\.chatID) == ["c1"] && poster.permissionAsks == 1 && made == 1)
    #expect(poster.posted.last?.id == "chat.c1" && poster.posted.last?.notification.body == "Approve or deny: Bash")
}

@MainActor @Test func a31_theGapAndTheReset() {
    let poster = FakePoster()
    let notifier = Notifier(bundleIdentifier: "com.pitwall.app") { poster }
    func step(_ dot: AgentDot, at seconds: TimeInterval) -> Int {
        notifier.update(current: [chat("c1", dot)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(seconds)).count
    }
    #expect(step(.working, at: 0) == 0)
    #expect(step(.unread, at: 1) == 1)
    #expect(step(.working, at: 2) == 0)
    #expect(step(.error, at: 20) == 0, "19 seconds after the last one: inside the gap")
    #expect(step(.working, at: 21) == 0)
    #expect(step(.unread, at: 31) == 1, "30 seconds after the last one that was posted")
    #expect(poster.posted.count == 2)

    // After a reconnect the first snapshot is no change.
    #expect(step(.working, at: 100) == 0)
    notifier.reset()
    #expect(step(.needsYou, at: 200) == 0)
    #expect(step(.working, at: 201) == 0 && step(.needsYou, at: 202) == 1)
    // A chat that left and came back is new: no change seen live.
    _ = notifier.update(current: [], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(300))
    #expect(step(.needsYou, at: 301) == 0)
}

@MainActor @Test func a31_noBundleIdentifierMakesNoCallAtAll() {
    for identifier in [nil, ""] as [String?] {
        var made = 0
        let notifier = Notifier(bundleIdentifier: identifier) {
            made += 1
            return FakePoster()
        }
        #expect(!notifier.isOn)
        _ = notifier.update(current: [chat("c1", .working)], onScreenChatID: nil, appActive: false, now: t0)
        let out = notifier.update(current: [chat("c1", .needsYou)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(1))
        #expect(out.count == 1, "the rule still answers")
        #expect(made == 0, "and nothing is made or posted")
    }
}

@MainActor @Test func a31_aClickOnANotificationShowsItsChat() {
    let poster = FakePoster()
    let notifier = Notifier(bundleIdentifier: "com.pitwall.app") { poster }
    var opened: [String] = []
    notifier.onOpen = { chat, workspace in opened.append("\(workspace)/\(chat)") }
    _ = notifier.update(current: [chat("c1", .working)], onScreenChatID: nil, appActive: false, now: t0)
    _ = notifier.update(current: [chat("c1", .error)], onScreenChatID: nil, appActive: false, now: t0.addingTimeInterval(1))
    #expect(poster.onOpen != nil)
    poster.onOpen?("c1", "w1")
    #expect(opened == ["w1/c1"])
}

@MainActor @Test func a31_theBadgeOfTheRail() throws {
    let badge = UnreadBadgeView(count: 3)
    let look = Theme.Review.self
    #expect(badge.identifier?.rawValue == UnreadID.badge && text(badge, UnreadID.badgeText) == "3")
    #expect(badge.intrinsicContentSize == NSSize(width: look.countBadge, height: look.countBadge))
    #expect(textColor(badge, UnreadID.badgeText) == Theme.Color.bg && (find(badge, UnreadID.badgeText) as? NSTextField)?.font == Theme.Font.ui(look.countBadgeSize, .semibold))
    let (page, size) = blackPage(badge, size: badge.intrinsicContentSize, inset: 8)
    let png = try shoot(page, size: size, as: "a31-badge.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 8 + 2.5, y: 8 + look.countBadge / 2)), Theme.Color.blue, tolerance: 6))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 8.5, y: 8.5)), Theme.Color.bg), "the badge is round")
    #expect(badge.hitTest(NSPoint(x: badge.frame.midX, y: badge.frame.midY)) == nil, "a click goes through it")

    badge.count = 128
    #expect(text(badge, UnreadID.badgeText) == "99+" && badge.intrinsicContentSize.width > look.countBadge + 4 && badge.intrinsicContentSize.height == look.countBadge)
    #expect(badge.count == 128)
    badge.count = 0
    #expect(badge.isHidden && badge.intrinsicContentSize == .zero)
    badge.count = 1
    #expect(!badge.isHidden)
}

@MainActor @Test func a31_theMenuItemNextUnread() {
    final class Target: NSObject {
        @objc func go(_ sender: Any?) {}
    }
    let target = Target()
    let item = NextUnreadMenu.makeItem(target: target, action: #selector(Target.go(_:)))
    #expect(item.title == "Next Unread" && item.keyEquivalent == "j" && item.keyEquivalentModifierMask == .command)
    #expect(item.identifier?.rawValue == UnreadID.menuItem && item.target === target && item.action == #selector(Target.go(_:)))
    #expect(NextUnreadMenu.isEnabled(rail: [chat("a", .idle), chat("b", .unread)], currentChatID: "a"))
    #expect(!NextUnreadMenu.isEnabled(rail: [chat("a", .idle), chat("b", .unread)], currentChatID: "b"))
    #expect(!NextUnreadMenu.isEnabled(rail: [], currentChatID: nil))
}
