/// The origins recognized by Ship, and the stricter check for a displayable
/// repository. A URL may contain a private path or a credential.
public enum GitHubOrigin {
    private static let prefixes = ["https://github.com/", "git@github.com:", "ssh://git@github.com/"]

    public static func matches(_ origin: String) -> Bool {
        prefixes.contains { origin.hasPrefix($0) }
    }

    public static func repository(_ origin: String) -> String? {
        guard let prefix = prefixes.first(where: { origin.hasPrefix($0) }) else { return nil }
        var path = origin.dropFirst(prefix.count)
        if path.hasSuffix(".git") { path = path.dropLast(".git".count) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        // CONTRACTS-2.md 3.1 applies to each of the two parts, including .github.
        guard parts.count == 2, parts.allSatisfy({
            $0 != "." && $0 != ".." && !$0.hasPrefix("-") && $0.wholeMatch(of: /[A-Za-z0-9._-]{1,100}/) != nil
        }) else { return nil }
        return String(path)
    }
}
