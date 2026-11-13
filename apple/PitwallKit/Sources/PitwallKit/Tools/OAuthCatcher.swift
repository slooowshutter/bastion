import Foundation
import Network

// Card A404. The catcher: the small listener of the app on 127.0.0.1 that
// takes the redirect of one OAuth login (CONTRACTS-4.md 8.5). It is a
// loopback TCP port of the app, open only during one login; the rule "no
// loopback TCP port" of CONTRACTS.md 11.3 is a rule of the engine. Network
// framework only (`NWListener`); the browser is opened in MacApp.

/// What the redirect of a login page said, its query values percent-decoded
/// once. A value that is missing is empty.
public struct OAuthRedirect: Equatable, Sendable {
    public var code: String
    public var state: String
    /// `error` of the redirect, when the login page refused. Then `code` is
    /// usually empty.
    public var error: String

    public init(code: String, state: String, error: String) {
        self.code = code
        self.state = state
        self.error = error
    }
}

/// Why a catcher gave no redirect.
public enum OAuthCatcherError: Error, Equatable, Sendable {
    /// The listener did not start. The text is the cause, as the system gave it.
    case listen(String)
    /// The wait of the catcher passed with no redirect of the flow.
    case expired
    /// `stop` was called, or `redirect` before `start`.
    case stopped
}

/// One catcher for one login. One at a time in the app (8.5 rule 4).
public final class OAuthCatcher: Sendable {
    private let wait: TimeInterval

    /// `wait`: the catcher closes by itself this long after `start`. The app
    /// passes `Limits.oauthLoginWait`; a test a short one (16.1).
    public init(wait: TimeInterval) {
        self.wait = wait
    }

    /// Binds a TCP listener on `127.0.0.1` only (never another address),
    /// with a port that the system chooses, and returns that port once the
    /// listener is ready. The app sends it in `begin_mcp_login`. From then:
    /// - `GET /callback?…` whose `state` is the one given to `redirect`:
    ///   `200` with a short HTML page "You can close this tab and go back
    ///   to Pitwall.", then the listener closes and `redirect` returns.
    /// - `GET /callback` with another `state`, or with none: `400`, and the
    ///   catcher keeps waiting.
    /// - Another path or method: `404`.
    /// - A request whose bytes pass `Limits.oauthCatcherRequestMaxBytes`
    ///   before its head ends: the connection is closed with no answer.
    /// - After `wait`: the listener closes, and `redirect` throws `.expired`.
    ///
    /// Throws `.listen` when the listener does not start.
    public func start() async throws -> UInt16 {
        notBuilt("A404")
    }

    /// Waits for the redirect of the flow with this `state` (read by the app
    /// from the query of `authorize_url`). A redirect that came before the
    /// call is not lost. Throws `.expired` after the wait, `.stopped` after
    /// `stop` or with no `start`.
    public func redirect(forState state: String) async throws -> OAuthRedirect {
        notBuilt("A404")
    }

    /// Closes the listener and its connections. A `redirect` that waits
    /// throws `.stopped`. A second call does nothing.
    public func stop() {
        notBuilt("A404")
    }

    /// Whether the app may open `url` in the browser for a login of the
    /// server at `serverURL` (8.5 rule 2, 8.1): `https` with a host, or
    /// `http` with the host `127.0.0.1`, `[::1]` or `localhost` only when
    /// `serverURL` is itself such a loopback `http` URL. Any other scheme
    /// (`file`, `javascript`, a custom one), a URL with a user or password
    /// part, and a URL with no host: false.
    public static func mayOpen(_ url: URL, serverURL: URL) -> Bool {
        notBuilt("A404")
    }
}
