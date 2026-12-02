import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// CONTRACTS-2.md 6.7 (2 Dec 2026): "Rename…" of a workspace row's right click, in the Sidebar (the Notion layout)
// and in the old list (Classic): a field over the row's name with its title selected; Return keeps the new title,
// Escape the old one, an empty title gives the workspace back the title that its host made. The window is the
// fixture's (`A905Scene`), never on the screen.

/// `body` with the layout `layout`, in settings and folds of its own; the app's back after.
@MainActor
private func withLayout<T>(_ layout: PageLayout, _ body: () throws -> T) rethrows -> T {
    let app = AppearanceSettings.current
    let folds = SidebarFolds.current
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = settings
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    settings.layout = layout
    defer {
        AppearanceSettings.current = app
        SidebarFolds.current = folds
    }
    return try body()
}

/// The fixture's workspace list in `layout`, and what its renamer kept.
@MainActor
private final class RenameBench {
    let scene: A905Scene
    let panel: WorkPanelView
    let notion: Bool
    var kept: [String] = []

    init(_ layout: PageLayout) throws {
        scene = try A905Scene(theme: "graphite")
        panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        notion = layout == .notion
        renamer.onRename = { [weak self] id, title in self?.kept.append("\(id)=\(title)") }
        scene.root.layoutSubtreeIfNeeded()
    }

    var list: NSView { notion ? panel.sidebar : panel.list }
    var renamer: WorkspaceRenamer { notion ? panel.sidebar.renamer : panel.list.renamer }

    func row(_ id: String) throws -> NSView {
        try #require(find(list, notion ? SidebarID.row(id) : WorkID.row(id)))
    }

    func name(_ id: String) throws -> NSTextField {
        try #require(find(list, notion ? SidebarID.rowName(id) : WorkID.rowName(id)) as? NSTextField)
    }

    /// The row's menu, as a right click on it opens it.
    func menu(_ id: String) throws -> NSMenu {
        let row = try row(id)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: row.convert(CGPoint(x: 8, y: 8), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: scene.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try #require(row.menu(for: event))
    }

    /// "Rename…" of the row's menu, picked.
    func rename(_ id: String) throws -> DockRenameField {
        let menu = try menu(id)
        let index = try #require(menu.items.firstIndex { $0.identifier == WorkspaceRenameID.item })
        #expect(index == 0 && menu.items[index].title == "Rename…" && menu.items[index].isEnabled)
        menu.performActionForItem(at: index)
        return try #require(renamer.field)
    }

    /// Return in the field.
    func keep(_ field: DockRenameField, _ text: String) {
        field.field.stringValue = text
        _ = field.field.sendAction(field.field.action, to: field.field.target)
    }

    /// Escape in the field.
    func cancel(_ field: DockRenameField, _ text: String) {
        field.field.stringValue = text
        _ = field.control(field.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    }

    func finish() {
        scene.finish()
    }
}

@MainActor
private func renamesFromTheRow(_ layout: PageLayout) throws {
    try withLayout(layout) {
        let bench = try RenameBench(layout)
        defer { bench.finish() }
        let field = try bench.rename("ws-f1")
        // Over the row's name, in its font, with its title selected.
        let name = try bench.name("ws-f1")
        let place = bench.list.convert(name.bounds, from: name)
        #expect(field.superview === bench.list)
        #expect(field.frame.minX < place.minX && field.frame.maxX > place.maxX, "\(field.frame) over \(place)")
        #expect(abs(field.frame.midY - place.midY) <= 1, "\(field.frame) over \(place)")
        #expect(field.field.font == name.font)
        #expect(field.field.stringValue == "F1 realtime dashboard" && field.field.placeholderString == "Workspace title")
        #expect(bench.scene.window.firstResponder === field.field.currentEditor())

        // Escape keeps the old title.
        bench.cancel(field, "Something else")
        #expect(bench.renamer.field == nil && field.superview == nil && bench.kept.isEmpty)

        // A new build of the list (the host sent a change) keeps the field over its row.
        let again = try bench.rename("ws-f1")
        bench.scene.controller.workShell?.render()
        bench.list.needsLayout = true
        bench.scene.root.layoutSubtreeIfNeeded()
        #expect(bench.renamer.field === again && again.superview === bench.list)
        // Return keeps it, trimmed.
        bench.keep(again, "  Live standings  ")
        #expect(bench.kept == ["ws-f1=Live standings"])
        // The same title again sends nothing; an empty one asks for the host's title back.
        bench.keep(try bench.rename("ws-f1"), "F1 realtime dashboard")
        bench.keep(try bench.rename("ws-f1"), "")
        #expect(bench.kept == ["ws-f1=Live standings", "ws-f1="])
    }
}

@MainActor @Test func a2205_aWorkspaceIsRenamedFromItsRowInTheSidebar() throws {
    try renamesFromTheRow(.notion)
}

@MainActor @Test func a914_aWorkspaceIsRenamedFromItsRowInTheList() throws {
    try renamesFromTheRow(.classic)
}

@MainActor @Test func a13_theHeaderReadsTheTitleAndKeepsTheCityInTheBranch() {
    var workspace = BNWorkspace()
    workspace.name = "seoul-2"
    workspace.branch = "marc/seoul-2"
    workspace.title = "Bastion Castle Icons"
    #expect(WorkspaceHeader.title(workspace) == "Bastion Castle Icons")
    #expect(WorkspaceHeader.subtitle(workspace, project: nil) == "marc/seoul-2")
}
