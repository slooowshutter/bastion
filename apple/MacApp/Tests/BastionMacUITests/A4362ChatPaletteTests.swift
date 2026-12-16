import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a4362Catalog = NewChatModel.choices(
    agents: AgentSamples.agents, lists: ["claude": AgentSamples.claudeModels, "codex": AgentSamples.models])

@MainActor private func a4362Window(_ store: ChatSettings) throws -> DockWindowController {
    _ = NSApplication.shared
    let style = StyleModel(defaults: MemoryDefaults())
    let owner = try Fixture.dockWindow(style: style)
    owner.palette = PaletteController(owner: owner, style: style, defaults: MemoryDefaults())
    owner.palette.announceConfirmation = { _, _ in }
    owner.palette.settingsGroups = [[.chatPage(settings: store)]]
    owner.root.layoutSubtreeIfNeeded()
    return owner
}

@MainActor @Test func a4362_newChatChoicesComeFromSettingsAndSaveOnlyOnConfirmation() throws {
    let defaults = MemoryDefaults()
    let store = ChatSettings(defaults: defaults)
    var requests = 0
    store.wantsModels = { requests += 1 }
    let owner = try a4362Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    var opened = [String]()
    palette.openSettingsPage = { page, row in opened.append("\(page.rawValue)/\(row)") }
    palette.open(">change new chat", animated: false)
    #expect(!palette.items.contains { $0.key == "change:chat.model" || $0.key == "change:chat.effort" })
    palette.close()
    store.setModelCatalog(a4362Catalog, efforts: AgentSamples.claudeModels.efforts)
    palette.settingsGroups = [[.chatPage(settings: store), .chatPage(settings: store)]]
    palette.open(">change new chat", animated: false)
    #expect(!palette.items.contains { $0.key == "change:chat.model" || $0.key == "change:chat.effort" })
    palette.close()
    palette.settingsGroups = [[.chatPage(settings: store)]]
    for field in [ChatSetting.model, .effort] {
        let title = "Chat: Change new chat \(field.label.lowercased())…"
        let choices = store.choices(of: field)
        let selected = try #require(choices.firstIndex { !$0.value.isEmpty })
        let target = choices[selected]
        palette.open(">", animated: false)
        let link = try #require(palette.items.first { $0.key == "set:" + field.id })
        #expect(link.aside == nil && link.gear != nil)
        link.run()
        #expect(!palette.isOpen && opened.last == "chat/" + field.id)
        palette.open(">" + title, animated: false)
        let command = try #require(palette.items.first)
        #expect(command.label == title && command.aside == .text(ChatSetting.agentsDefault.label))
        let editor = try #require(palette.card?.field.currentEditor() as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(palette.items.map(\.label) == choices.map(\.label))
        #expect(palette.items.map(\.detail) == choices.map(\.note))
        #expect(palette.items.filter(\.checked).map(\.key) == [field.initial])
        palette.move(selected)
        #expect(defaults.object(forKey: field.key) == nil)
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!palette.isOpen && defaults.object(forKey: field.key) == nil)
        palette.open(">" + title, animated: false)
        palette.runSelected()
        palette.move(selected)
        palette.runSelected()
        #expect(!palette.isOpen && defaults.string(forKey: field.key) == target.value)
        #expect(palette.recentCommands.first == command.key)
        palette.open(">" + title, animated: false)
        let changed = try #require(palette.items.first)
        #expect(changed.aside == .text(target.label))
        let gear = try #require(changed.gear)
        gear()
        #expect(!palette.isOpen && opened.last == "chat/" + field.id)
    }
    #expect(requests == 0 && opened.count == 4 && owner.window?.isVisible == false)
}

@MainActor @Test func a4362_restoringAValueCatalogOrWorkspaceCannotReviveAnOldChoice() throws {
    let store = ChatSettings(defaults: MemoryDefaults())
    let efforts = AgentSamples.claudeModels.efforts
    store.setModelCatalog(a4362Catalog, efforts: efforts)
    let owner = try a4362Window(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    func option() throws -> PaletteItem {
        palette.open(">change new chat effort", animated: false)
        palette.runSelected()
        try #require(!palette.step.isRoot)
        return try #require(palette.items.first { !$0.key.isEmpty })
    }
    let changed = try option()
    try #require(store.set(.effort, to: changed.key))
    store.restore()
    changed.run()
    #expect(!store.isChanged && palette.isOpen)
    let old = try option()
    store.setModelCatalog(nil)
    old.run()
    store.setModelCatalog(a4362Catalog, efforts: efforts)
    old.run()
    #expect(!store.isChanged && palette.isOpen)
    let moved = try option()
    let sidebar = try #require((owner.workShell?.view.list as? WorkPanelView)?.sidebar)
    let prior = sidebar.selectedWorkspaceID
    sidebar.selectedWorkspaceID = "another-workspace"
    sidebar.selectedWorkspaceID = prior
    moved.run()
    #expect(!store.isChanged && palette.isOpen)
    let filtered = try option()
    palette.setText("no matching effort")
    palette.setText("")
    filtered.run()
    #expect(!store.isChanged && palette.isOpen)
    let hidden = try option()
    let cover = NSView(frame: owner.root.bounds)
    owner.root.addSubview(cover)
    hidden.run()
    cover.removeFromSuperview()
    let replaced = try option()
    let other = ChatSettings(defaults: MemoryDefaults())
    other.setModelCatalog(a4362Catalog, efforts: efforts)
    palette.settingsGroups = [[.chatPage(settings: other)]]
    replaced.run()
    let retired = try option()
    owner.palette = PaletteController(owner: owner, style: palette.style, defaults: MemoryDefaults())
    retired.run()
    #expect(palette.isOpen && !store.isChanged && !other.isChanged)
    #expect(palette.shownToast == nil && palette.recentCommands.isEmpty)
}
