// Card A25a. The files of a workspace as the rows of the Files drawer: the
// tree with its open folders, and the flat list of the filter. Pure: the
// drawer (`FilesDrawerView`) draws these rows and keeps no rule of its own.
// CONTRACTS-6.md 3.2.

/// What an entry of `list_files` is (`FileKind` of the schema).
public enum FileItemKind: String, Equatable, Sendable {
    case file, link, submodule
}

/// The state of a file for git (`FileGitState` of the schema, CONTRACTS-6.md
/// 3.2 rule 3).
public enum FileState: String, Equatable, Sendable {
    case clean, modified, added, deleted, renamed, untracked, conflict
    /// A root that git ignores: `.context/`, a shared folder, a file of the copy list.
    case ignored

    /// The letter at the right end of a row of the tree: "M" modified,
    /// "A" added, "D" deleted, "R" renamed, "U" untracked, "!" conflict.
    /// Empty for `clean` and `ignored`.
    public var mark: String {
        switch self {
        case .clean, .ignored: ""
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "U"
        case .conflict: "!"
        }
    }
}

/// One entry of `list_files`.
public struct FileItem: Equatable, Sendable {
    /// Relative to the folder of the workspace, with "/" between parts.
    public var path: String
    public var kind: FileItemKind
    public var state: FileState
    public var bytes: UInt64

    public init(path: String, kind: FileItemKind = .file, state: FileState = .clean, bytes: UInt64 = 0) {
        self.path = path
        self.kind = kind
        self.state = state
        self.bytes = bytes
    }
}

/// One row of the Files drawer.
public struct FileTreeRow: Equatable, Sendable, Identifiable {
    public enum Kind: String, Equatable, Sendable {
        case folder, file, link, submodule
    }

    /// The path of the file, or of the folder (with no "/" at its end).
    public var id: String
    public var kind: Kind
    /// The last part of the path.
    public var name: String
    /// 0 for a row at the top of the tree. Always 0 in the list of the filter.
    public var depth: Int
    /// A folder whose rows show. False for every other kind.
    public var isOpen: Bool
    /// `.clean` for a folder.
    public var state: FileState
    /// Only in the list of the filter: the path of the folder of the file
    /// ("web/lib/scoring"), empty for a file at the top. Empty in the tree.
    public var dir: String

    public init(id: String, kind: Kind, name: String, depth: Int, isOpen: Bool = false, state: FileState = .clean, dir: String = "") {
        self.id = id
        self.kind = kind
        self.name = name
        self.depth = depth
        self.isOpen = isOpen
        self.state = state
        self.dir = dir
    }
}

public enum FileTree {
    /// The list of the filter shows at most this many rows. Ours.
    public static let filterRows = 200

    /// The rows of the tree, from the top down.
    ///
    /// - Every part of a path before its last one is a folder. A folder
    ///   exists once, whatever number of files it holds.
    /// - Inside one folder (and at the top): first its folders, then its
    ///   other entries, each group in the order of the UTF-8 bytes of the
    ///   names (so ".github" stands before "FitFight", and that before
    ///   "docs", as in `v15-drawer-files.png`).
    /// - The rows of a folder follow its own row, one `depth` deeper, only
    ///   when its path is in `expanded`. Then `isOpen` is true.
    /// - A file row has the `kind` and the `state` of its item. A
    ///   submodule is a row of the kind `.submodule` and never a folder.
    /// - An item with an empty path is left out. Of two items with the
    ///   same path the first counts.
    ///
    /// The work is linear in the count of items plus the sort of each
    /// folder: a tree of `FILE_LIST_MAX` files must not hang the window.
    public static func rows(_ items: [FileItem], expanded: Set<String>) -> [FileTreeRow] {
        notBuilt("A25a")
    }

    /// The paths of the folders above `path`, the top one first:
    /// "web/lib/a.ts" gives ["web", "web/lib"]. The drawer's owner adds
    /// them to `expanded` to show a file in the tree.
    public static func ancestors(of path: String) -> [String] {
        notBuilt("A25a")
    }

    /// How well a path fits a query of the filter: a lower number is a
    /// better fit, `nil` is no fit. The query and the path compare in
    /// lower case (`lowercased()`), and the spaces of the query do not
    /// count. "The name" is the last part of the path. The first of these
    /// that holds:
    ///
    /// 0. The name starts with the query.
    /// 1. The name holds the query as one piece.
    /// 2. The path holds the query as one piece.
    /// 3. The name holds the characters of the query in their order, with
    ///    anything between them ("sft" fits "score-fight.ts").
    /// 4. The path holds the characters of the query in their order
    ///    ("wlsf" fits "web/lib/score-fight.ts").
    ///
    /// A query that is empty after its spaces are removed fits nothing: `nil`.
    public static func rank(query: String, path: String) -> Int? {
        notBuilt("A25a")
    }

    /// The rows of the filter: the items whose path fits `query` (folders
    /// are never rows here), as rows of `depth` 0 with `dir` set, sorted by
    /// `rank`, then by the shorter path (in characters), then by the UTF-8
    /// bytes of the path. At most `filterRows` rows. An empty query (after
    /// its spaces are removed) gives no row: the drawer then shows the tree.
    public static func filtered(_ items: [FileItem], query: String) -> [FileTreeRow] {
        notBuilt("A25a")
    }
}
