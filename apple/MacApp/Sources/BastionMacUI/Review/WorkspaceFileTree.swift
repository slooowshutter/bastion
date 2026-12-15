import BastionKit

extension FilesDrawerModel {
    static func changedFolders(_ files: [FileItem]) -> Set<String> {
        var folders = Set<String>()
        for file in files where !file.state.mark.isEmpty {
            folders.formUnion(FileTree.ancestors(of: file.path))
        }
        return folders
    }

    /// Keep a folder's original path for toggling, even when its label spans several levels.
    mutating func organizeWorkspaceTree(filter: String) {
        isWorkspaceTree = true
        guard filter.allSatisfy(\.isWhitespace), !rows.isEmpty else { return }
        folderLabels = [:]
        let source = rows
        var children: [Int: [Int]] = [:]
        var parents: [Int] = []
        let root = source.endIndex
        for (index, row) in source.enumerated() {
            while parents.count > row.depth { parents.removeLast() }
            children[parents.last ?? root, default: []].append(index)
            if row.kind == .folder { parents.append(index) }
        }

        let folded = source.map { $0.name.lowercased() }
        func before(_ lhs: Int, _ rhs: Int) -> Bool {
            let folder = source[lhs].kind == .folder
            if folder != (source[rhs].kind == .folder) { return folder }
            if !folded[lhs].utf8.elementsEqual(folded[rhs].utf8) { return folded[lhs].utf8.lexicographicallyPrecedes(folded[rhs].utf8) }
            return source[lhs].name.utf8.lexicographicallyPrecedes(source[rhs].name.utf8)
        }

        rows = []
        rows.reserveCapacity(source.count)
        var pending = [(Int, Int)]()
        func enqueue(_ parent: Int, depth: Int) {
            guard let siblings = children[parent] else { return }
            for child in siblings.sorted(by: before).reversed() { pending.append((child, depth)) }
        }
        enqueue(root, depth: 0)
        while let (first, depth) = pending.popLast() {
            var end = first
            while source[end].isOpen, let next = children[end], next.count == 1, source[next[0]].kind == .folder {
                end = next[0]
            }
            var row = source[end]
            row.depth = depth
            if first != end {
                let names = source[first...end].map(\.name)
                folderLabels[row.id] = names.joined(separator: " / ")
            }
            rows.append(row)
            enqueue(end, depth: depth + 1)
        }
    }
}
