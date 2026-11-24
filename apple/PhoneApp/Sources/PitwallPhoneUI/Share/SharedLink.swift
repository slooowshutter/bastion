import Foundation
import PitwallKit

// Card A1502 (CONTRACTS-15.md 5.2, "The clean link").

public enum SharedLink {
    /// For `x.com` and `twitter.com` (and `www.`, `mobile.`): the host
    /// `x.com`, and the query keys `s` and `t` removed. For every link: the
    /// query keys that start with `utm_` removed. Nothing else changes; an
    /// empty query is dropped.
    public static func clean(_ url: URL) -> URL {
        guard let original = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var parts = original
        let onX = parts.host.map { xHosts.contains($0.lowercased()) } ?? false
        if onX { parts.host = "x.com" }
        // The encoded items, so that every key that stays keeps its bytes.
        if let items = parts.percentEncodedQueryItems {
            let kept = items.filter { !$0.name.hasPrefix("utm_") && !(onX && ["s", "t"].contains($0.name)) }
            if kept.isEmpty {
                parts.percentEncodedQuery = nil
            } else if kept.count < items.count {
                parts.percentEncodedQueryItems = kept
            }
        }
        // A link with nothing to clean is given back as it came, byte for byte.
        guard parts != original else { return url }
        return parts.url ?? url
    }

    /// The hosts of X, old and new, that become `x.com`.
    private static let xHosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com",
    ]

    /// The site and the path as one line: "x.com/marclou/status/1859…",
    /// "github.com/openai/codex". No scheme, no `www.`, no query.
    public static func site(of url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return host(of: url) + trimmed
    }

    /// The site alone: "github.com". No `www.`; the whole link when it has no host.
    static func host(of url: URL) -> String {
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
