import AppKit
import CoreGraphics
import PitwallKit

// Card A713. The presence of the Mac (CONTRACTS-7.md 7.4): each host of
// protocol 2 learns, with `set_presence`, whether the owner is at this Mac
// with the app in front, and which chat its window shows. A host pushes
// nothing for a chat that a device shows to the owner, so a phone gets the
// push of a chat that the owner left on the Mac only once the Mac says
// "not active".

/// What the Mac tells each host of protocol 2. A connection of version 1
/// gets nothing (2.4). The host forgets a presence when its connection ends,
/// so each new connection of version 2 gets the presence of now.
@MainActor
public final class MacPresence {
    /// One `set_presence`.
    public struct Presence: Equatable, Sendable {
        /// The app is the active app and the owner is there.
        public var active: Bool
        /// The chat that the window shows, when it is a chat of this host
        /// and `active`. Empty otherwise.
        public var chatID: String
    }

    /// Seconds since the last input of the owner on this Mac, read every
    /// quarter of `Limits.presenceIdle`. A test gives its own: no test reads
    /// the real idle time.
    var idleSeconds: @MainActor () -> TimeInterval = { MacPresence.systemIdleSeconds() }
    /// A clock in seconds that never goes back. A test moves its own.
    var uptime: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Where `start` hears that the app became active or resigned, that
    /// the Mac sleeps or the display sleeps or the session switches, and
    /// that the screen locks. A test gives its own centers.
    var appCenter: NotificationCenter = .default
    var workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    var lockCenter: NotificationCenter = DistributedNotificationCenter.default()
    /// Whether the app is the active app when `start` runs.
    var isAppActive: @MainActor () -> Bool = { NSApp?.isActive ?? false }
    /// Waits until the next reading of the idle time. A test gives its own.
    var untilNextReading: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(Limits.presenceIdle / 4)) }

    /// What keeps the owner away from the Mac until its own end comes:
    /// an input while one holds does not count (the lock screen, another
    /// user's session).
    enum Hold: Hashable, Sendable {
        case screenLocked, displayAsleep, sessionInactive, macAsleep
    }

    private let send: @MainActor (_ hostID: String, Presence) -> Void
    private var appActive = false
    /// The owner left (no input for `Limits.presenceIdle`, a lock, a sleep
    /// of the display, a session that resigned) at this time of `uptime`.
    /// The next input after it ends it.
    private var awaySince: TimeInterval?
    private var holds: Set<Hold> = []
    /// The chat of the window and its host.
    private var front: ShownChat?
    /// Each host of protocol 2 whose connection is ready, with the presence
    /// that it was told last.
    private var told: [String: Presence] = [:]
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var reader: Task<Void, Never>?

    /// `send` gives one presence to one host.
    init(send: @escaping @MainActor (_ hostID: String, Presence) -> Void) {
        self.send = send
    }

    /// The presence that a host is told now.
    func presence(forHost hostID: String) -> Presence {
        let active = appActive && awaySince == nil
        let chatID = active && front?.hostID == hostID ? front?.chatID ?? "" : ""
        return Presence(active: active, chatID: chatID)
    }

    /// The app became the active app, or stopped being it. Becoming active
    /// is the owner's act: an absence ends, unless something holds it.
    func appActiveChanged(_ active: Bool) {
        appActive = active
        if active, holds.isEmpty { awaySince = nil }
        update()
    }

    /// The chat that the window shows, `nil` for none.
    func chatInFront(_ chat: ShownChat?) {
        guard chat != front else { return }
        front = chat
        update()
    }

    /// The screen locked, the display or the Mac sleeps, or the session
    /// resigned: not active at once, until `ownerBack` of the same hold and
    /// then the owner's next input.
    func ownerLeft(_ hold: Hold) {
        holds.insert(hold)
        if awaySince == nil { awaySince = uptime() }
        update()
    }

    /// The end of a hold: the unlock, the wake, the session active again.
    /// Only an input after it counts.
    func ownerBack(_ hold: Hold) {
        guard holds.remove(hold) != nil else { return }
        if awaySince != nil { awaySince = uptime() }
        update()
    }

    /// One reading of the idle time. No input for `Limits.presenceIdle`:
    /// not active, since that last input. Active again when no hold is on
    /// and the idle time is shorter than the time since the absence began
    /// by more than one second: the two clocks are read apart, and their
    /// jitter is no input.
    func readIdle() {
        let now = uptime()
        let idle = idleSeconds()
        if let since = awaySince {
            if holds.isEmpty, idle < now - since - 1 { awaySince = nil }
        } else if idle >= Limits.presenceIdle {
            awaySince = now - idle
        }
        update()
    }

    /// A connection to a host became ready with this `welcome.protocol`.
    /// Version 2 or more: the host gets the presence of now. Version 1: nothing.
    func hostReady(_ hostID: String, version: UInt32) {
        guard version >= 2 else {
            told[hostID] = nil
            return
        }
        let now = presence(forHost: hostID)
        told[hostID] = now
        send(hostID, now)
    }

    /// The connection to a host is not ready: the host forgot the presence.
    func hostGone(_ hostID: String) {
        told[hostID] = nil
    }

    /// Tells each ready host of version 2 whose presence changed.
    private func update() {
        for hostID in told.keys.sorted() {
            let now = presence(forHost: hostID)
            guard told[hostID] != now else { continue }
            told[hostID] = now
            send(hostID, now)
        }
    }

    // MARK: The app

    /// Follows the app, the screen and the session, and reads the idle time
    /// every quarter of `Limits.presenceIdle`. The app calls it once at its start.
    func start() {
        guard reader == nil else { return }
        appActiveChanged(isAppActive())
        observe(appCenter, NSApplication.didBecomeActiveNotification) { $0.appActiveChanged(true) }
        observe(appCenter, NSApplication.didResignActiveNotification) { $0.appActiveChanged(false) }
        // The Mac is about to sleep: "not active" goes out now, while the
        // system still waits for this observer.
        observe(workspaceCenter, NSWorkspace.willSleepNotification) { $0.ownerLeft(.macAsleep) }
        observe(workspaceCenter, NSWorkspace.didWakeNotification) { $0.ownerBack(.macAsleep) }
        observe(workspaceCenter, NSWorkspace.screensDidSleepNotification) { $0.ownerLeft(.displayAsleep) }
        observe(workspaceCenter, NSWorkspace.screensDidWakeNotification) { $0.ownerBack(.displayAsleep) }
        observe(workspaceCenter, NSWorkspace.sessionDidResignActiveNotification) { $0.ownerLeft(.sessionInactive) }
        observe(workspaceCenter, NSWorkspace.sessionDidBecomeActiveNotification) { $0.ownerBack(.sessionInactive) }
        observe(lockCenter, Self.screenLocked) { $0.ownerLeft(.screenLocked) }
        observe(lockCenter, Self.screenUnlocked) { $0.ownerBack(.screenLocked) }
        let wait = untilNextReading
        reader = Task { [weak self] in
            while !Task.isCancelled {
                await wait()
                guard let self, !Task.isCancelled else { return }
                self.readIdle()
            }
        }
    }

    static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    /// Stops what `start` began.
    func stop() {
        reader?.cancel()
        reader = nil
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor @Sendable (MacPresence) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                act(self)
            }
        }
        observers.append((center, token))
    }

    /// The seconds since the last input of any kind in this session
    /// (`kCGAnyInputEventType`, 7.4).
    static func systemIdleSeconds() -> TimeInterval {
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }
}
