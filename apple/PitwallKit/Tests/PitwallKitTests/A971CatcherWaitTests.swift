import Foundation
import Testing

@testable import PitwallKit

// Card A971. The catcher's wait counts from the moment the flow waits for
// the redirect, not from the moment the listener binds. Between the two the
// app opens the login page on the main actor (`McpLoginFlow.run`), and under
// a whole test suite that turn of the main actor can come minutes late: the
// redirect cannot come before the page is opened, so a wait counted from the
// bind ran out with no fault of the login (a408_loginFlowSendsFinish, train 6).

/// What a browser does with the redirect: a GET of `/callback` on the catcher.
private func follow(_ port: UInt16, code: String, state: String) async -> Int? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/callback?code=\(code)&state=\(state)") else { return nil }
    let answer = try? await URLSession.shared.data(from: url)
    return (answer?.1 as? HTTPURLResponse)?.statusCode
}

@Test func a971_aLateTurnBeforeThePageOpensDoesNotUseUpTheWait() async throws {
    let catcher = OAuthCatcher(wait: 0.5)
    let port = try await catcher.start()
    // The app's turn to open the page comes three waits after the bind.
    try await Task.sleep(for: .seconds(1.5))
    // The page opens; the browser follows the redirect at once; the flow then waits for it.
    let browser = Task { await follow(port, code: "code-1", state: "st-1") }
    let redirect = try await catcher.redirect(forState: "st-1")
    #expect(redirect == OAuthRedirect(code: "code-1", state: "st-1", error: ""))
    #expect(await browser.value == 200)
    catcher.stop()
}

@Test func a971_theWaitStillEndsWhenNoRedirectComes() async throws {
    let catcher = OAuthCatcher(wait: 0.3)
    let port = try await catcher.start()
    try await Task.sleep(for: .seconds(1))
    // Counted from here: no redirect, so it ends after its wait, and the listener is closed.
    let started = ContinuousClock.now
    await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "s") }
    let waited = ContinuousClock.now - started
    #expect(waited >= .milliseconds(250) && waited < .seconds(5), "\(waited)")
    #expect(await follow(port, code: "x", state: "s") == nil, "the listener is closed")
    catcher.stop()
}
