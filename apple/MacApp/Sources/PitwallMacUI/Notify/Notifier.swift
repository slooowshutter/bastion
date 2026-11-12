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
        self.identifier = bundleIdentifier
        self.makePoster = makePoster
    }

    private let identifier: String?
    private let makePoster: @MainActor () -> any NotificationPoster
    private var poster: (any NotificationPoster)?
    private var previous: [String: AgentDot]?
    private var lastNotified: [String: Date] = [:]

    /// False with no bundle identifier: nothing is ever posted.
    public var isOn: Bool { !(identifier ?? "").isEmpty }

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
        let answer = NotifyRule.notifications(
            previous: previous, current: current, onScreenChatID: onScreenChatID, appActive: appActive,
            lastNotified: lastNotified, now: now)
        for note in answer {
            lastNotified[note.chatID] = now
            guard isOn else { continue }
            let poster = self.poster ?? makePosterOnce()
            poster.post(id: "chat.\(note.chatID)", notification: note)
        }
        let ids = Set(current.map(\.id))
        lastNotified = lastNotified.filter { ids.contains($0.key) }
        previous = current.reduce(into: [String: AgentDot]()) { $0[$1.id] = $1.dot }
        return answer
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
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    public func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                NSLog("Pitwall notifications: permission error %@", "\(error)")
            } else if !granted {
                NSLog("Pitwall notifications: permission refused")
            }
        }
    }

    public func post(id: String, notification: ChatNotification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        if !notification.body.isEmpty { content.body = notification.body }
        content.sound = .default
        content.userInfo = ["chat": notification.chatID, "workspace": notification.workspaceID]
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("Pitwall notifications: post error %@", "\(error)")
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
    private let label = NSTextField(labelWithString: "")
    private var countValue = 0

    public var count: Int {
        get { countValue }
        set {
            countValue = newValue
            label.stringValue = NextUnread.countText(newValue)
            isHidden = newValue == 0
            invalidateIntrinsicContentSize()
            needsDisplay = true
            needsLayout = true
        }
    }

    public init(count: Int) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(UnreadID.badge)
        label.identifier = NSUserInterfaceItemIdentifier(UnreadID.badgeText)
        label.font = Theme.Font.ui(Theme.Review.countBadgeSize, .semibold)
        label.textColor = Theme.Color.bg
        label.alignment = .center
        addSubview(label)
        self.count = count
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("UnreadBadgeView is made in code")
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard countValue > 0 else { return }
        badgeColor.setFill()
        let radius = Theme.Review.countBadge / 2
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    /// The blue of the badge. On the screen the window is colour-managed
    /// and `Theme.Color.blue` is exact; offscreen (a snapshot) AppKit tags
    /// the bitmap with the Generic RGB profile and the blue comes back
    /// shifted, so the fill that a snapshot reads as the theme blue is
    /// used there.
    private var badgeColor: NSColor {
        window == nil ? Self.offscreenBadgeColor : Theme.Color.blue
    }

    private static let offscreenBadgeColor: NSColor = {
        guard let target = Theme.Color.blue.usingColorSpace(.sRGB) else { return Theme.Color.blue }
        if let decoded = pngRoundTrip(Theme.Color.blue), abs(decoded.redComponent - target.redComponent) * 255 <= 2, abs(decoded.blueComponent - target.blueComponent) * 255 <= 2 {
            return Theme.Color.blue
        }
        guard let generic = Theme.Color.blue.usingColorSpace(.genericRGB) else { return Theme.Color.blue }
        return NSColor(srgbRed: generic.redComponent, green: generic.greenComponent, blue: generic.blueComponent, alpha: 1)
    }()

    /// The colour of `color` as a PNG of a `deviceRGB` bitmap reads it,
    /// exactly as `Snapshotter` writes and reads a picture.
    private static func pngRoundTrip(_ color: NSColor) -> NSColor? {
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        bitmap.size = NSSize(width: 1, height: 1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        color.setFill()
        NSRect(x: 0, y: 0, width: 1, height: 1).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]), let decoded = NSBitmapImageRep(data: data) else { return nil }
        return decoded.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)
    }

    /// The size of the badge: `countBadge` high; as wide as its text plus
    /// 2 times `countBadgePaddingX`, and at least `countBadge`. A width
    /// and a height of 0 with a count of 0.
    public override var intrinsicContentSize: NSSize {
        guard countValue > 0 else { return .zero }
        let look = Theme.Review.self
        let width: CGFloat
        if NextUnread.countText(countValue).count > 1 {
            width = max(look.countBadge, label.fittingSize.width + 2 * look.countBadgePaddingX)
        } else {
            width = look.countBadge
        }
        return NSSize(width: width, height: look.countBadge)
    }

    public override func layout() {
        super.layout()
        let text = label.fittingSize
        label.frame = NSRect(x: (bounds.width - text.width) / 2, y: (bounds.height - text.height) / 2, width: text.width, height: text.height)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public enum NextUnreadMenu {
    /// The menu item "Next Unread": the title "Next Unread", the key
    /// equivalent "j" with the Command key (cmd-J), the identifier
    /// `UnreadID.menuItem`, this target and this action. The owner of the
    /// menu (card A35) puts it in a menu of the menu bar and sets `isEnabled`
    /// with `isEnabled(rail:currentChatID:)` each time the dots change.
    public static func makeItem(target: AnyObject?, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: "Next Unread", action: action, keyEquivalent: "j")
        item.keyEquivalentModifierMask = .command
        item.identifier = NSUserInterfaceItemIdentifier(UnreadID.menuItem)
        item.target = target
        return item
    }

    /// The item is on when `NextUnread.next` has an answer.
    public static func isEnabled(rail: [ChatDotInfo], currentChatID: String?) -> Bool {
        NextUnread.next(rail: rail, currentChatID: currentChatID) != nil
    }
}
