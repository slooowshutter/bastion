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
        // The tree is built one time in two dictionaries, then walked. No
        // list is filtered again for a folder.
        var folderNames: [String: Set<String>] = [:]
        var entries: [String: [(name: String, item: FileItem)]] = [:]
        var seen = Set<String>()
        for item in items {
            guard !item.path.isEmpty, seen.insert(item.path).inserted else { continue }
            let parts = item.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard let last = parts.last else { continue }
            var parent = ""
            for index in 0..<(parts.count - 1) {
                let name = parts[index]
                folderNames[parent, default: []].insert(name)
                parent = parent.isEmpty ? name : parent + "/" + name
            }
            entries[parent, default: []].append((name: last, item: item))
        }

        var rows: [FileTreeRow] = []
        func walk(_ folder: String, depth: Int) {
            for name in (folderNames[folder] ?? []).sorted(by: byteLess) {
                let path = folder.isEmpty ? name : folder + "/" + name
                let isOpen = expanded.contains(path)
                rows.append(FileTreeRow(id: path, kind: .folder, name: name, depth: depth, isOpen: isOpen))
                if isOpen { walk(path, depth: depth + 1) }
            }
            for entry in (entries[folder] ?? []).sorted(by: { byteLess($0.name, $1.name) }) {
                rows.append(FileTreeRow(id: entry.item.path, kind: kind(of: entry.item.kind), name: entry.name, depth: depth, state: entry.item.state))
            }
        }
        walk("", depth: 0)
        return rows
    }

    /// The paths of the folders above `path`, the top one first:
    /// "web/lib/a.ts" gives ["web", "web/lib"]. The drawer's owner adds
    /// them to `expanded` to show a file in the tree.
    public static func ancestors(of path: String) -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count > 1 else { return [] }
        var out: [String] = []
        var current = ""
        for index in 0..<(parts.count - 1) {
            current = current.isEmpty ? parts[index] : current + "/" + parts[index]
            out.append(current)
        }
        return out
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
        let needle = query.lowercased().filter { !$0.isWhitespace }
        guard !needle.isEmpty else { return nil }
        let whole = path.lowercased()
        let name = whole.split(separator: "/").last.map(String.init) ?? whole
        if name.hasPrefix(needle) { return 0 }
        if name.contains(needle) { return 1 }
        if whole.contains(needle) { return 2 }
        if isSubsequence(needle, of: name) { return 3 }
        if isSubsequence(needle, of: whole) { return 4 }
        return nil
    }

    /// The rows of the filter: the items whose path fits `query` (folders
    /// are never rows here), as rows of `depth` 0 with `dir` set, sorted by
    /// `rank`, then by the shorter path (in characters), then by the UTF-8
    /// bytes of the path. At most `filterRows` rows. An empty query (after
    /// its spaces are removed) gives no row: the drawer then shows the tree.
    public static func filtered(_ items: [FileItem], query: String) -> [FileTreeRow] {
        var scored: [(rank: Int, row: FileTreeRow)] = []
        for item in items {
            guard let rank = rank(query: query, path: item.path) else { continue }
            let parts = item.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            let name = parts.last ?? item.path
            let dir = parts.dropLast().joined(separator: "/")
            scored.append((rank, FileTreeRow(id: item.path, kind: kind(of: item.kind), name: name, depth: 0, state: item.state, dir: dir)))
        }
        scored.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.row.id.count != rhs.row.id.count { return lhs.row.id.count < rhs.row.id.count }
            return byteLess(lhs.row.id, rhs.row.id)
        }
        return scored.prefix(filterRows).map { $0.row }
    }

    /// The kind of a row from the kind of its item.
    private static func kind(of kind: FileItemKind) -> FileTreeRow.Kind {
        switch kind {
        case .file: .file
        case .link: .link
        case .submodule: .submodule
        }
    }

    /// The order of the UTF-8 bytes, not the Unicode order of `String`.
    private static func byteLess(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    /// True when the characters of `needle` come in `hay` in their order,
    /// with anything between them.
    private static func isSubsequence(_ needle: String, of hay: String) -> Bool {
        var rest = hay.makeIterator()
        for character in needle {
            var found = false
            while let next = rest.next() {
                if next == character {
                    found = true
                    break
                }
            }
            if !found { return false }
        }
        return true
    }
}
