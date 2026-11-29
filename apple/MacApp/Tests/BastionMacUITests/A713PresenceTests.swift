import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A713: the presence of the Mac (CONTRACTS-7.md 7.4, 8.1) and the texts
// of an update (2.2), through `AppModel` on a host in memory. Idle is read
// through the seams of `MacPresence`: no test waits real minutes, and none
// reads the real idle time of this Mac.

private func a713Presence(_ active: Bool, _ chatID: String = "") -> BNSetPresence {
    var presence = BNSetPresence()
    presence.active = active
    presence.chatID = chatID
    return presence
}

/// The seams of idle: the seconds since the last input, and the clock.
@MainActor
private final class A713Idle {
    var idle: TimeInterval = 0
    var clock: TimeInterval = 10_000

    init(_ presence: MacPresence) {
        presence.idleSeconds = { [unowned self] in self.idle }
        presence.uptime = { [unowned self] in self.clock }
    }

    /// `seconds` pass with no input, then one reading.
    func pass(_ seconds: TimeInterval, _ presence: MacPresence) {
        clock += seconds
        idle += seconds
        presence.readIdle()
    }

    /// The owner touches the Mac, and a few seconds later the reading.
    func input(_ presence: MacPresence) {
        clock += 5
        idle = 0.5
        presence.readIdle()
    }
}

@MainActor
private func untilPresences(_ bench: A713Bench, _ count: Int) async throws {
    try await a35Until("\(count) presences") { await bench.host.presences.count >= count }
    try await bench.settle()
}

/// A connection of version 2 becoming ready gets the presence of now; the
/// app becoming active, the chat in front, and the app resigning each send
/// one; a reconnect sends the presence again (the host forgot it).
@MainActor @Test func a713_presenceSent() async throws {
    let bench = try await A713Bench(chats: ["c-1", "c-2"])
    try await untilPresences(bench, 1)
    #expect(await bench.host.presences == [a713Presence(false)], "the app is not active in a test until told")

    bench.app.presence.appActiveChanged(true)
    try await untilPresences(bench, 2)
    try await a35Until("the workspace of the chats") { bench.app.chat.hostID(ofWorkspace: "w-1") != nil }
    bench.app.showChat("c-1", inWorkspace: "w-1")
    try await untilPresences(bench, 3)
    bench.app.showChat("c-2", inWorkspace: "w-1")
    try await untilPresences(bench, 4)
    // A render that changes nothing sends nothing.
    bench.app.toggleWorkspaceList()
    bench.app.toggleWorkspaceList()
    try await bench.settle()
    #expect(
        await bench.host.presences == [a713Presence(false), a713Presence(true), a713Presence(true, "c-1"), a713Presence(true, "c-2")])

    bench.app.presence.appActiveChanged(false)
    try await untilPresences(bench, 5)
    #expect(await bench.host.presences.last == a713Presence(false), "not active: no chat either")

    bench.app.presence.appActiveChanged(true)
    try await untilPresences(bench, 6)
    await bench.host.cutNewest()
    try await a35Until("a second connection") { await bench.host.dials == 2 }
    try await untilPresences(bench, 7)
    #expect(await Array(bench.host.presences.suffix(2)) == [a713Presence(true, "c-2"), a713Presence(true, "c-2")])

    // A change while the connection is down waits for it: the host then
    // gets the presence of that moment, once.
    await bench.host.holdHello()
    await bench.host.cutNewest()
    try await a35Until("a third dial") { await bench.host.dials == 3 }
    try await a35Until("the app knows the host is not ready") { bench.app.tabInputs().first?.connection != .ready }
    bench.app.presence.appActiveChanged(false)
    try await bench.host.releaseHello()
    try await untilPresences(bench, 8)
    #expect(await bench.host.presences.count == 8)
    #expect(await bench.host.presences.last == a713Presence(false))
    await bench.stop()
}

/// No input for `Limits.presenceIdle`: "not active". The next input that a
/// reading sees: active again, while the app is active. A lock, a sleep of
/// the display or a resigned session: "not active" at once, until an input.
@MainActor @Test func a713_idleSendsInactive() async throws {
    let bench = try await A713Bench(chats: ["c-1"])
    let presence = bench.app.presence
    // The app's own reading asks for every kind of input (7.4); the test
    // only checks that the kind exists, and never reads it.
    #expect(CGEventType(rawValue: ~0) != nil)
    let idle = A713Idle(presence)
    presence.appActiveChanged(true)
    try await a35Until("the workspace of the chats") { bench.app.chat.hostID(ofWorkspace: "w-1") != nil }
    bench.app.showChat("c-1", inWorkspace: "w-1")
    try await a35Until("active with the chat") { await bench.host.presences.last == a713Presence(true, "c-1") }
    var count = await bench.host.presences.count

    // Readings every quarter of the idle time: active up to the limit.
    for _ in 0..<3 { idle.pass(Limits.presenceIdle / 4, presence) }
    idle.pass(Limits.presenceIdle / 4 - 1, presence)
    try await bench.settle()
    #expect(await bench.host.presences.count == count, "\(Limits.presenceIdle - 1) seconds idle is still active")
    idle.pass(1, presence)
    try await untilPresences(bench, count + 1)
    #expect(await bench.host.presences.last == a713Presence(false))
    idle.pass(Limits.presenceIdle, presence)
    try await bench.settle()
    #expect(await bench.host.presences.count == count + 1, "still away: nothing more")

    idle.input(presence)
    try await untilPresences(bench, count + 2)
    #expect(await bench.host.presences.last == a713Presence(true, "c-1"))

    // The screen locks: not active, also with no time idle yet. An input at
    // the lock screen does not count; after the unlock, the next one does.
    count = await bench.host.presences.count
    presence.ownerLeft(.screenLocked)
    try await untilPresences(bench, count + 1)
    #expect(await bench.host.presences.last == a713Presence(false))
    idle.pass(5, presence)
    idle.input(presence)
    presence.ownerBack(.screenLocked)
    idle.pass(5, presence)
    try await bench.settle()
    #expect(await bench.host.presences.count == count + 1, "no input after the unlock yet")
    idle.input(presence)
    try await untilPresences(bench, count + 2)
    #expect(await bench.host.presences.last == a713Presence(true, "c-1"))

    // An input while another app is active: still not active.
    presence.appActiveChanged(false)
    try await untilPresences(bench, count + 3)
    idle.pass(Limits.presenceIdle, presence)
    idle.input(presence)
    try await bench.settle()
    #expect(await bench.host.presences.count == count + 3)
    #expect(await bench.host.presences.last == a713Presence(false))
    await bench.stop()
}

/// A connection of version 1 gets no `set_presence`, whatever happens (2.4).
@MainActor @Test func a713_noPresenceOnV1() async throws {
    let bench = try await A713Bench(version: 1, chats: ["c-1"])
    let presence = bench.app.presence
    let idle = A713Idle(presence)
    try await a35Until("the workspace of the chats") { bench.app.chat.hostID(ofWorkspace: "w-1") != nil }
    presence.appActiveChanged(true)
    bench.app.showChat("c-1", inWorkspace: "w-1")
    idle.pass(Limits.presenceIdle, presence)
    idle.input(presence)
    presence.ownerLeft(.screenLocked)
    presence.appActiveChanged(false)
    await bench.host.cutNewest()
    try await a35Until("a second connection") { await bench.host.dials == 2 }
    try await a35Until("the workspace again") { bench.app.chat.hostID(ofWorkspace: "w-1") != nil }
    presence.appActiveChanged(true)
    try await bench.settle()
    #expect(await bench.host.presences.isEmpty)
    #expect(await bench.host.commands.allSatisfy { if case .setPresence? = $0.body { false } else { true } })
    await bench.stop()
}

/// The two clocks of a reading are read apart: with no input, the time of
/// the last input that they give moves by a little in either direction, and
/// the first reading of a process is slow. That is no input: the Mac stays
/// "not active" until a real one.
@MainActor @Test func a713_idleJitterIsNoInput() async throws {
    let bench = try await A713Bench(chats: ["c-1"])
    let presence = bench.app.presence
    let clocks = A713JitterClocks()
    presence.idleSeconds = { clocks.readIdle() }
    presence.uptime = { clocks.readUptime() }
    try await untilPresences(bench, 1)
    presence.appActiveChanged(true)
    try await untilPresences(bench, 2)
    clocks.clock += Limits.presenceIdle
    presence.readIdle()
    try await untilPresences(bench, 3)
    #expect(await bench.host.presences.last == a713Presence(false))
    for _ in 0..<40 {
        clocks.clock += Limits.presenceIdle / 4
        presence.readIdle()
    }
    try await bench.settle()
    #expect(await bench.host.presences.count == 3, "no reading without input made the Mac active again")
    // A real input.
    clocks.lastInput = clocks.clock
    clocks.clock += 5
    presence.readIdle()
    try await untilPresences(bench, 4)
    #expect(await bench.host.presences.last == a713Presence(true))
    await bench.stop()
}

/// Two clocks that a reading reads apart. Each is off by up to 1 ms, in
/// both directions; the first idle reading is 40 ms off, as the first CG
/// call of a process is.
@MainActor
private final class A713JitterClocks {
    var clock: TimeInterval = 50_000
    var lastInput: TimeInterval = 50_000
    private let jitter: [TimeInterval] = [-0.04, -0.001, 0.001, 0.0008, -0.0009, 0.0002, -0.0004, 0.001, -0.001, 0.0006]
    private var reads = 0

    func readIdle() -> TimeInterval {
        reads += 1
        return clock - lastInput - jitter[(reads - 1) % jitter.count]
    }

    func readUptime() -> TimeInterval {
        clock + jitter[(reads * 3 + 1) % jitter.count]
    }
}

/// The timer of the readings, for a test: each `fire` is one reading.
@MainActor
private final class A713Ticks {
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var waits = 0

    func wait() async {
        waits += 1
        await withCheckedContinuation { waiter = $0 }
    }

    /// One reading, done when the reader waits again.
    func fire() async throws {
        let before = waits
        waiter?.resume()
        waiter = nil
        try await a35Until("the reader waits again") { self.waits > before }
    }
}

/// `start` follows the app, the Mac, the display, the session and the lock
/// through the centers it is given, and reads the idle time at each tick.
/// A lock, a sleep or another session holds the absence until its own end,
/// then the next input ends it. Before the Mac sleeps, "not active" goes out.
@MainActor @Test func a713_presenceWiring() async throws {
    let bench = try await A713Bench(chats: ["c-1"])
    let presence = bench.app.presence
    let (app, workspace, lock) = (NotificationCenter(), NotificationCenter(), NotificationCenter())
    let ticks = A713Ticks()
    presence.appCenter = app
    presence.workspaceCenter = workspace
    presence.lockCenter = lock
    presence.isAppActive = { true }
    presence.untilNextReading = { await ticks.wait() }
    let idle = A713Idle(presence)
    try await untilPresences(bench, 1)
    presence.start()
    try await untilPresences(bench, 2)
    #expect(await bench.host.presences.last == a713Presence(true), "the app was active at the start")
    try await a35Until("the reader waits") { ticks.waits == 1 }

    app.post(name: NSApplication.didResignActiveNotification, object: nil)
    try await untilPresences(bench, 3)
    #expect(await bench.host.presences.last == a713Presence(false))
    app.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    try await untilPresences(bench, 4)
    #expect(await bench.host.presences.last == a713Presence(true))

    // Each hold, with its own end: an input during it, then its end, then a
    // reading with no input: still away. The next input: active.
    let holds: [(NotificationCenter, Notification.Name, Notification.Name)] = [
        (workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
        (workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
        (workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
        (lock, MacPresence.screenLocked, MacPresence.screenUnlocked),
    ]
    for (center, left, back) in holds {
        let count = await bench.host.presences.count
        center.post(name: left, object: nil)
        try await untilPresences(bench, count + 1)
        #expect(await bench.host.presences.last == a713Presence(false), "\(left.rawValue): not active at once")
        idle.clock += 10
        idle.idle = 0.5
        try await ticks.fire()
        center.post(name: back, object: nil)
        idle.clock += 3
        idle.idle += 3
        try await ticks.fire()
        try await bench.settle()
        #expect(await bench.host.presences.count == count + 1, "\(left.rawValue): no input after \(back.rawValue) yet")
        idle.clock += 5
        idle.idle = 0.5
        try await ticks.fire()
        try await untilPresences(bench, count + 2)
        #expect(await bench.host.presences.last == a713Presence(true), "\(back.rawValue), then an input")
    }

    // No input for the idle time, read at the ticks.
    let count = await bench.host.presences.count
    for _ in 0..<4 {
        idle.clock += Limits.presenceIdle / 4
        idle.idle += Limits.presenceIdle / 4
        try await ticks.fire()
    }
    try await untilPresences(bench, count + 1)
    #expect(await bench.host.presences.last == a713Presence(false))

    // After `stop`, nothing is heard.
    presence.stop()
    app.post(name: NSApplication.didResignActiveNotification, object: nil)
    app.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    try await bench.settle()
    #expect(await bench.host.presences.count == count + 1)
    await bench.stop()
}
