import Foundation
import PitwallKit

// Card A1502 (CONTRACTS-15.md 5.2, "The clean link").

public enum SharedLink {
    /// For `x.com` and `twitter.com` (and `www.`, `mobile.`): the host
    /// `x.com`, and the query keys `s` and `t` removed. For every link: the
    /// query keys that start with `utm_` removed. Nothing else changes; an
    /// empty query is dropped.
    public static func clean(_ url: URL) -> URL {
        notBuilt("A1502")
    }

    /// The site and the path as one line: "x.com/marclou/status/1859…",
    /// "github.com/openai/codex". No scheme, no `www.`, no query.
    public static func site(of url: URL) -> String {
        notBuilt("A1502")
    }
}
