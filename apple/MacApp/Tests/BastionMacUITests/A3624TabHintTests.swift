import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3624Hint(_ group: DockGroupView, at point: CGPoint) -> String? {
    group.viewWillDraw()
    let hits = group.tabHints.filter { $0.rect.contains(point) }
    #expect(hits.count <= 1)
    return hits.first?.text
}

@MainActor @Test func a3624_editorsShowTheirRelativePathAndTheSameGlyphAsChanges() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let host = try #require(scene.controller.reviewHost)
    let draw = DockTabArt(tokens: scene.dock.tokens)
    for path in ["core/src/index.json", "docs/index.md", "notes/index.txt", "backup/src/index.swift", "more/index.swift"] {
        host.setCover(NSView(), path: path)
        scene.root.layoutSubtreeIfNeeded()
        let id = DockReviewHost.filePanelID(path)
        let panel = try #require(scene.dock.panel(id))
        #expect(panel.filePath == path)
        #expect(panel.glyph == .file)
        let groupID = try scene.groupID(holding: id)
        let group = try #require(scene.dock.groupView(groupID))
        group.reveal(id, animated: false)
        let i = try #require(group.group.tabs.firstIndex(of: id))
        let frame = group.tabFrames[i]
        #expect(a3624Hint(group, at: NSPoint(x: frame.midX, y: frame.midY)) == path)
        let close = draw.closeRect(in: frame)
        #expect(a3624Hint(group, at: NSPoint(x: close.midX, y: close.midY)) == "Close")
        let plus = group.plusRect
        #expect(a3624Hint(group, at: NSPoint(x: plus.midX, y: plus.midY)) == "New chat, or open a tool or a closed tab")
        #expect(a3624Hint(group, at: NSPoint(x: frame.midX, y: group.contentRect.midY)) == nil)
        #expect(group.tabHints.filter { $0.text.contains("/") }.map(\.text) == [path])
        _ = try Snapshotter.png(of: scene.root, size: scene.root.bounds.size, scale: 1)
    }
}

@MainActor @Test func a3624_statusTracksTheChatAcrossChangesRenameAndDrag() throws {
    let scene = try A905Scene(theme: "cursor")
    defer { scene.finish() }
    let dock = scene.dock
    let panel = "chat:\(Fixture.chatIDs[0])"
    let id = try scene.groupID(holding: panel)
    let group = try #require(dock.groupView(id))
    let i = try #require(group.group.tabs.firstIndex(of: panel))
    func label() -> String? {
        let rect = group.tabRects[i]
        return a3624Hint(group, at: NSPoint(x: rect.minX + DockMetrics.tabPadding, y: rect.midY))
    }
    for mark in [AgentDot.needsYou, .working, .error, .unread] {
        dock.setMark(mark, of: panel)
        #expect(label() == mark.label)
    }
    dock.beginRename(panel)
    #expect(dock.renaming == panel)
    #expect(label() == nil)
    dock.endRename(commit: false)
    #expect(label() == AgentDot.unread.label)
    dock.beginDrag(panel: panel, from: id, grab: .zero, size: group.tabRects[i].size, at: .zero)
    #expect(label() == nil)
    dock.cancelDrag()
    #expect(label() == AgentDot.unread.label)
    dock.setMark(.idle, of: panel)
    #expect(label() == nil)
}

@MainActor @Test func a3624_scrollingRemovesHintsOfTabsBehindThePlus() throws {
    let panels = (0..<18).map { number -> DockPanel in
        let path = "notes/\(number)/DevelopmentNotes.txt"
        var panel = DockPanel(id: DockReviewHost.filePanelID(path), title: "DevelopmentNotes.txt", view: NSView())
        panel.filePath = path
        panel.glyph = .file
        return panel
    }
    let layout = DockLayout.standard(left: [], middle: panels.map(\.id), right: [], bottom: [])
    let scene = try A905Scene(theme: "graphite", panels: panels, layout: layout)
    defer { scene.finish() }
    let id = try scene.groupID(holding: panels[0].id)
    let group = try #require(scene.dock.groupView(id))
    #expect(group.maxScroll > 0)
    for index in [0, panels.count - 1, 0] {
        group.reveal(panels[index].id, animated: false)
        group.viewWillDraw()
        for (i, tab) in group.tabRects.enumerated() {
            let path = try #require(panels[i].filePath)
            let hint = group.tabHints.first { $0.text == path }
            if tab.isEmpty { #expect(hint == nil) }
            if i == index { #expect(hint != nil) }
            if let hint {
                #expect(tab.contains(hint.rect))
                #expect(hint.rect.maxX <= group.plusRect.minX)
            }
        }
    }
}
