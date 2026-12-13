import BastionKit
import Foundation

/// A read can explain a blank editor only while it belongs to this visit
/// to the workspace and this connection to its host.
struct EditorFileSource: Equatable {
    let visit: UUID
    let connection: ObjectIdentifier
    let branch: Data
}

enum EditorFileState: Equatable, Sendable {
    case binary(UInt64?)
    case deleted(path: String, removedLines: Bool)

    func text(notion: Bool) -> String? {
        switch self {
        case .binary(let bytes):
            return WorkspaceDiffNote.binary(bytes: bytes, notion: notion)
        case .deleted(_, let removedLines):
            guard notion else { return nil }
            let title = "Deleted on this branch"
            return removedLines ? title + "\nIts last lines are in Changes, in red." : title
        }
    }

    /// Git emits a single old-side hunk for a deleted file. A cut,
    /// mismatched or empty answer cannot promise lines in Changes.
    static func completeDeletion(_ file: BNDiffEntry, _ answer: BNFileDiff) -> Bool {
        guard file.status == .deleted, !file.binary, file.added == 0, file.removed > 0,
              !answer.cut, file.path.utf8.elementsEqual(answer.path.utf8) else { return false }
        let hunks = UnifiedDiff.parse(answer.text)
        guard hunks.count == 1, let hunk = hunks.first, hunk.oldStart == 1,
              hunk.oldCount == Int(file.removed), hunk.newStart == 0, hunk.newCount == 0 else { return false }
        return hunk.lines.allSatisfy { $0.kind == .removed || $0.kind == .note }
            && hunk.lines.count(where: { $0.kind == .removed }) == hunk.oldCount
    }
}
