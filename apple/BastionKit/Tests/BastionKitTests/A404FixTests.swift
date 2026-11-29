import Foundation
import Network
import Testing

@testable import BastionKit

// Tests of card F1A for the catcher (review p4-code-check-1, findings 2, 13
// and 14): a callback before the state is known, a second `redirect`, and no
// address reuse on the port.

private final class A404FixBox: @unchecked Sendable {
    let queue = DispatchQueue(label: "a404.fix")
    let lock = NSLock()
    var data = Data()
    var waiter: CheckedContinuation<String, Never>?

    func finish() {
        lock.lock()
        let waiter = self.waiter
        self.waiter = nil
        let text = String(decoding: data, as: UTF8.self)
        lock.unlock()
        waiter?.resume(returning: text)
    }
}

/// Sends one GET to the catcher and returns the reply ("" when none).
private func a404fixGet(_ port: UInt16, _ target: String, seconds: Double = 5) async -> String {
    guard let nwPort = NWEndpoint.Port(rawValue: port) else { return "" }
    let connection = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
    let box = A404FixBox()
    let request = "GET \(target) HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"
    return await withCheckedContinuation { waiter in
        box.waiter = waiter
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
                a404fixRead(connection, box)
            case .failed:
                box.finish()
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: box.queue)
        box.queue.asyncAfter(deadline: .now() + seconds) {
            box.finish()
            connection.cancel()
        }
    }
}

private func a404fixRead(_ connection: NWConnection, _ box: A404FixBox) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
        box.lock.lock()
        if let data { box.data.append(data) }
        box.lock.unlock()
        if complete || error != nil {
            box.finish()
            connection.cancel()
        } else {
            a404fixRead(connection, box)
        }
    }
}

/// The outcome of a task, readable without awaiting it (a hung task must
/// fail the test, not hang it).
private final class A404FixOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<OAuthRedirect, Error>?

    func set(_ result: Result<OAuthRedirect, Error>) {
        lock.lock()
        value = result
        lock.unlock()
    }

    private func read() -> Result<OAuthRedirect, Error>? {
        lock.withLock { value }
    }

    func get(within seconds: Double) async -> Result<OAuthRedirect, Error>? {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if let current = read() { return current }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }
}

@Test func a404_redirectBeforeTheStateIsKnownIsNotAccepted() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    // The callback comes while the app still waits for `begin_mcp_login`.
    let early = Task { await a404fixGet(port, "/callback?code=evil&state=not-the-flow") }
    try await Task.sleep(for: .milliseconds(200))
    let waiting = Task { try await catcher.redirect(forState: "the-real-state") }
    #expect(await early.value.hasPrefix("HTTP/1.1 400"))
    // The catcher is still open, and takes the redirect of the flow.
    #expect(await a404fixGet(port, "/callback?code=good&state=the-real-state").hasPrefix("HTTP/1.1 200"))
    #expect(try await waiting.value == OAuthRedirect(code: "good", state: "the-real-state", error: ""))
    catcher.stop()
}

@Test func a404_earlyRedirectOfTheFlowIsKept() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let early = Task { await a404fixGet(port, "/callback?code=c&state=s") }
    try await Task.sleep(for: .milliseconds(200))
    let redirect = try await catcher.redirect(forState: "s")
    #expect(redirect.code == "c")
    #expect(await early.value.hasPrefix("HTTP/1.1 200"))
    catcher.stop()
}

@Test func a404_secondRedirectIsRefusedAndTheFirstStillWaits() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let first = A404FixOutcome()
    Task {
        do { first.set(.success(try await catcher.redirect(forState: "s"))) } catch { first.set(.failure(error)) }
    }
    try await Task.sleep(for: .milliseconds(100))
    await #expect(throws: OAuthCatcherError.stopped) { try await catcher.redirect(forState: "s") }
    #expect(await a404fixGet(port, "/callback?code=c&state=s").hasPrefix("HTTP/1.1 200"))
    let outcome = await first.get(within: 3)
    #expect((try? outcome?.get())?.code == "c", "the first redirect never returned")
    catcher.stop()
}

@Test func a404_noOtherListenerOnThePort() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    defer { catcher.stop() }
    // A socket with both reuse options binds beside a listener that allows
    // reuse; it must not bind beside the catcher.
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    #expect(fd >= 0)
    defer { close(fd) }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    #expect(bound != 0, "another socket could bind the port of the catcher")
}

