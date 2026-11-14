import Foundation
import Network
import Testing

@testable import PitwallKit

// Extra tests of card A404. They cover what A404CatcherTests.swift leaves
// open: `redirect` before `start` and after `stop`, one percent-decode only,
// a redirect with no `code` or `error`, and a few host cases of `mayOpen`.

private func a404extraExchange(_ host: String, _ port: UInt16, _ bytes: Data, seconds: Double = 5) async -> (reply: Data, closed: Bool)? {
    guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
    let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
    let box = A404ExtraBox()
    return await withCheckedContinuation { (waiter: CheckedContinuation<(reply: Data, closed: Bool)?, Never>) in
        box.waiter = waiter
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: bytes, completion: .contentProcessed { _ in })
                a404extraRead(connection, box)
            case .failed:
                box.finish(nil)
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: box.queue)
        box.queue.asyncAfter(deadline: .now() + seconds) {
            box.finish((box.data, false))
            connection.cancel()
        }
    }
}

private func a404extraRead(_ connection: NWConnection, _ box: A404ExtraBox) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
        if let data { box.data.append(data) }
        if complete || error != nil {
            box.finish((box.data, true))
            connection.cancel()
        } else {
            a404extraRead(connection, box)
        }
    }
}

private final class A404ExtraBox: @unchecked Sendable {
    let queue = DispatchQueue(label: "a404.extra")
    var data = Data()
    var waiter: CheckedContinuation<(reply: Data, closed: Bool)?, Never>?

    func finish(_ value: (reply: Data, closed: Bool)?) {
        waiter?.resume(returning: value)
        waiter = nil
    }
}

private func a404extraCallback(_ port: UInt16, _ query: String) async -> Bool {
    let request = "GET /callback?\(query) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
    guard let result = await a404extraExchange("127.0.0.1", port, Data(request.utf8)) else { return false }
    return String(decoding: result.reply, as: UTF8.self).hasPrefix("HTTP/1.1 200")
}

@Test func a404_redirectBeforeStartIsStopped() async {
    let catcher = OAuthCatcher(wait: 10)
    await #expect(throws: OAuthCatcherError.stopped) { try await catcher.redirect(forState: "s") }
}

@Test func a404_stopStopsAWaitingRedirect() async throws {
    let catcher = OAuthCatcher(wait: 10)
    _ = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s") }
    try await Task.sleep(for: .milliseconds(50))
    catcher.stop()
    await #expect(throws: OAuthCatcherError.stopped) { try await waiting.value }
    // A second stop does nothing.
    catcher.stop()
}

@Test func a404_valuesDecodedOnceAndMissingAreEmpty() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s") }
    // %2520 is %20 after one decode; it is not a second-decoded space.
    _ = await a404extraCallback(port, "code=a%2520b&state=s")
    let redirect = try await waiting.value
    #expect(redirect == OAuthRedirect(code: "a%20b", state: "s", error: ""))
    catcher.stop()
}

@Test func a404_missingCodeAndErrorAreEmpty() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s") }
    _ = await a404extraCallback(port, "state=s")
    let redirect = try await waiting.value
    #expect(redirect == OAuthRedirect(code: "", state: "s", error: ""))
    catcher.stop()
}

@Test func a404_mayOpenMoreHostCases() throws {
    func url(_ text: String) throws -> URL { try #require(URL(string: text)) }
    let remote = try url("https://mcp.notion.com/mcp")
    // https needs no server rule and no path.
    #expect(OAuthCatcher.mayOpen(try url("https://login.example.com"), serverURL: remote))
    // A loopback http server with a loopback http host, with no port.
    #expect(OAuthCatcher.mayOpen(try url("http://localhost/a"), serverURL: try url("http://localhost:9/mcp")))
    // A server URL that itself carries a user part is not a loopback rule.
    #expect(!OAuthCatcher.mayOpen(try url("http://127.0.0.1/a"), serverURL: try url("http://user:pass@127.0.0.1/mcp")))
    // A loopback http URL for a remote server is refused.
    #expect(!OAuthCatcher.mayOpen(try url("http://[::1]:9/a"), serverURL: remote))
}
