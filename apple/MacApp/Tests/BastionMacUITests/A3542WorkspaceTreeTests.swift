import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3542Items = [
    FileItem(path: "web/lib/scoring/z.swift", state: .modified),
    FileItem(path: "web/lib/scoring/apple.swift", state: .added),
    FileItem(path: "web/lib/scoring/Mac.swift", state: .deleted),
    FileItem(path: "docs/links/api", kind: .link, state: .clean),
    FileItem(path: "docs/local", state: .renamed),
    FileItem(path: "modules/db", kind: .submodule, state: .ignored),
    FileItem(path: "README.md"),
]

private func tree(_ files: [FileItem], expanded: Set<String>, filter: String = "") -> FilesDrawerModel {
    var model = FilesDrawerModel.make(items: files, expanded: expanded, filter: filter, selectedPath: files.first?.path, cut: false, skippedNames: 0)
    model.organizeWorkspaceTree(filter: filter)
    return model
}

@Test func a3542_firstExpansionHonorsChangeMarksAndKeepsBranchingFolders() throws {
    let expanded = FilesDrawerModel.changedFolders(a3542Items)
    #expect(expanded == ["web", "web/lib", "web/lib/scoring", "docs"])
    let model = tree(a3542Items, expanded: expanded)
    #expect(model.rows.map(\.name) == ["docs", "links", "local", "modules", "scoring", "apple.swift", "Mac.swift", "z.swift", "README.md"])
    #expect(model.folderLabels == ["web/lib/scoring": "web / lib / scoring"])
    #expect(model.rows.map(\.depth) == [0, 1, 1, 0, 0, 1, 1, 1, 0])
    #expect(model.rows.filter { $0.depth == 1 }.map(\.state) == [.clean, .renamed, .added, .deleted, .modified])
    #expect(model.selectedPath == "web/lib/scoring/z.swift")
}

@Test func a3542_collapseUsesTheLastPathAndAFilterNeverFoldsRows() throws {
    let closed = tree(a3542Items, expanded: ["web"])
    let parent = try #require(closed.rows.first(where: { $0.id == "web/lib" }))
    #expect(!parent.isOpen)
    #expect(closed.folderLabels[parent.id] == "web / lib")
    #expect(!closed.rows.contains { $0.id.hasPrefix("web/lib/") })
    let matches = tree(a3542Items, expanded: [], filter: "sco")
    #expect(matches.folderLabels.isEmpty)
    #expect(matches.rows == FileTree.filtered(a3542Items, query: "sco"))
}

@MainActor @Test func a3542_compactLabelAndClicksUseTheDeepestFolder() throws {
    let model = tree(a3542Items, expanded: FilesDrawerModel.changedFolders(a3542Items))
    let view = FilesDrawerView(model: model)
    _ = host(view, size: NSSize(width: 290, height: 478))
    view.layoutSubtreeIfNeeded()
    let path = "web/lib/scoring"
    let label = try #require(find(view, FilesID.name(path)) as? NSTextField)
    #expect(label.stringValue == "web / lib / scoring")
    var actions: [FilesDrawerAction] = []
    view.onAction = { actions.append($0) }
    view.activate(row: try #require(model.rows.firstIndex(where: { $0.id == path })))
    view.activate(row: try #require(model.rows.firstIndex(where: { $0.id == model.selectedPath })))
    #expect(actions == [.toggleFolder(path), .open("web/lib/scoring/z.swift")])
}

@Test func a3542_utf8BreaksCaseTiesAndLongListsKeepTheirTargets() {
    var files = (0..<FileTree.filterRows).map { FileItem(path: "src/paths/module\($0)/item.swift", state: .modified) }
    files += ["École", "école", "Z", "a", "z"].map { FileItem(path: $0) }
    let model = tree(files, expanded: FilesDrawerModel.changedFolders(files))
    #expect(model.rows.suffix(5).map(\.name) == ["a", "Z", "z", "École", "école"])
    #expect(model.folderLabels == ["src/paths": "src / paths"])
    #expect(model.rows.filter { $0.kind == .file }.count == files.count)
    #expect(Set(model.rows.filter { $0.state == .modified }.map(\.id)) == Set(files.filter { $0.state == .modified }.map(\.path)))
}

@MainActor @Test func a3542_collapsedFoldersStayClosedAcrossLaterListings() async throws {
    let extra = Shared(false)
    try await withA35(answer: { command in
        guard case .listFiles = command.body else { return nil }
        var result = BNFileList()
        let paths = extra.value ? ["web/lib/scoring/a.ts", "web/lib/scoring/b.ts"] : ["web/lib/scoring/a.ts"]
        result.entries = paths.map { path in
            .with { $0.path = path; $0.git = .modified; $0.kind = .file }
        }
        return .files(result)
    }) { bench in
        let review = bench.review
        bench.window.show(.files)
        try await a35Until("first file list") { review.listing?.items.count == 1 }
        let folder = "web/lib/scoring"
        review.showFolder(folder)
        #expect(review.expanded.contains(folder))
        review.send(.toggleFolder(folder))
        extra.value = true
        review.loadFiles()
        try await a35Until("second file list") { review.listing?.items.count == 2 }
        #expect(!review.expanded.contains(folder))
        #expect(review.expanded.contains("web/lib"))
    }
}
