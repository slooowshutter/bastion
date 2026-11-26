import Foundation
import Network
import Testing

@testable import PitwallKit

// Card A1801 (CONTRACTS-18.md 3.2 and 6.1): the catcher of a sign-in to X,
// on the fixed port `X_LOGIN_PORT` and the path `/x/callback`, with the
// page X's redirect gets; and the MCP login's catcher as it was, on a port
// the system chooses and `/callback`. The tests that take the fixed port run
// one after the other.

/// One request to `127.0.0.1:port`, and what came back until the catcher closed the connection.
private func a1801Get(_ port: UInt16, _ target: String, seconds: Double = 5) async -> String {
    guard let nwPort = NWEndpoint.Port(rawValue: port) else { return "" }
    let connection = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
    let box = A1801Reply()
    return await withCheckedContinuation { (waiter: CheckedContinuation<String, Never>) in
        box.waiter = waiter
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                let request = "GET \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
                a1801Read(connection, box)
            case .failed, .waiting:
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

private func a1801Read(_ connection: NWConnection, _ box: A1801Reply) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
        if let data { box.data.append(data) }
        if complete || error != nil {
            box.finish()
            connection.cancel()
        } else {
            a1801Read(connection, box)
        }
    }
}

/// The bytes of one reply, touched only on its queue.
private final class A1801Reply: @unchecked Sendable {
    let queue = DispatchQueue(label: "a1801.reply")
    var data = Data()
    var waiter: CheckedContinuation<String, Never>?

    func finish() {
        waiter?.resume(returning: String(decoding: data, as: UTF8.self))
        waiter = nil
    }
}

private func a1801Status(_ reply: String) -> Int? {
    guard let line = reply.split(separator: "\r\n").first else { return nil }
    let parts = line.split(separator: " ")
    return parts.count >= 2 ? Int(parts[1]) : nil
}

/// The page of the Mac app after X's redirect (VaultX.browserText of MacApp).
private let a1801Page: @Sendable (OAuthRedirect) -> String = { redirect in
    redirect.error.isEmpty ? "Signed in to X. You can close this tab." : "X said: \(redirect.error). You can close this tab."
}

/// A catcher of X on its fixed port, once the port is free: a catcher that a test before stopped lets it go a few
/// milliseconds later (its listener closes on its own queue), and a run of these tests in another process (a gate of
/// another workspace) may hold it for a moment.
private func a1801Listen(wait: TimeInterval = 60) async throws -> OAuthCatcher {
    let start = ContinuousClock.now
    while true {
        let catcher = OAuthCatcher(wait: wait)
        do {
            #expect(try await catcher.start(port: Limits.xLoginPort, path: "/x/callback", page: a1801Page) == Limits.xLoginPort)
            return catcher
        } catch OAuthCatcherError.busy where ContinuousClock.now - start < .seconds(60) {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

@Suite(.serialized)
struct A1801FixedPortTests {
    @Test func a1801_theCatcherOfXListensOnItsFixedPortAndPathAndAnswersWithItsPage() async throws {
        let catcher = try await a1801Listen()
        defer { catcher.stop() }
        let port = Limits.xLoginPort
        #expect(port == 47_615)
        let waiting = Task { try await catcher.redirect(forState: "st-x") }
        // Another path is not the sign-in's: the MCP login's own path among them.
        #expect(a1801Status(await a1801Get(port, "/callback?code=c&state=st-x")) == 404)
        #expect(a1801Status(await a1801Get(port, "/x/callback/more?code=c&state=st-x")) == 404)
        #expect(a1801Status(await a1801Get(port, "/x?code=c&state=st-x")) == 404)
        // A state that is not the flow's: refused, and the catcher waits on.
        #expect(a1801Status(await a1801Get(port, "/x/callback?code=c&state=forged")) == 400)
        #expect(a1801Status(await a1801Get(port, "/x/callback?code=c")) == 400)
        #expect(catcher.isOpen)
        let reply = await a1801Get(port, "/x/callback?code=c%2D9&state=st-x")
        #expect(a1801Status(reply) == 200)
        #expect(reply.contains("<p>Signed in to X. You can close this tab.</p>"))
        #expect(try await waiting.value == OAuthRedirect(code: "c-9", state: "st-x", error: ""))
        // Closed at the end: the port is free again.
        #expect(!catcher.isOpen)
        let again = try await a1801Listen()
        again.stop()
    }

    @Test func a1801_aCatcherSaysWhenItsPortIsFreeAgain() async throws {
        // Never started: nothing to wait for.
        await OAuthCatcher(wait: 60).released()
        // Stopped while it listens: once `released` returns, another catcher takes the same port at the first try (a
        // port of the system's choice, made fixed here: no other test asks for it by its number).
        let probe = OAuthCatcher(wait: 60)
        let port = try await probe.start()
        probe.stop()
        await probe.released()
        for _ in 1...6 {
            let catcher = OAuthCatcher(wait: 60)
            #expect(try await catcher.start(port: port, path: "/x/callback", page: a1801Page) == port)
            catcher.stop()
            await catcher.released()
        }
        // Closed at the end of its sign-in, and failed on a busy port: free too.
        let catcher = try await a1801Listen()
        let waiting = Task { try await catcher.redirect(forState: "st") }
        _ = await a1801Get(Limits.xLoginPort, "/x/callback?code=c&state=st")
        _ = try await waiting.value
        await catcher.released()
        let holder = try await a1801Listen()
        let busy = OAuthCatcher(wait: 60)
        await #expect(throws: OAuthCatcherError.busy(Limits.xLoginPort)) {
            try await busy.start(port: Limits.xLoginPort, path: "/x/callback", page: a1801Page)
        }
        await busy.released()
        holder.stop()
        await holder.released()
    }

    @Test func a1801_aBusyPortIsSaidAsSuch() async throws {
        let holder = try await a1801Listen()
        defer { holder.stop() }
        let second = OAuthCatcher(wait: 60)
        defer { second.stop() }
        await #expect(throws: OAuthCatcherError.busy(Limits.xLoginPort)) {
            try await second.start(port: Limits.xLoginPort, path: "/x/callback", page: a1801Page)
        }
        #expect(!second.isOpen)
        // The holder is untouched.
        #expect(holder.isOpen)
    }

    @Test func a1801_XsErrorReachesTheAppAndIsEscapedInThePage() async throws {
        let catcher = try await a1801Listen()
        defer { catcher.stop() }
        let port = Limits.xLoginPort
        let waiting = Task { try await catcher.redirect(forState: "st-e") }
        let reply = await a1801Get(port, "/x/callback?error=%3Cscript%3Ealert(1)%3C%2Fscript%3E&state=st-e")
        #expect(a1801Status(reply) == 200)
        #expect(reply.contains("X said: &lt;script&gt;alert(1)&lt;/script&gt;. You can close this tab."))
        #expect(!reply.contains("<script>"))
        #expect(try await waiting.value == OAuthRedirect(code: "", state: "st-e", error: "<script>alert(1)</script>"))
    }

    @Test func a1801_theCatcherOfXClosesAfterItsWait() async throws {
        let catcher = try await a1801Listen(wait: 0.3)
        defer { catcher.stop() }
        let port = Limits.xLoginPort
        await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "late") }
        #expect(!catcher.isOpen)
        #expect(a1801Status(await a1801Get(port, "/x/callback?code=c&state=late", seconds: 2)) == nil)
    }
}

@Test func a1801_theMcpLoginKeepsAPortOfTheSystemsChoiceAndItsPath() async throws {
    let catcher = OAuthCatcher(wait: 60)
    defer { catcher.stop() }
    let port = try await catcher.start()
    #expect(port != 0 && port != Limits.xLoginPort)
    let waiting = Task { try await catcher.redirect(forState: "s-1") }
    #expect(a1801Status(await a1801Get(port, "/x/callback?code=c&state=s-1")) == 404)
    let reply = await a1801Get(port, "/callback?code=c&state=s-1")
    #expect(a1801Status(reply) == 200)
    #expect(reply.contains("<p>\(OAuthCatcher.closeTabText)</p>") && OAuthCatcher.closeTabText == "You can close this tab and go back to Bastion.")
    #expect(try await waiting.value.code == "c")
}
