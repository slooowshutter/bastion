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

/// What a browser does with the redirect: a GET of `/callback` on the catcher. Nil: no answer (the port is closed).
private func follow(_ port: UInt16, code: String, state: String) async -> Int? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/callback?code=\(code)&state=\(state)") else { return nil }
    let answer = try? await URLSession.shared.data(from: url)
    return (answer?.1 as? HTTPURLResponse)?.statusCode
}

/// A connection to the catcher that sends nothing: whether the catcher closed it within `seconds`.
private final class A971Silent: @unchecked Sendable {
    let queue = DispatchQueue(label: "a971.silent")
    let connection: NWConnection
    private var closed = false

    init?(_ port: UInt16) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        connection = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.read()
            // On `queue`, as every callback of the connection.
            case .failed, .waiting, .cancelled: self?.closed = true
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, complete, error in
            if complete || error != nil {
                self?.closed = true
            } else {
                self?.read()
            }
        }
    }

    /// True as soon as the other side closed it, false when `seconds` pass first.
    func isClosed(within seconds: Double) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if queue.sync(execute: { closed }) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return queue.sync { closed }
    }

    func cancel() { connection.cancel() }
}

@Test func a971_aLateTurnBeforeThePageOpensDoesNotUseUpTheWait() async throws {
    let catcher = OAuthCatcher(wait: 1.0)
    let port = try await catcher.start()
    // The app's turn to open the page comes late, though within the wait.
    try await Task.sleep(for: .seconds(0.6))
    // The page opens and the flow waits; the owner logs in 0.6 s later: past the wait from the bind, within the
    // wait from the page.
    let browser = Task {
        try? await Task.sleep(for: .seconds(0.6))
        return await follow(port, code: "code-1", state: "st-1")
    }
    let redirect = try await catcher.redirect(forState: "st-1")
    #expect(redirect == OAuthRedirect(code: "code-1", state: "st-1", error: ""))
    #expect(await browser.value == 200)
    catcher.stop()
}

@Test func a971_theWaitFromThePageEndsWhenNoRedirectComes() async throws {
    let catcher = OAuthCatcher(wait: 0.5)
    let port = try await catcher.start()
    try await Task.sleep(for: .seconds(0.2))
    // Counted from here: no redirect, so it ends after its wait, and the listener is closed.
    let started = ContinuousClock.now
    await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "s") }
    let waited = ContinuousClock.now - started
    #expect(waited >= .milliseconds(450) && waited < .seconds(5), "\(waited)")
    #expect(await follow(port, code: "x", state: "s") == nil, "the listener is closed")
    catcher.stop()
}

@Test func a971b_aReadyCatcherThatNoRedirectWaitsOnClosesAfterItsWait() async throws {
    // The flow stops before it asks for the redirect (its host never answers `begin_mcp_login`), and nobody stops
    // the catcher: the port closes by itself.
    let catcher = OAuthCatcher(wait: 0.3)
    let port = try await catcher.start()
    let early = try #require(A971Silent(port))
    #expect(await early.isClosed(within: 0.1) == false, "open while the wait runs")
    #expect(await early.isClosed(within: 3), "its connection closed with the catcher")
    #expect(await follow(port, code: "x", state: "s") == nil, "closed after the wait")
    let late = try #require(A971Silent(port))
    #expect(await late.isClosed(within: 2), "a new connection is refused")
    early.cancel()
    late.cancel()
    await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "s") }
    catcher.stop()
}

@Test func a971b_aListenerThatIsNeverReadyEndsAfterTheWaitFromStart() async throws {
    let catcher = OAuthCatcher(wait: 0.3, idle: 5) { _, _ in }
    let started = ContinuousClock.now
    await #expect(throws: OAuthCatcherError.expired) { _ = try await catcher.start() }
    let waited = ContinuousClock.now - started
    #expect(waited >= .milliseconds(250) && waited < .seconds(5), "\(waited)")
    catcher.stop()
}

@Test func a971b_aSilentConnectionIsClosedAndOnlyAFewAreHeld() async throws {
    // A connection that sends nothing is closed after the idle time.
    let quick = OAuthCatcher(wait: 30, idle: 0.3) { $0.start(queue: $1) }
    let quickPort = try await quick.start()
    let silent = try #require(A971Silent(quickPort))
    #expect(await silent.isClosed(within: 3), "closed for its silence")
    silent.cancel()
    quick.stop()

    // At most a few at once: the next one is closed at once; the ones held stay while they may.
    let catcher = OAuthCatcher(wait: 30, idle: 30) { $0.start(queue: $1) }
    let port = try await catcher.start()
    var held: [A971Silent] = []
    for _ in 0..<8 { held.append(try #require(A971Silent(port))) }
    try await Task.sleep(for: .milliseconds(300))
    let extra = try #require(A971Silent(port))
    #expect(await extra.isClosed(within: 3), "the ninth is closed")
    for connection in held { #expect(await connection.isClosed(within: 0.05) == false) }
    // The browser's redirect still gets through once a place is free.
    held.removeFirst().cancel()
    let waiting = Task { try await catcher.redirect(forState: "st") }
    var answered: Int?
    for _ in 0..<50 where answered != 200 {
        answered = await follow(port, code: "c", state: "st")
        if answered != 200 { try await Task.sleep(for: .milliseconds(50)) }
    }
    #expect(answered == 200)
    #expect(try await waiting.value.code == "c")
    for connection in held + [extra] { connection.cancel() }
    catcher.stop()
}
