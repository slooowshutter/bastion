import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3678_onlyWorkspaceRowsAdoptNotionEvenWhenFilteredOrRedisplayed() async throws {
    try await a2206Layout(.notion) {
        let path = "App/View.swift"
        let file = FileItem(path: path, state: .modified)
        let size = NSSize(width: 350, height: 200)
        for filter in ["", "View"] {
            let initial = FilesDrawerModel.make(items: [file], expanded: ["App"], filter: filter, selectedPath: nil,
                                                 cut: false, skippedNames: 0)
            var workspace = initial
            workspace.organizeWorkspaceTree(filter: filter)
            let classic = FilesDrawerView(model: initial)
            let tree = FilesDrawerView(model: workspace)
            let windows = [host(classic, size: size), host(tree, size: size)]
            defer { windows.forEach { $0.close() } }
            @MainActor func color(_ view: FilesDrawerView) throws -> NSColor? {
                view.layoutSubtreeIfNeeded()
                return try #require(find(view, FilesID.name(path)) as? NSTextField).textColor
            }
            for layout in [PageLayout.notion, .classic, .notion] {
                AppearanceSettings.current.layout = layout
                let standaloneColor = try color(classic)
                let treeColor = try color(tree)
                #expect(standaloneColor == Theme.Color.amber)
                #expect(treeColor == (layout == .notion ? Theme.Color.text : Theme.Color.amber))
            }
            tree.model = initial
            let resetColor = try color(tree)
            #expect(resetColor == Theme.Color.amber)
        }
    }
}
