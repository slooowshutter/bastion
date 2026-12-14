import BastionKit

struct EditorNavigationCounts: Equatable {
    let added: UInt64
    let removed: UInt64

    init?(path: String, diff: BNWorkspaceDiff) {
        guard !path.isEmpty, !diff.cut, !diff.skipped.contains(where: { $0.path.utf8.elementsEqual(path.utf8) }) else { return nil }
        let files = diff.files.filter { $0.path.utf8.elementsEqual(path.utf8) }
        guard files.count == 1, let file = files.first, !file.binary, file.status != .deleted,
              file.hasAdded, file.hasRemoved else { return nil }
        added = UInt64(file.added)
        removed = UInt64(file.removed)
    }
}
