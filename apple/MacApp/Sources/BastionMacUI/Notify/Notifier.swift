import AppKit
import Combine
import BastionKit
import UserNotifications

// Card A31. The thin part of the notifications: it keeps the dots of the
// chats as they were, asks `NotifyRule` (BastionKit) what a change gives,
// and posts with `UNUserNotificationCenter`. Also the count beside the
// button of the rail and the menu item "Next Unread". CONTRACTS-6.md
// section 8.
// Card A938. The owner's choices of the Notifications page of Settings
// (`NotificationSettings`, in `Settings/Pages/NotificationsPage.swift`):
// which kinds are posted, only in the background or not, with which sound,
// and the count on the Dock icon.

/// Card A938. The sound of a notification: one of the Mac's
/// (`/System/Library/Sounds`), or none. The web's values.
public enum NotificationSound: String, CaseIterable, Sendable {
    case none, glass, ping, pop, tink

    /// The Mac's name of the sound ("Glass"); nil for none.
    public var name: String? { self == .none ? nil : rawValue.capitalized }
}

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

    /// Card A938. Shows one notification with this sound (`.none`: none).
    /// What the notifier calls. By default `post(id:notification:)`, which
    /// leaves the sound to the poster.
    func post(id: String, notification: ChatNotification, sound: NotificationSound)

    /// Called when the owner clicks a notification: the chat ID and the
    /// workspace ID of that notification.
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)? { get set }
}

extension NotificationPoster {
    public func post(id: String, notification: ChatNotification, sound: NotificationSound) {
        post(id: id, notification: notification)
    }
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
        self.identifier = bundleIdentifier
        self.makePoster = makePoster
        watchSettings()
    }

    /// Card A938. The owner's choices, read at each `update` and each post,
    /// so a change counts from the next one; a change of "Count on the Dock
    /// icon" shows on the icon at once. The app's by default; a test gives
    /// its own.
    var settings = NotificationSettings.shared {
        didSet {
            watchSettings()
            settingsChanged()
        }
    }

    /// Card A938. Puts the count on the Dock icon, or takes it away (`nil`).
    /// A test gives its own.
    public var showBadge: @MainActor (_ label: String?) -> Void = { label in NSApp?.dockTile.badgeLabel = label }

    private let identifier: String?
    private let makePoster: @MainActor () -> any NotificationPoster
    private var poster: (any NotificationPoster)?
    private var previous: [String: AgentDot]?
    private var lastNotified: [String: Date] = [:]
    /// The count of the chats of the last `update` that wait for the owner.
    private var waiting = 0
    /// The label that `showBadge` got last; `badgeShown` false: none yet.
    private var badge: String?
    private var badgeShown = false
    private var settingsWatch: AnyCancellable?

    /// False with no bundle identifier: nothing is ever posted.
    public var isOn: Bool { !(identifier ?? "").isEmpty }

    /// The dots of the chats changed, or the app or the chat on the screen
    /// changed. The owner of the notifier calls it after every such change.
    ///
    /// 1. Asks `NotifyRule.notifications` with the dots that the call
    ///    before left (`nil` at the first call and after `reset()`), with
    ///    `current`, `onScreenChatID`, `appActive`, the times of the last
    ///    notification of each chat, and `now`; and keeps of its answer
    ///    those that `settings` lets through (card A938): the kind's switch
    ///    is on, and "Only while Bastion is in the background" is off or
    ///    the app is not active.
    /// 2. For each notification kept, in order: writes `now` as the last
    ///    time of its chat; and, when `isOn`, posts it with the `id`
    ///    "chat.<chatID>" and the sound of `settings`. Before the first
    ///    post of its life the notifier makes the poster, sets its `onOpen`
    ///    (it passes the click on to `onOpen` of the notifier) and calls
    ///    `requestPermission()` one time.
    /// 3. Keeps the dot of each chat of `current` for the next call. A
    ///    chat that is not in `current` any more is forgotten, with its
    ///    last time.
    /// 4. Card A938. Puts on the Dock icon the count of the chats of
    ///    `current` that wait for the owner, the count of "Next Unread"
    ///    (`NextUnread.count`), while "Count on the Dock icon" is on and the
    ///    count is above 0; else the icon has none.
    ///
    /// The answer is what step 1 kept (also with no bundle identifier),
    /// for the tests and the log.
    @discardableResult
    public func update(current: [ChatDotInfo], onScreenChatID: String?, appActive: Bool, now: Date) -> [ChatNotification] {
        let answer = NotifyRule.notifications(
            previous: previous, current: current, onScreenChatID: onScreenChatID, appActive: appActive,
            lastNotified: lastNotified, now: now
        ).filter { settings.allows($0.kind, appActive: appActive) }
        for note in answer {
            lastNotified[note.chatID] = now
            guard isOn else { continue }
            let poster = self.poster ?? makePosterOnce()
            poster.post(id: "chat.\(note.chatID)", notification: note, sound: settings.sound)
        }
        let ids = Set(current.map(\.id))
        lastNotified = lastNotified.filter { ids.contains($0.key) }
        previous = current.reduce(into: [String: AgentDot]()) { $0[$1.id] = $1.dot }
        waiting = NextUnread.count(rail: current)
        showCount()
        return answer
    }

    private var reviews = MacReviewAlerts()

    func reviewDisconnected(_ recordID: String) {
        reviews.disconnect(recordID)
    }

    func reviewSnapshot(_ source: MacReviewAlerts.Source, work: WorkState, progress: [BNWorkspaceProgress]) {
        reviews.snapshot(source, work: work, progress: progress)
    }

    func reviewChanged(
        _ source: MacReviewAlerts.Source, work: WorkState, progress: BNWorkspaceProgress, appActive: Bool, now: Date
    ) {
        let eligible = isOn && !(appActive && settings.isOn(.background))
        guard let note = reviews.update(source, work: work, progress: progress,
                                        enabled: eligible ? settings.reviewAlerts : BNReviewAlerts(), now: now)
        else { return }
        guard let poster = (poster ?? makePosterOnce()) as? any MacReviewPoster else {
            NSLog("Bastion notifications: this poster cannot deliver review alerts")
            return
        }
        poster.postReview(id: "review.\(BastionID.make())",
                          message: note.message, sound: settings.sound)
    }

    /// The count on the Dock icon as `settings` and the last `update` say. `showBadge` is called only for a
    /// label that differs from the one it got last.
    private func showCount() {
        let label = settings.isOn(.badge) && waiting > 0 ? NextUnread.countText(waiting) : nil
        guard !badgeShown || label != badge else { return }
        badge = label
        badgeShown = true
        showBadge(label)
    }

    /// Follows the changes of `settings`.
    private func watchSettings() {
        settingsWatch = NotificationCenter.default.publisher(for: NotificationSettings.didChange, object: settings)
            .sink { [weak self] _ in self?.settingsChanged() }
    }

    /// "Count on the Dock icon" shows on the icon at once, once an `update` gave the count.
    private func settingsChanged() {
        if badgeShown { showCount() }
    }

    private func makePosterOnce() -> any NotificationPoster {
        let made = makePoster()
        made.onOpen = { [weak self] chatID, workspaceID in self?.onOpen?(chatID, workspaceID) }
        made.requestPermission()
        poster = made
        return made
    }

    /// Forgets the dots: the next `update` is a first snapshot and
    /// notifies nothing. The owner calls it when a connection to a host
    /// starts again. The times of the last notifications stay.
    public func reset() {
        previous = nil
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
///   sound (card A938: the Mac's sound of that name, none for `.none`;
///   the default sound with no sound given), and `userInfo` with the keys
///   "chat" and "workspace"; no trigger (it shows at once). An error of
///   `add` is written to the log with its cause.
/// - It is the delegate of the center. A click on a notification
///   (`userNotificationCenter(_:didReceive:)`) calls `onOpen` on the main
///   actor with the two values of `userInfo`. While the app is in front
///   (`willPresent`), a notification still shows as a banner with its
///   sound: `NotifyRule` already left out the chat that the owner looks at.
@MainActor
public final class SystemNotificationPoster: NSObject, MacReviewPoster {
    public var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?

    public override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    public func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                NSLog("Bastion notifications: permission error %@", "\(error)")
            } else if !granted {
                NSLog("Bastion notifications: permission refused")
            }
        }
    }

    public func post(id: String, notification: ChatNotification) {
        add(id: id, notification: notification, sound: .default)
    }

    public func post(id: String, notification: ChatNotification, sound: NotificationSound) {
        // The center finds a sound by its name, as the Mac's sounds are named.
        add(id: id, notification: notification, sound: sound.name.map { UNNotificationSound(named: UNNotificationSoundName($0)) })
    }

    private func add(id: String, notification: ChatNotification, sound: UNNotificationSound?) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        if !notification.body.isEmpty { content.body = notification.body }
        content.sound = sound
        content.userInfo = ["chat": notification.chatID, "workspace": notification.workspaceID]
        deliver(id: id, content: content)
    }

    func postReview(id: String, message: String, sound: NotificationSound) {
        let content = UNMutableNotificationContent()
        content.title = "Bastion"
        content.body = message
        content.sound = sound.name.map { UNNotificationSound(named: UNNotificationSoundName($0)) }
        deliver(id: id, content: content)
    }

    private func deliver(id: String, content: UNMutableNotificationContent) {
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("Bastion notifications: post error %@", "\(error)")
            }
        }
    }
}

extension SystemNotificationPoster: UNUserNotificationCenterDelegate {
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let chatID = info["chat"] as? String, let workspaceID = info["workspace"] as? String else { return }
        // The center calls this off the main actor; only the two strings cross.
        await MainActor.run { [weak self] in self?.onOpen?(chatID, workspaceID) }
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// The identifiers of the small views of card A31.
public enum UnreadID {
    /// The menu item "Next Unread".
    public static let menuItem = "unread.next"
}

public enum NextUnreadMenu {
    /// The menu item "Next Unread": the title "Next Unread", the key
    /// equivalent "j" with Shift and Command (shift-cmd-J; cmd-J is Toggle
    /// Terminal, as in Conductor), the identifier
    /// `UnreadID.menuItem`, this target and this action. The owner of the
    /// menu (card A35) puts it in a menu of the menu bar and sets `isEnabled`
    /// with `isEnabled(rail:currentChatID:)` each time the dots change.
    public static func makeItem(target: AnyObject?, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: "Next Unread", action: action, keyEquivalent: "j")
        item.keyEquivalentModifierMask = [.command, .shift]
        item.identifier = NSUserInterfaceItemIdentifier(UnreadID.menuItem)
        item.target = target
        return item
    }

    /// The item is on when `NextUnread.next` has an answer.
    public static func isEnabled(rail: [ChatDotInfo], currentChatID: String?) -> Bool {
        NextUnread.next(rail: rail, currentChatID: currentChatID) != nil
    }
}
