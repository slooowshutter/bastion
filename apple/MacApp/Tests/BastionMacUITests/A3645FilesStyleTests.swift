import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3645_filesRepaintInPlaceWithoutChangingSelectionOrFolderTargets() async throws {
    try await a2206Layout(.classic) {
        let path = "App/UI"
        let modified = "App/UI/Main.swift"
        let added = "App/UI/Notes.swift"
        let items = [FileItem(path: modified, state: .modified), FileItem(path: added, state: .added),
                     FileItem(path: "README.md")]
        func tree(_ expanded: Set<String>) -> FilesDrawerModel {
            var model = FilesDrawerModel.make(items: items, expanded: expanded, filter: "", selectedPath: modified,
                                             cut: false, skippedNames: 0)
            model.organizeWorkspaceTree(filter: "")
            return model
        }
        let view = FilesDrawerView(model: tree(["App", path]))
        let size = NSSize(width: 266, height: 236)
        let window = host(view, size: size)
        defer { window.close() }
        @MainActor func mark(_ id: String) throws -> ReviewGlyphView {
            view.layoutSubtreeIfNeeded()
            let element = find(view, FilesID.mark(id)) as? ReviewGlyphView
            return try #require(element, "Missing mark for \(id) in \(AppearanceSettings.current.layout).")
        }
        @MainActor func icons() throws -> [NSImageView] {
            view.layoutSubtreeIfNeeded()
            let folder = try #require(find(view, FilesID.row(path)))
            return folder.subviews.compactMap { $0 as? NSImageView }.filter { !$0.isHidden && $0.image != nil }
        }
        #expect(try mark(modified).color == Theme.Color.amber)
        #expect(try icons().isEmpty)
        AppearanceSettings.current.layout = .notion
        #expect(try mark(modified).color == Theme.Color.soft)
        #expect(try mark(added).color == Theme.Review.green)
        #expect(try icons().count == 2)
        let name = try #require(find(view, FilesID.name(path)) as? NSTextField)
        let readme = try #require(find(view, FilesID.name("README.md")))
        #expect(name.stringValue == "App / UI")
        #expect(name.frame.minX == readme.frame.minX)
        #expect(view.model.selectedPath == modified)
        var actions: [FilesDrawerAction] = []
        view.onAction = { actions.append($0) }
        view.activate(row: try #require(view.model.rows.firstIndex(where: { $0.id == modified })))
        view.activate(row: try #require(view.model.rows.firstIndex(where: { $0.id == path })))
        #expect(actions == [.open(modified), .toggleFolder(path)])
        Attachment.record(try Snapshotter.png(of: view, size: size), named: "a3645-files.png")
        view.model = tree(["App"])
        #expect(try icons().count == 2)
        #expect(find(view, FilesID.name(modified)) == nil)
        AppearanceSettings.current.layout = .classic
        #expect(try icons().isEmpty)
    }
}
