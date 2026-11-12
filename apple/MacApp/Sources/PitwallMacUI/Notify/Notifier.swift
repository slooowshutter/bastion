import AppKit
import PitwallKit
import UserNotifications

// Card A31. The thin part of the notifications: it keeps the dots of the
// chats as they were, asks `NotifyRule` (PitwallKit) what a change gives,
// and posts with `UNUserNotificationCenter`. Also the count beside the
// button of the rail and the menu item "Next Unread". CONTRACTS-6.md
// section 8.

/// Where notifications go. The app has one that talks to macOS
/// (`SystemNotificationPoster`); a test gives its own.
@MainActor
public protocol NotificationPoster: AnyObject {
    /// Asks macOS for the permission to show notifications (the dialog is
    /// the owner's). Called one time, before the first `post`.
    func requestPermission()

    /// Shows one notification. A newer one with the same `id` replaces
    /// the older one.
    func post(id: String, notification: ChatNotification)

    /// Called when the owner clicks a notification: the chat ID and the
    /// workspace ID of that notification.
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)? { get set }
}

/// The notifications of the app.
///
/// **No bundle identifier, no call.** A program with no bundle identifier
/// (`swift run`, a test) must make no call to the notification center at
/// all: `UNUserNotificationCenter.current()` stops such a program. So the
/// notifier gets the identifier and a closure that makes the poster, and
/// calls that closure only when the identifier is not `nil` and not
/// empty, and only when it has a first notification to post. With no
/// identifier `update` still keeps the dots, and posts nothing.
@MainActor
public final class Notifier {
    /// A click on a notification: show this chat of this workspace. The
    /// owner of the notifier (card A35) selects it and makes the app active.
    public var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?

    /// - Parameters:
    ///   - bundleIdentifier: `Bundle.main.bundleIdentifier` in the app.
    ///   - makePoster: makes the poster. In the app:
    ///     `{ SystemNotificationPoster() }`.
    public init(bundleIdentifier: String?, makePoster: @escaping @MainActor () -> any NotificationPoster) {
        notBuilt("A31")
    }

    /// False with no bundle identifier: nothing is ever posted.
    public var isOn: Bool { notBuilt("A31") }

    /// The dots of the chats changed, or the app or the chat on the screen
    /// changed. The owner of the notifier calls it after every such change.
    ///
    /// 1. Asks `NotifyRule.notifications` with the dots that the call
    ///    before left (`nil` at the first call and after `reset()`), with
    ///    `current`, `onScreenChatID`, `appActive`, the times of the last
    ///    notification of each chat, and `now`.
    /// 2. For each notification of the answer, in order: writes `now` as
    ///    the last time of its chat; and, when `isOn`, posts it with the
    ///    `id` "chat.<chatID>". Before the first post of its life the
    ///    notifier makes the poster, sets its `onOpen` (it passes the
    ///    click on to `onOpen` of the notifier) and calls
    ///    `requestPermission()` one time.
    /// 3. Keeps the dot of each chat of `current` for the next call. A
    ///    chat that is not in `current` any more is forgotten, with its
    ///    last time.
    ///
    /// The answer is what step 1 gave (also with no bundle identifier),
    /// for the tests and the log.
    @discardableResult
    public func update(current: [ChatDotInfo], onScreenChatID: String?, appActive: Bool, now: Date) -> [ChatNotification] {
        notBuilt("A31")
    }

    /// Forgets the dots: the next `update` is a first snapshot and
    /// notifies nothing. The owner calls it when a connection to a host
    /// starts again. The times of the last notifications stay.
    public func reset() {
        notBuilt("A31")
    }
}

/// The poster of the app: `UNUserNotificationCenter.current()`. It is
/// made only in a program with a bundle identifier (see `Notifier`), so no
/// test makes one.
///
/// - `requestPermission()`: `requestAuthorization(options: [.alert,
///   .sound])`. A refusal and an error are written to the log
///   (`NSLog`) with their cause; nothing else happens.
/// - `post`: a request with the identifier `id`, a content with the title
///   and the body of the notification (an empty body is not set), the
///   default sound, and `userInfo` with the keys "chat" and "workspace";
///   no trigger (it shows at once). An error of `add` is written to the
///   log with its cause.
/// - It is the delegate of the center. A click on a notification
///   (`userNotificationCenter(_:didReceive:)`) calls `onOpen` on the main
///   actor with the two values of `userInfo`. While the app is in front
///   (`willPresent`), a notification still shows as a banner with its
///   sound: `NotifyRule` already left out the chat that the owner looks at.
@MainActor
public final class SystemNotificationPoster: NSObject, NotificationPoster {
    public var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?

    public override init() {
        notBuilt("A31")
    }

    public func requestPermission() {
        notBuilt("A31")
    }

    public func post(id: String, notification: ChatNotification) {
        notBuilt("A31")
    }
}

/// The identifiers of the small views of card A31.
public enum UnreadID {
    /// The badge of the rail, and its label.
    public static let badge = "unread.badge"
    public static let badgeText = "unread.badge.text"
    /// The menu item "Next Unread".
    public static let menuItem = "unread.next"
}

/// The count beside the button of the rail: how many chats need the
/// owner, are unread or failed (`NextUnread.count`). A round badge on
/// `Theme.Color.blue`: `Theme.Review.countBadge` high and at least as
/// wide, with corners of half its height, and a label
/// (`UnreadID.badgeText`) with `NextUnread.countText(count)` in
/// `Theme.Font.ui(countBadgeSize, .semibold)`, `bg`, centered, with
/// `countBadgePaddingX` at each side when the text is wider than one
/// digit. The view has the identifier `UnreadID.badge`. With a count of 0
/// it is hidden and its width is 0. It takes no click (`hitTest` gives
/// `nil`): a click goes to the button under it.
@MainActor
public final class UnreadBadgeView: NSView {
    public var count: Int {
        get { notBuilt("A31") }
        set { notBuilt("A31") }
    }

    public init(count: Int) {
        notBuilt("A31")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("UnreadBadgeView is made in code")
    }

    /// The size of the badge: `countBadge` high; as wide as its text plus
    /// 2 times `countBadgePaddingX`, and at least `countBadge`. A width
    /// and a height of 0 with a count of 0.
    public override var intrinsicContentSize: NSSize { notBuilt("A31") }
}

public enum NextUnreadMenu {
    /// The menu item "Next Unread": the title "Next Unread", the key
    /// equivalent "j" with the Command key (cmd-J), the identifier
    /// `UnreadID.menuItem`, this target and this action. The owner of the
    /// menu (card A35) puts it in a menu of the menu bar and sets `isEnabled`
    /// with `isEnabled(rail:currentChatID:)` each time the dots change.
    public static func makeItem(target: AnyObject?, action: Selector?) -> NSMenuItem {
        notBuilt("A31")
    }

    /// The item is on when `NextUnread.next` has an answer.
    public static func isEnabled(rail: [ChatDotInfo], currentChatID: String?) -> Bool {
        notBuilt("A31")
    }
}
