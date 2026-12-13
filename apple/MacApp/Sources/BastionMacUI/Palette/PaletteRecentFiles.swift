import AppKit
import BastionKit

extension PaletteController {
    /// Only plain files in this listing can be opened. Keep genuine filename punctuation
    /// such as "#" and "%" intact: these are host paths, not links in a chat.
    static func repositoryFiles(_ listing: FileListing) -> [PaletteFile] {
        let blocked = Set(listing.items.lazy.filter { $0.kind != .file || $0.state == .deleted }.map { Data($0.path.utf8) })
        var seen = Set<Data>()
        return listing.items.compactMap { item in
            let path = item.path
            let bytes = Data(path.utf8)
            guard !path.isEmpty, !blocked.contains(bytes), seen.insert(bytes).inserted,
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            for part in path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false) {
                let name = String(part)
                guard !name.isEmpty, name != ".", name != "..", name.lowercased() != ".git" else { return nil }
            }
            if !blocked.isEmpty, FileTree.ancestors(of: path).contains(where: { blocked.contains(Data($0.utf8)) }) { return nil }
            return PaletteFile(path)
        }
    }

    /// DockReviewHost owns the editor of this workspace. A file-shaped panel ID
    /// alone doesn't make a preview, a diff or an old workspace's panel an editor.
    private var openEditorPaths: [String] {
        guard let owner, let current = owner.review?.fileInFront?.path else { return [] }
        let dock = owner.dock
        let id = DockReviewHost.filePanelID(current)
        guard let group = dock.model.group(holding: id) else { return [] }
        @MainActor func path(_ tab: String) -> String? {
            guard tab.hasPrefix("file:"), let panel = dock.panel(tab), panel.id.utf8.elementsEqual(tab.utf8),
                  let editor = (panel.view as? EditorView) ?? (panel.view as? EnvTab)?.editor,
                  !editor.model.deleted else { return nil }
            // While opening a file the editor has no document yet.
            guard let name = editor.model.document?.path else { return tab.utf8.elementsEqual(id.utf8) ? current : nil }
            return DockReviewHost.filePanelID(name).utf8.elementsEqual(tab.utf8) ? name : nil
        }
        guard path(id) != nil else { return [] }
        let groups = [group] + dock.model.groups.filter { $0.id != group.id }
        return groups.flatMap(\.recent).compactMap { path($0) }
    }

    /// The history may outlive a partial listing. Hide a missing file without
    /// moving or deleting anything in the saved list.
    func orderedFiles(_ files: [PaletteFile], in key: ReviewController.Key) -> ([PaletteFile], [PaletteFile]) {
        let candidates = openEditorPaths + (recentFiles[Self.recentKey(key)] ?? [])
        var rank: [Data: Int] = [:]
        for (index, path) in candidates.enumerated() where rank[Data(path.utf8)] == nil {
            rank[Data(path.utf8)] = index
        }
        let recent = files.compactMap { file in rank[Data(file.path.utf8)].map { ($0, file) } }
            .sorted { $0.0 < $1.0 }.prefix(Self.recentFilesPerWorkspace).map(\.1)
        let shown = Set(recent.map { Data($0.path.utf8) })
        let locale = Locale(identifier: "en_US")
        let rest = files.filter { !shown.contains(Data($0.path.utf8)) }.sorted { lhs, rhs in
            let order = lhs.path.compare(rhs.path, options: .caseInsensitive, locale: locale)
            if order == .orderedSame { return lhs.path.utf8.lexicographicallyPrecedes(rhs.path.utf8) }
            return order == .orderedAscending
        }
        return (recent, rest)
    }

    /// A row belongs to one generation of the open palette and one Files read.
    /// Line and symbol commands belong to the editor instead, even before Files loads.
    func fileAction(_ path: String, line: Int? = nil, listing: ChatFileListing? = nil) -> @MainActor () -> Void {
        let generation = rowGeneration
        let key = owner?.review?.key
        return { [weak self, weak review = owner?.review] in
            guard let self, self.isOpen, self.rowGeneration == generation, self.step.isRoot,
                  self.card?.field.stringValue.utf8.elementsEqual(self.text.utf8) == true,
                  let owner = self.owner, !owner.root.hasSheet, owner.window?.attachedSheet == nil,
                  let key, let review, owner.review === review, review.key == key, review.movedReason(key) == nil,
                  let selection = review.selection(), selection.hostID == key.hostID,
                  selection.workspace.workspaceID == key.workspaceID, selection.workspace.state == .ready else { return }
            if let listing {
                guard review.chatFiles(for: key) === listing else { return }
            } else {
                guard review.fileInFront?.path.utf8.elementsEqual(path.utf8) == true else { return }
            }
            self.openFile(path, line: line)
        }
    }
}
