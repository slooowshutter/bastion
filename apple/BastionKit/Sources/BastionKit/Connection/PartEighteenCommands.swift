// Card A1800 (CONTRACTS-18.md 8.2). The apps send the commands of part 18
// through `Connection.run`; only the source of a Build it lives here.

/// What a Build it starts from (CONTRACTS-18.md 5.1).
public enum BuildSource: Equatable, Sendable {
    case idea(String)
    case xPost(String)
}
