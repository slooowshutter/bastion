import Foundation

// Card A34. The address that "Screen Sharing" opens. CONTRACTS-6.md
// section 12: `vnc://<the Tailscale address of the host>`.

public enum ScreenSharing {
    /// The title of the menu item of the host chip.
    public static let title = "Screen Sharing"

    /// The URL for `NSWorkspace.open`, or `nil` when the host has none
    /// (the menu item is then not shown).
    ///
    /// - `.webSocket(url)`: "vnc://<host>", with the host of the URL as it
    ///   is written there (a name of the tailnet or an address) and
    ///   nothing else: no port, no path, no user. An IPv6 address keeps
    ///   its brackets. A URL with no host: `nil`.
    /// - `.local`: `nil`. This Mac is the screen.
    public static func url(for endpoint: HostRecord.Endpoint) -> URL? {
        guard case let .webSocket(url) = endpoint else { return nil }
        // URLComponents keeps the brackets of an IPv6 host and the letters
        // as they are written; `URL.host` drops the brackets.
        guard let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host,
            !host.isEmpty
        else { return nil }
        return URL(string: "vnc://\(host)")
    }
}
