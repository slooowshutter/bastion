import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4671Open(_ path: String, in scene: A905Scene) throws -> EditorView {
    let review = try #require(scene.controller.review)
    let content = BNFileContent.with {
        $0.path = path
        $0.text = true
        $0.data = Data("let current = 1\n".utf8)
        $0.bytes = UInt64($0.data.count)
        $0.revision = "original"
    }
    review.openEditor(path, content: content)
    scene.root.layoutSubtreeIfNeeded()
    let editor = try #require(review.editorTabs.first?.view)
    try #require(editor.model.document?.path.utf8.elementsEqual(path.utf8) == true)
    return editor
}

@MainActor @Test func a4671_filenameYieldsToProjectBranchAndActionsAndNeverBecomesAButton() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "notion")
        defer { scene.finish() }
        let owner = scene.controller
        owner.attach(DashboardController(style: scene.style, defaults: MemoryDefaults()))
        owner.attachDashboardSample()
        let root = owner.root
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        root.layoutSubtreeIfNeeded()
        let project = root.projectButton.frame
        let search = root.commandCenter.frame
        let title = scene.window.title
        let name = "Café.swift"
        let path = "private/folder/" + name
        _ = try a4671Open(path, in: scene)
        try #require(root.projectButton.leadingWidth > 0 && !root.projectButton.isHidden)
        let help = try #require(root.accessibilityHelp())
        #expect(help == [root.title, name, root.branch, root.detail].filter { !$0.isEmpty }.joined(separator: " · "))
        #expect(!help.contains(path) && scene.window.title == title)
        #expect(root.projectButton.frame == project && root.commandCenter.frame == search)
        #expect(root.detailRect == project && root.titleTextEnd <= root.commandCenter.frame.minX)
        Attachment.record(try scene.png(), named: "a4671-file-title.png")
        scene.window.setContentSize(NSSize(width: 720, height: 720))
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains(name) == false)
        #expect(root.accessibilityHelp()?.contains(root.branch) == true)
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        AppearanceSettings.current.layout = .classic
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains(name) == false)
        AppearanceSettings.current.layout = .notion
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains(name) == true)
        try #require(root.projectButton.accessibilityPerformPress())
        #expect(owner.home.isOn && root.accessibilityHelp()?.contains(name) == false)
        owner.home.leave()
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains(name) == true)
        #expect(!scene.window.isVisible)
    }
}

@MainActor @Test func a4671_activeTabAndSplitKeyboardChooseTheFileWithoutTouchingItsDraft() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "notion")
        defer { scene.finish() }
        let root = scene.controller.root
        let dock = scene.dock
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        let first = try a4671Open("Sources/One.swift", in: scene)
        let pin = try #require(first.onKeepOpen)
        pin()
        try a35Type(first, "unsaved title test\n")
        let one = DockReviewHost.filePanelID("Sources/One.swift")
        let two = DockReviewHost.filePanelID("Tests/Two.swift")
        let second = try a4671Open("Tests/Two.swift", in: scene)
        let pinSecond = try #require(second.onKeepOpen)
        pinSecond()
        let group = try scene.groupID(holding: one)
        try #require(root.accessibilityHelp()?.contains("Two.swift") == true)
        let back = try #require(find(second, "editor.back") as? NSButton)
        back.performClick(nil)
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains("One.swift") == true)
        #expect(root.accessibilityHelp()?.contains("Two.swift") == false)
        dock.change(using: two) { $0.activate(two) }
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains("Two.swift") == true)
        dock.change { $0.move(two, to: group, edge: .right) }
        root.layoutSubtreeIfNeeded()
        let left = try #require(find(first, CodeViewID.text) as? NSTextView)
        let right = try #require(find(second, CodeViewID.text) as? NSTextView)
        try #require(scene.window.makeFirstResponder(right))
        #expect(root.accessibilityHelp()?.contains("Two.swift") == true)
        try #require(scene.window.makeFirstResponder(left))
        #expect(root.accessibilityHelp()?.contains("One.swift") == true)
        #expect(!first.isHiddenOrHasHiddenAncestor && first.isDirty && first.text == "unsaved title test\n")
        try #require(dock.setGroup(holding: one, visible: false))
        root.layoutSubtreeIfNeeded()
        #expect(root.accessibilityHelp()?.contains("One.swift") == false)
        #expect(!scene.window.isVisible)
    }
}

@MainActor @Test func a4671_sheetReplacementAndUnverifiedOrHiddenFilesNeverHaveACrumb() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "notion")
        defer { scene.finish() }
        let root = scene.controller.root
        let review = try #require(scene.controller.review)
        scene.window.setContentSize(NSSize(width: 1920, height: 900))
        for path in ["src/.env.local", "../Traversal.swift", "src/Unsafe\u{202e}.swift", "tools/   "] {
            _ = try a4671Open(path, in: scene)
            #expect(root.accessibilityHelp() == [root.title, root.branch, root.detail].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        let editor = try a4671Open("lib/Guide.swift", in: scene)
        try #require(root.accessibilityHelp()?.contains("Guide.swift") == true)
        let sheet = NSView(frame: root.bounds)
        root.addSubview(sheet)
        #expect(root.hasSheet && root.accessibilityHelp()?.contains("Guide.swift") == false)
        sheet.removeFromSuperview()
        #expect(root.accessibilityHelp()?.contains("Guide.swift") == true)
        let hosts = review.hosts
        var replaced = hosts()
        let current = try #require(review.selection())
        let host = try #require(replaced.firstIndex { $0.chip.id == current.hostID })
        let workspace = try #require(replaced[host].work.workspaces.firstIndex { $0.workspaceID == current.workspace.workspaceID })
        replaced[host].work.workspaces[workspace].createdMs += 1
        review.hosts = { [replaced] in replaced }
        #expect(root.accessibilityHelp()?.contains("Guide.swift") == false)
        review.hosts = hosts
        #expect(root.accessibilityHelp()?.contains("Guide.swift") == true)
        editor.removeFromSuperview()
        root.addSubview(editor)
        #expect(root.accessibilityHelp()?.contains("Guide.swift") == false)
        #expect(!scene.window.isVisible)
    }
}
