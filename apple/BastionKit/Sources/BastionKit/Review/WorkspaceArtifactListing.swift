import Foundation

extension WorkspaceArtifact {
    public struct Listing: Sendable, Equatable, CustomReflectable {
        public let paths: [String]
        public let incomplete: Bool

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.incomplete == rhs.incomplete && lhs.paths.elementsEqual(rhs.paths) {
                $0.utf8.elementsEqual($1.utf8)
            }
        }

        public var customMirror: Mirror {
            Mirror(self, children: ["count": paths.count, "incomplete": incomplete], displayStyle: .struct)
        }
    }

    /// Keep the host's byte order. Swift considers some distinct paths equal.
    struct Scan {
        private(set) var after = ""
        private var count = 0
        private var paths = [String]()
        private var names = Set<String>()
        private var incomplete = false
        private var ancestorListed = false

        mutating func append(_ page: BNFileList) throws -> Listing? {
            let invalid = CommandError(code: .failedPrecondition, message: "The workspace file list could not be verified.")
            count += page.entries.count
            guard count <= Limits.fileListMax, page.entries.count <= Limits.fileListPage,
                  !page.entries.isEmpty || (!page.more && after.isEmpty) else { throw invalid }
            incomplete = incomplete || page.cut || page.skippedNames > 0
            let prefix = WorkspaceArtifact.directory.utf8
            var encoded = 0
            var passed = false
            for entry in page.entries {
                let raw = entry.path.utf8
                encoded += try entry.serializedData().count
                guard encoded <= Limits.fileListPageBytes, after.utf8.lexicographicallyPrecedes(raw),
                      BNWorkspaceDiff.validPathComponents(entry.path),
                      [.file, .link, .submodule].contains(entry.kind),
                      [.clean, .modified, .added, .renamed, .untracked, .ignored, .deleted, .conflict].contains(entry.git)
                else { throw invalid }
                after = entry.path
                guard raw.starts(with: prefix) else {
                    if prefix.lexicographicallyPrecedes(raw) {
                        passed = true
                    } else if prefix.starts(with: (entry.path + "/").utf8) {
                        ancestorListed = true
                    }
                    continue
                }
                guard !ancestorListed else { throw invalid }
                guard WorkspaceArtifact.accepts(path: entry.path) else { continue }
                guard names.insert(entry.path).inserted else { throw invalid }
                if entry.kind == .file, entry.git != .deleted, entry.git != .conflict,
                   entry.bytes > 0, entry.bytes <= UInt64(Limits.fileReadMaxBytes) {
                    paths.append(entry.path)
                }
            }
            if passed || !page.more { return Listing(paths: paths, incomplete: incomplete) }
            guard count < Limits.fileListMax else { throw invalid }
            return nil
        }
    }
}
