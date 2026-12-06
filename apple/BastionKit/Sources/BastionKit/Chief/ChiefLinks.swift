import Foundation

// Card A3012 (follow-up of a security review). The address of a PR that a
// host gives with an item of Chief or a lane of a plan
// (`ChiefItem.pull_request_url`, `PlanLane.pull_request_url`) is the host's
// word, not the owner's: an engine that someone else runs, or an agent that
// wrote it, could give `javascript:`, a plain `http:` page or an address with
// a user in it that reads as another site. Both apps show and open such an
// address only through this check; one that it refuses shows as plain text
// and opens nothing.

public enum ChiefLinks {
    /// The PR at `address`, as an app shows and opens it: the address and
    /// its label. Only an `https` address with a host and no user or
    /// password is taken. The label is "PR #N" when the path is
    /// `/<owner>/<repo>/pull/<N>` (GitHub's form), else the host ("gitlab.com").
    /// `nil`: the address is refused.
    public static func pullRequest(_ address: String) -> (url: URL, label: String)? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
            parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
            let url = parts.url
        else { return nil }
        let path = parts.path.split(separator: "/", omittingEmptySubsequences: false)
        // "/owner/repo/pull/12" splits into "", "owner", "repo", "pull", "12".
        if path.count == 5, path[0].isEmpty, !path[1].isEmpty, !path[2].isEmpty, path[3] == "pull", !path[4].isEmpty,
            path[4].allSatisfy({ $0.isASCII && $0.isNumber }), let number = UInt64(path[4])
        {
            return (url, "PR #\(number)")
        }
        return (url, host.lowercased())
    }
}
