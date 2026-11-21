import Foundation
import Network
import Testing

@testable import PitwallKit

// Card A971. The catcher's wait counts from the moment the flow waits for
// the redirect, not from the moment the listener binds. Between the two the
// app opens the login page on the main actor (`McpLoginFlow.run`), and under
// a whole test suite that turn of the main actor can come minutes late: the
// redirect cannot come before the page is opened, so a wait counted from the
// bind ran out with no fault of the login (a408_loginFlowSendsFinish, train 6).
// Card A971b: the port is still never open more than twice the wait: a
// catcher that no `redirect` waits on by then closes, and a process of the
// Mac that connects holds a place for a few seconds at most, among a few.
// Card A971c: one listener per catcher, none left when it is dropped, and a
// browser always gets a place (`Limits.oauthCatcherConnectionsMax`).

/// What a browser does with the redirect: a GET of `/callback` on the catcher. Nil: no answer (the port is closed).
private func follow(_ port: UInt16, code: String, state: String) async -> Int? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/callback?code=\(code)&state=\(state)") else { return nil }
    let answer = try? await URLSession.shared.data(from: url)
    return (answer?.1 as? HTTPURLResponse)?.statusCode
}

/// A connection to the catcher: what it sends, what it got back, and whether the catcher closed it.
private final class A971Client: @unchecked Sendable {
    let queue = DispatchQueue(label: "a971.client")
    let connection: NWConnection
    // Each read and written on `queue`, as every callback of the connection.
    private var closed = false
    private var reply = Data()

    /// Opens it; `request`, when given, is sent once it is ready.
    init?(_ port: UInt16, request: String? = nil) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        connection = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let request { self?.send(request) }
                self?.read()
            case .failed, .waiting, .cancelled: self?.closed = true
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ text: String) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            if let data { self?.reply.append(data) }
            if complete || error != nil {
                self?.closed = true
            } else {
                self?.read()
            }
        }
    }

    var isClosedNow: Bool { queue.sync { closed } }

    /// The status of the catcher's answer; nil while it gave none.
    var status: Int? {
        let text = queue.sync { String(decoding: reply, as: UTF8.self) }
        guard let line = text.split(separator: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        return parts.count >= 2 ? Int(parts[1]) : nil
    }

    /// True as soon as the other side closed it, false when `seconds` pass first.
    func isClosed(within seconds: Double) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if isClosedNow { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return isClosedNow
    }

    func cancel() { connection.cancel() }
}

/// Polls `condition` until it holds or `seconds` pass.
private func a971Until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@Test func a971_aLateTurnBeforeThePageOpensDoesNotUseUpTheWait() async throws {
    // Card A971d: lengths with room for the load of the whole target, run in parallel. The page opens 2 s after the
    // bind (4 s before the wait from the bind ends), the owner logs in 4.5 s after the page (1.5 s before the wait
    // from the page ends): 6.5 s after the bind, past its wait.
    let catcher = OAuthCatcher(wait: 6)
    let port = try await catcher.start()
    // The app's turn to open the page comes late, though within the wait.
    try await Task.sleep(for: .seconds(2))
    // The page opens and the flow waits; the owner logs in later: past the wait from the bind, within the wait
    // from the page.
    let browser = Task {
        try? await Task.sleep(for: .seconds(4.5))
        return await follow(port, code: "code-1", state: "st-1")
    }
    let redirect = try await catcher.redirect(forState: "st-1")
    #expect(redirect == OAuthRedirect(code: "code-1", state: "st-1", error: ""))
    #expect(await browser.value == 200)
    catcher.stop()
}

@Test func a971_theWaitFromThePageEndsWhenNoRedirectComes() async throws {
    // Card A971d: the page opens 0.5 s after the bind, well within its wait of 3 s even under load.
    let catcher = OAuthCatcher(wait: 3)
    let port = try await catcher.start()
    try await Task.sleep(for: .seconds(0.5))
    // Counted from here: no redirect, so it ends after its wait, and the listener is closed.
    let started = ContinuousClock.now
    await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "s") }
    let waited = ContinuousClock.now - started
    #expect(waited >= .milliseconds(2_950) && waited < .seconds(15), "\(waited)")
    #expect(await follow(port, code: "x", state: "s") == nil, "the listener is closed")
    catcher.stop()
}

@Test func a971b_aReadyCatcherThatNoRedirectWaitsOnClosesAfterItsWait() async throws {
    // The flow stops before it asks for the redirect (its host never answers `begin_mcp_login`), and nobody stops
    // the catcher: the port closes by itself.
    // Card A971d: a wait of 3 s, so that "open while it runs" cannot race the load of the whole target (with
    // 0.3 s, more than the wait passed between `start` and the check in train 8c's gate).
    let catcher = OAuthCatcher(wait: 3)
    let port = try await catcher.start()
    let early = try #require(A971Client(port))
    #expect(await early.isClosed(within: 0.1) == false, "open while the wait runs")
    #expect(await early.isClosed(within: 15), "its connection closed with the catcher")
    #expect(await follow(port, code: "x", state: "s") == nil, "closed after the wait")
    let late = try #require(A971Client(port))
    #expect(await late.isClosed(within: 5), "a new connection is refused")
    early.cancel()
    late.cancel()
    await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "s") }
    catcher.stop()
}

@Test func a971b_aListenerThatIsNeverReadyEndsAfterTheWaitFromStart() async throws {
    let catcher = OAuthCatcher(wait: 0.3, idle: Limits.oauthCatcherIdle) { _, _ in }
    let started = ContinuousClock.now
    await #expect(throws: OAuthCatcherError.expired) { _ = try await catcher.start() }
    let waited = ContinuousClock.now - started
    #expect(waited >= .milliseconds(250) && waited < .seconds(15), "\(waited)")
    catcher.stop()
}

@Test func a971b_aSilentConnectionIsClosedAfterTheIdleTimeFromItsOpening() async throws {
    // A connection that sends nothing is closed after the idle time.
    let catcher = OAuthCatcher(wait: 60, idle: 0.3) { $0.start(queue: $1) }
    let port = try await catcher.start()
    let silent = try #require(A971Client(port))
    #expect(await silent.isClosed(within: 15), "closed for its silence")
    silent.cancel()

    // Card A971c. Counted from its opening, not from its last byte: one that drips a byte at a time, never ending
    // its head, is closed all the same. Card A971d: the drip lasts 10 s at least (200 bytes, one each 50 ms, longer
    // under load), so a close before 10 s is a close while it drips, however loaded the run.
    let opened = ContinuousClock.now
    let drip = try #require(A971Client(port, request: "G"))
    let dripping = Task {
        for byte in ("ET /callback?code=c&state=" + String(repeating: "s", count: 174)).map(String.init) where !drip.isClosedNow {
            try? await Task.sleep(for: .milliseconds(50))
            drip.send(byte)
        }
    }
    #expect(await drip.isClosed(within: 9), "closed while it drips")
    #expect(ContinuousClock.now - opened < .seconds(10))
    #expect(drip.status == nil, "with no answer")
    dripping.cancel()
    drip.cancel()
    catcher.stop()
}

@Test func a971c_whenEveryPlaceIsHeldTheOldestSilentOneMakesRoom() async throws {
    let max = Limits.oauthCatcherConnectionsMax
    let catcher = OAuthCatcher(wait: 30, idle: 30) { $0.start(queue: $1) }
    let port = try await catcher.start()
    // One more silent connection than the places: exactly one of them is closed.
    var silent: [A971Client] = []
    for _ in 0...max { silent.append(try #require(A971Client(port))) }
    #expect(await a971Until(15) { silent.filter(\.isClosedNow).count >= 1 })
    #expect(silent.filter(\.isClosedNow).count == 1, "exactly one of \(max + 1) closed")
    // The browser's redirect gets in though every place is held: the oldest silent one makes room again.
    let waiting = Task { try await catcher.redirect(forState: "st") }
    #expect(await follow(port, code: "c", state: "st") == 200)
    #expect(try await waiting.value.code == "c")
    #expect(await a971Until(15) { silent.filter(\.isClosedNow).count >= 2 }, "a second silent one made room")
    for connection in silent { connection.cancel() }
    catcher.stop()
}

@Test func a971c_atMostAFewEarlyCallbacksWaitForTheState() async throws {
    let max = Limits.oauthCatcherConnectionsMax
    let catcher = OAuthCatcher(wait: 30, idle: 30) { $0.start(queue: $1) }
    let port = try await catcher.start()
    // Before the flow knows its state, one more whole callback than the places: they wait with no answer, all but
    // one, which is closed with none.
    var early: [A971Client] = []
    for _ in 0...max {
        early.append(try #require(A971Client(port, request: "GET /callback?code=x&state=other HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")))
    }
    #expect(await a971Until(15) { early.filter(\.isClosedNow).count >= 1 })
    #expect(early.filter(\.isClosedNow).count == 1 && early.allSatisfy { $0.status == nil })
    // The state is known: each one that waited is answered (another state: 400); the one closed got nothing.
    let waiting = Task { try await catcher.redirect(forState: "st") }
    #expect(await a971Until(15) { early.filter { $0.status == 400 }.count == max })
    #expect(early.filter { $0.status == nil }.count == 1)
    #expect(await follow(port, code: "c", state: "st") == 200)
    #expect(try await waiting.value.code == "c")
    for connection in early { connection.cancel() }
    catcher.stop()
}

@Test func a971c_oneListenerPerCatcherAndNoneLeftWhenItIsDropped() async throws {
    // Stopped, then started: no port is opened.
    let stopped = OAuthCatcher(wait: 30)
    stopped.stop()
    await #expect(throws: OAuthCatcherError.stopped) { _ = try await stopped.start() }
    #expect(!stopped.isOpen)

    // Started twice: the second is refused, the first still works.
    let twice = OAuthCatcher(wait: 30)
    let port = try await twice.start()
    #expect(twice.isOpen)
    await #expect(throws: OAuthCatcherError.stopped) { _ = try await twice.start() }
    let waiting = Task { try await twice.redirect(forState: "st") }
    #expect(await follow(port, code: "c", state: "st") == 200)
    #expect(try await waiting.value.code == "c")
    #expect(!twice.isOpen, "closed once its redirect came")
    twice.stop()

    // Dropped with no stop: its port closes at once, not after its wait.
    var dropped: OAuthCatcher? = OAuthCatcher(wait: 30)
    let droppedPort = try await #require(dropped).start()
    let held = try #require(A971Client(droppedPort))
    #expect(await held.isClosed(within: 0.2) == false, "open while it is kept")
    dropped = nil
    #expect(await held.isClosed(within: 15), "closed when it is dropped")
    #expect(await follow(droppedPort, code: "c", state: "st") == nil)
    held.cancel()
}
